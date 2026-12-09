import Foundation

/// Lightweight, dependency-free YouTube Music InnerTube (`WEB_REMIX`) client.
/// Uses verified Korea-compatible playlist/search endpoints so it works reliably both logged-out and logged-in.
actor InnertubeService {
    static let shared = InnertubeService()

    private let baseURL = "https://music.youtube.com/youtubei/v1"
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

    // Official YouTube Music Korea Top 100 / Trending / Global Top 100 (verified live on KR IP)
    private let krTopSongsBrowseId = "VLPL4fGSI1pDJn6jXS_Tv_N9B8Z0HTRVJE0m"
    private let krTrendingBrowseId = "VLPL4fGSI1pDJn5S09aId3dUGp40ygUqmPGc"

    private var dynamicClientVersion: String {
        let fmt = DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyyMMdd"
        return "1.\(fmt.string(from: Date())).01.00"
    }

    private var clientContext: [String: Any] {
        [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": dynamicClientVersion,
                "hl": "ko",
                "gl": "KR",
                "utcOffsetMinutes": 540,
            ]
        ]
    }

    private func post(_ endpoint: String, body: [String: Any], authenticated: Bool = true) async throws -> [String: Any] {
        guard let url = URL(string: "\(baseURL)/\(endpoint)?prettyPrint=false") else {
            throw URLError(.badURL)
        }
        var payload = body
        payload["context"] = clientContext

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("ko-KR,ko;q=0.9,en-US;q=0.8", forHTTPHeaderField: "Accept-Language")

        if authenticated, let auth = KeychainAuthStore.shared.authHeadersSnapshot() {
            req.setValue(auth.cookie, forHTTPHeaderField: "Cookie")
            req.setValue(auth.authorization, forHTTPHeaderField: "Authorization")
            req.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
            req.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }

    // MARK: - Search Songs (Unfiltered KR-compatible query -> instant ~20 tracks)

    func searchSongs(query: String) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let json = try await post("search", body: ["query": trimmed])
        let tracks = deduplicate(extractTracks(from: json))
        return Array(tracks.prefix(30))
    }

    // MARK: - Search Suggestions

    func searchSuggestions(query: String) async -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let json = try? await post("music/get_search_suggestions", body: ["input": trimmed]) else {
            return []
        }
        var results: [String] = []
        findObjects(named: "searchSuggestionRenderer", in: json) { obj in
            if let nav = obj["navigationEndpoint"] as? [String: Any],
               let se = nav["searchEndpoint"] as? [String: Any],
               let q = se["query"] as? String, !q.isEmpty {
                results.append(q)
            } else if let text = joinRuns(obj["suggestion"]) {
                results.append(text)
            }
        }
        return Array(NSOrderedSet(array: results).compactMap { $0 as? String }.prefix(6))
    }

    // MARK: - Korea Top 100 & Personalized Home Picks

    func fetchKoreaCharts() async throws -> [Track] {
        for bid in [krTopSongsBrowseId, krTrendingBrowseId] {
            if let json = try? await post("browse", body: ["browseId": bid], authenticated: false) {
                let tracks = deduplicate(extractTracks(from: json))
                if !tracks.isEmpty {
                    return Array(tracks.prefix(50))
                }
            }
        }
        // Last resort: search popular Korean music
        return try await searchSongs(query: "한국 인기 노래 TOP 100")
    }

    func fetchHomePicks() async throws -> [Track] {
        if KeychainAuthStore.shared.authHeadersSnapshot() != nil,
           let json = try? await post("browse", body: ["browseId": "FEmusic_home"], authenticated: true) {
            let tracks = deduplicate(extractTracks(from: json))
            if tracks.count >= 5 {
                return Array(tracks.prefix(40))
            }
        }
        return try await fetchKoreaCharts()
    }

    // MARK: - Authenticated YouTube Music Account Sync

    func fetchAccountLikedSongs() async throws -> [Track] {
        for bid in ["VLLM", "FEmusic_liked_videos"] {
            if let json = try? await post("browse", body: ["browseId": bid], authenticated: true) {
                let tracks = deduplicate(extractTracks(from: json))
                if !tracks.isEmpty {
                    return Array(tracks.prefix(150))
                }
            }
        }
        return []
    }

    func fetchAccountPlaylists() async throws -> [RemotePlaylist] {
        let json = try await post("browse", body: ["browseId": "FEmusic_liked_playlists"], authenticated: true)
        var out: [RemotePlaylist] = []
        var seen = Set<String>()

        findObjects(named: "musicTwoRowItemRenderer", in: json) { obj in
            guard let nav = obj["navigationEndpoint"] as? [String: Any],
                  let be = nav["browseEndpoint"] as? [String: Any],
                  let bid = be["browseId"] as? String,
                  bid.hasPrefix("VL"),
                  bid != "VLLM",
                  !seen.contains(bid) else { return }
            let title = joinRuns(obj["title"]) ?? ""
            guard !title.isEmpty else { return }
            let sub = joinRuns(obj["subtitle"]) ?? "YouTube Music 재생목록"
            let thumb = extractBestThumbnail(obj["thumbnailRenderer"])
            seen.insert(bid)
            out.append(RemotePlaylist(browseId: bid, title: title, subtitle: sub, thumbnailURL: thumb))
        }
        return out
    }

    func fetchPlaylistTracks(browseId: String) async throws -> [Track] {
        let normalized = browseId.hasPrefix("VL") ? browseId : "VL\(browseId)"
        let json = try await post("browse", body: ["browseId": normalized], authenticated: true)
        return deduplicate(extractTracks(from: json))
    }

    // MARK: - Radio / Up Next Queue

    func fetchRadioQueue(seedVideoId: String, seedArtist: String = "") async -> [Track] {
        if let json = try? await post("next", body: [
            "videoId": seedVideoId,
            "playlistId": "RDAMVM\(seedVideoId)",
            "isAudioOnly": true,
        ]) {
            var out: [Track] = []
            findObjects(named: "playlistPanelVideoRenderer", in: json) { obj in
                guard let vid = obj["videoId"] as? String, !vid.isEmpty else { return }
                let title = joinRuns(obj["title"]) ?? ""
                guard !title.isEmpty else { return }
                let byline = joinRuns(obj["shortBylineText"]) ?? joinRuns(obj["longBylineText"]) ?? "YouTube Music"
                let artist = byline.components(separatedBy: " • ").first?.trimmingCharacters(in: .whitespaces) ?? byline
                let durStr = joinRuns(obj["lengthText"]) ?? ""
                let thumb = extractBestThumbnail(obj["thumbnail"])
                out.append(Track(
                    videoId: vid,
                    title: title,
                    artist: artist,
                    album: "",
                    durationSeconds: parseDuration(durStr),
                    thumbnailURL: thumb
                ))
            }
            let filtered = deduplicate(out).filter { $0.videoId != seedVideoId }
            if !filtered.isEmpty {
                return filtered
            }
        }
        // Fallback: find related songs by the same artist
        if !seedArtist.isEmpty, let related = try? await searchSongs(query: seedArtist) {
            return Array(related.filter { $0.videoId != seedVideoId }.prefix(12))
        }
        return []
    }

    // MARK: - Recursive JSON Parsers

    private func extractTracks(from root: Any) -> [Track] {
        var tracks: [Track] = []

        findObjects(named: "musicResponsiveListItemRenderer", in: root) { obj in
            if let t = parseResponsiveItem(obj) {
                tracks.append(t)
            }
        }

        findObjects(named: "musicTwoRowItemRenderer", in: root) { obj in
            if let t = parseTwoRowItem(obj) {
                tracks.append(t)
            }
        }

        return tracks
    }

    private func parseResponsiveItem(_ obj: [String: Any]) -> Track? {
        var videoId: String?

        if let pd = obj["playlistItemData"] as? [String: Any],
           let vid = pd["videoId"] as? String, !vid.isEmpty {
            videoId = vid
        }
        if videoId == nil {
            videoId = findFirstVideoId(in: obj["overlay"]) ?? findFirstVideoId(in: obj["flexColumns"])
        }
        guard let vid = videoId, vid.count >= 8 else { return nil }

        let flexCols = obj["flexColumns"] as? [[String: Any]] ?? []
        let title = flexColText(flexCols, index: 0) ?? ""
        guard !title.isEmpty else { return nil }

        let subRuns = flexColRuns(flexCols, index: 1)
        let (artist, album, durFromSub) = parseSubtitleRuns(subRuns)

        var durationSec = durFromSub
        if durationSec == 0, let fixedCols = obj["fixedColumns"] as? [[String: Any]] {
            for fc in fixedCols {
                if let r = fc["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any],
                   let txt = joinRuns(r["text"]) {
                    let parsed = parseDuration(txt)
                    if parsed > 0 { durationSec = parsed; break }
                }
            }
        }

        let thumb = extractBestThumbnail(obj["thumbnail"])
        return Track(
            videoId: vid,
            title: title,
            artist: artist.isEmpty ? "YouTube Music" : artist,
            album: album,
            durationSeconds: durationSec,
            thumbnailURL: thumb
        )
    }

    private func parseTwoRowItem(_ obj: [String: Any]) -> Track? {
        guard let nav = obj["navigationEndpoint"] as? [String: Any],
              let we = nav["watchEndpoint"] as? [String: Any],
              let vid = we["videoId"] as? String, vid.count >= 8 else {
            return nil
        }
        let title = joinRuns(obj["title"]) ?? ""
        guard !title.isEmpty else { return nil }
        let sub = joinRuns(obj["subtitle"]) ?? ""
        let parts = sub.components(separatedBy: " • ").map { $0.trimmingCharacters(in: .whitespaces) }
        let artist = parts.first(where: { !$0.isEmpty && $0 != "노래" && $0 != "동영상" && $0 != "Song" }) ?? "YouTube Music"
        let thumb = extractBestThumbnail(obj["thumbnailRenderer"])
        return Track(videoId: vid, title: title, artist: artist, album: "", durationSeconds: 0, thumbnailURL: thumb)
    }

    private func flexColText(_ cols: [[String: Any]], index: Int) -> String? {
        guard index < cols.count,
              let r = cols[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] else {
            return nil
        }
        return joinRuns(r["text"])
    }

    private func flexColRuns(_ cols: [[String: Any]], index: Int) -> [String] {
        guard index < cols.count,
              let r = cols[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = r["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]] else {
            return []
        }
        return runs.compactMap { $0["text"] as? String }
    }

    private func parseSubtitleRuns(_ runs: [String]) -> (artist: String, album: String, duration: Int) {
        let ignored: Set<String> = [" • ", "•", "노래", "동영상", "Song", "Video", "곡", "싱글", "EP", "에피소드"]
        var tokens: [String] = []
        var duration = 0
        for raw in runs {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty || ignored.contains(s) { continue }
            if s.contains("조회수") || s.contains("재생") || s.contains("views") || s.contains("plays") { continue }
            let d = parseDuration(s)
            if d > 0 && s.contains(":") {
                duration = d
                continue
            }
            tokens.append(s)
        }
        let artist = tokens.first ?? ""
        let album = tokens.count > 1 ? tokens[1] : ""
        return (artist, album, duration)
    }

    private func joinRuns(_ node: Any?) -> String? {
        guard let dict = node as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private func extractBestThumbnail(_ node: Any?) -> String {
        guard let node else { return "" }
        var bestURL = ""
        var bestWidth = -1
        findArrays(named: "thumbnails", in: node) { arr in
            for item in arr {
                guard let dict = item as? [String: Any],
                      let url = dict["url"] as? String else { continue }
                let w = dict["width"] as? Int ?? 0
                if w >= bestWidth {
                    bestWidth = w
                    bestURL = url
                }
            }
        }
        return bestURL
    }

    private func findFirstVideoId(in node: Any?) -> String? {
        guard let node else { return nil }
        if let dict = node as? [String: Any] {
            if let vid = dict["videoId"] as? String, vid.count >= 8 {
                return vid
            }
            for (_, v) in dict {
                if let found = findFirstVideoId(in: v) { return found }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = findFirstVideoId(in: item) { return found }
            }
        }
        return nil
    }

    private func findObjects(named key: String, in node: Any, handler: ([String: Any]) -> Void) {
        if let dict = node as? [String: Any] {
            if let target = dict[key] as? [String: Any] {
                handler(target)
            }
            for (_, v) in dict {
                findObjects(named: key, in: v, handler: handler)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                findObjects(named: key, in: item, handler: handler)
            }
        }
    }

    private func findArrays(named key: String, in node: Any, handler: ([Any]) -> Void) {
        if let dict = node as? [String: Any] {
            if let target = dict[key] as? [Any] {
                handler(target)
            }
            for (_, v) in dict {
                findArrays(named: key, in: v, handler: handler)
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                findArrays(named: key, in: item, handler: handler)
            }
        }
    }

    private func parseDuration(_ text: String) -> Int {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Int($0) }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        return 0
    }

    private func deduplicate(_ list: [Track]) -> [Track] {
        var seen = Set<String>()
        var res: [Track] = []
        for t in list where !seen.contains(t.videoId) {
            seen.insert(t.videoId)
            res.append(t)
        }
        return res
    }
}
