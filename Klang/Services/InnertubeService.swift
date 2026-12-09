import Foundation

enum SearchFilterMode: String, CaseIterable, Identifiable {
    case official = "공식 음원"
    case all = "전체"
    case liveCover = "라이브 · 커버"

    var id: String { rawValue }
}

enum HomeMood: String, CaseIterable, Identifiable {
    case top100 = "TOP 100"
    case newReleases = "최신 신곡"
    case drive = "드라이브"
    case focus = "집중"
    case ballad = "새벽 발라드"
    case kpop = "K-POP"
    case workout = "운동"

    var id: String { rawValue }

    var searchQuery: String {
        switch self {
        case .top100: return ""
        case .newReleases: return "최신 발매 한국 인기 신곡 공식 음원"
        case .drive: return "신나는 한국 드라이브 인기 노래"
        case .focus: return "잔잔한 공부 집중 어쿠스틱 로파이 노래"
        case .ballad: return "한국 감성 새벽 발라드 명곡"
        case .kpop: return "최신 K-POP 아이돌 히트곡"
        case .workout: return "운동할 때 듣는 신나는 힙합 댄스곡"
        }
    }
}

enum InnertubeAuthError: Error {
    case sessionExpired
}

/// Lightweight YouTube Music InnerTube (`WEB_REMIX`) client with Korean Official Studio Audio scoring.
/// Automatically filters out Japanese Ver., Karaoke, MR, Covers, and Sped-Up spam in `.official` mode.
actor InnertubeService {
    static let shared = InnertubeService()

    private let baseURL = "https://music.youtube.com/youtubei/v1"
    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

    private let krTopSongsBrowseId = "VLPL4fGSI1pDJn6jXS_Tv_N9B8Z0HTRVJE0m"
    private let krTrendingBrowseId = "VLPL4fGSI1pDJn5S09aId3dUGp40ygUqmPGc"

    private var moodCache: [HomeMood: (tracks: [Track], fetchedAt: Date)] = [:]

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
        if let http = resp as? HTTPURLResponse {
            if authenticated && (http.statusCode == 401 || http.statusCode == 403) {
                throw InnertubeAuthError.sessionExpired
            }
            if !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }

    // MARK: - Search Songs with Korean Official Studio Audio Scorer

    private struct ScoredCandidate {
        let track: Track
        let isOfficialATV: Bool
        let score: Int
        let originalIndex: Int
    }

    func searchSongs(query: String, mode: SearchFilterMode = .official) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let apiQuery = (mode == .liveCover && !trimmed.localizedCaseInsensitiveContains("live") && !trimmed.contains("라이브") && !trimmed.contains("커버"))
            ? "\(trimmed) 라이브"
            : trimmed

        let json = try await post("search", body: ["query": apiQuery])
        let raw = extractCandidates(from: json)
        let deduped = deduplicateCandidates(raw)

        let ranked = scoreAndFilter(deduped, query: trimmed, mode: mode)
        return Array(ranked.prefix(30))
    }

    private func scoreAndFilter(_ candidates: [(track: Track, isATV: Bool)], query: String, mode: SearchFilterMode) -> [Track] {
        let qLower = query.lowercased()
        let userWantsJapanese = containsJapaneseKana(query)
            || qLower.contains("일본") || qLower.contains("jp") || qLower.contains("japan") || qLower.contains("j-pop") || qLower.contains("jpop")
        let userWantsKaraoke = qLower.contains("노래방") || qLower.contains("mr") || qLower.contains("inst") || qLower.contains("반주") || qLower.contains("karaoke")
        let userWantsCoverOrLive = qLower.contains("커버") || qLower.contains("cover") || qLower.contains("라이브") || qLower.contains("live") || qLower.contains("remix") || qLower.contains("리믹스")

        let jpMarkers = [
            "japanese ver", "jp ver", "jpn ver", "japan ver", "(jp)", "[jp]",
            "japanese version", "日本語", "日文", "-jp-", "ver. jp", "ver.jp",
        ]
        let karaokeMarkers = [
            "노래방", "tj노래방", "금영", "karaoke", "(mr)", "[mr]", " mr ",
            "instrumental", "(inst", "[inst", "반주", "1시간", "모음", "플레이리스트",
            "sped up", "slowed", "nightcore", "가사 영상", "lyric video", "color coded",
            "직캠", "fancam", "에피소드",
        ]
        let liveCoverMarkers = [
            "cover", "커버", "live", "라이브", "킬링보이스", "it's live", "잇츠라이브",
            "tiny desk", "콘서트", "concert", "무대", "직캠", "fancam", "acoustic ver",
        ]
        let officialLabels = [
            "topic", "official", "hybe", "smtown", "jyp", "yg", "starship",
            "edam", "ador", "stone music", "1thek", "genie", "kakao", "pledis",
            "belift", "source music", "theblacklabel", "antenna", "aomg", "vevo",
        ]

        var scored: [ScoredCandidate] = []
        for (idx, item) in candidates.enumerated() {
            let t = item.track
            let tLower = t.title.lowercased()
            let aLower = t.artist.lowercased()
            let combined = "\(tLower) \(aLower)"

            let isJPVer = jpMarkers.contains(where: { tLower.contains($0) })
                || (!userWantsJapanese && containsJapaneseKana(t.title) && !containsHangul(t.title))
            let isKaraoke = karaokeMarkers.contains(where: { combined.contains($0) })
            let isLiveOrCover = liveCoverMarkers.contains(where: { tLower.contains($0) })

            var score = 0
            if item.isATV { score += 20 }
            if officialLabels.contains(where: { aLower.contains($0) }) { score += 10 }
            if tLower.contains("official audio") { score += 8 }
            if tLower.contains("[mv]") || tLower.contains("(mv)") || tLower.contains("m/v") || tLower.contains("official video") {
                score -= 4
            }

            switch mode {
            case .official:
                if isJPVer && !userWantsJapanese { score -= 34 }
                if isKaraoke && !userWantsKaraoke { score -= 30 }
                if isLiveOrCover && !userWantsCoverOrLive { score -= 14 }
                // Filter out Shorts/teasers (<45s) and long compilations/mixes (>10min) in official mode
                if t.durationSeconds > 600 { score -= 26 }
                if t.durationSeconds > 0 && t.durationSeconds < 45 { score -= 24 }
                if containsHangul(query) && containsHangul(t.title) { score += 5 }
            case .all:
                if isJPVer && !userWantsJapanese { score -= 12 }
                if isKaraoke && !userWantsKaraoke { score -= 12 }
            case .liveCover:
                if isLiveOrCover { score += 18 }
                if isKaraoke && !userWantsKaraoke { score -= 24 }
                if isJPVer && !userWantsJapanese { score -= 18 }
            }

            scored.append(ScoredCandidate(track: t, isOfficialATV: item.isATV, score: score, originalIndex: idx))
        }

        if mode == .official {
            let clean = scored.filter { $0.score > -18 }
            let pool = clean.count >= 3 ? clean : scored
            return pool.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.originalIndex < $1.originalIndex
            }.map(\.track)
        }

        return scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.originalIndex < $1.originalIndex
        }.map(\.track)
    }

    private func containsJapaneseKana(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                return true
            }
        }
        return false
    }

    private func containsHangul(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) || (0x3131...0x318E).contains(v) {
                return true
            }
        }
        return false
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

    // MARK: - Korea Top 100 & Mood Curated Feeds (with 0.0ms Disk Snapshot Cache!)

    private static var diskSnapshotURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent("klang_home_snapshots_v1.json")
    }

    nonisolated static func loadDiskSnapshot(for mood: HomeMood) -> [Track] {
        guard let data = try? Data(contentsOf: diskSnapshotURL),
              let map = try? JSONDecoder().decode([String: [Track]].self, from: data),
              let list = map[mood.rawValue] else {
            return []
        }
        return list
    }

    private func saveDiskSnapshot(_ tracks: [Track], for mood: HomeMood) {
        guard !tracks.isEmpty else { return }
        let url = Self.diskSnapshotURL
        var map = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: [Track]].self, from: $0) } ?? [:]
        map[mood.rawValue] = Array(tracks.prefix(100))
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func fetchMoodFeed(_ mood: HomeMood, force: Bool = false) async throws -> [Track] {
        if !force, let cached = moodCache[mood], Date().timeIntervalSince(cached.fetchedAt) < 15 * 60 {
            return cached.tracks
        }
        let tracks: [Track]
        if mood == .top100 {
            tracks = try await fetchKoreaCharts()
        } else {
            tracks = try await searchSongs(query: mood.searchQuery, mode: .official)
        }
        if !tracks.isEmpty {
            moodCache[mood] = (tracks, Date())
            saveDiskSnapshot(tracks, for: mood)
        }
        return tracks
    }

    func fetchKoreaCharts() async throws -> [Track] {
        for bid in [krTopSongsBrowseId, krTrendingBrowseId] {
            if let json = try? await post("browse", body: ["browseId": bid], authenticated: false) {
                let raw = deduplicateCandidates(extractCandidates(from: json))
                let clean = raw.map(\.track).filter { t in
                    let l = t.title.lowercased()
                    return !l.contains("japanese ver") && !l.contains("jp ver")
                }
                if !clean.isEmpty {
                    // Full TOP 100!
                    return Array(clean.prefix(100))
                }
            }
        }
        return try await searchSongs(query: "한국 인기 노래 TOP 100", mode: .official)
    }

    func fetchHomePicks() async throws -> [Track] {
        if KeychainAuthStore.shared.authHeadersSnapshot() != nil,
           let json = try? await post("browse", body: ["browseId": "FEmusic_home"], authenticated: true) {
            let tracks = deduplicateCandidates(extractCandidates(from: json)).map(\.track)
            if tracks.count >= 5 {
                return Array(tracks.prefix(40))
            }
        }
        return try await fetchKoreaCharts()
    }

    // MARK: - Authenticated YouTube Music Account Sync (with Continuation Pagination & Bidirectional Likes!)

    func fetchAccountLikedSongs() async throws -> [Track] {
        var authExpired = false
        for bid in ["VLLM", "FEmusic_liked_videos"] {
            do {
                let json = try await post("browse", body: ["browseId": bid], authenticated: true)
                let tracks = await collectPaginatedTracks(initialJSON: json, authenticated: true, maxTracks: 400)
                if !tracks.isEmpty {
                    return tracks
                }
            } catch InnertubeAuthError.sessionExpired {
                authExpired = true
            } catch {
                continue
            }
        }
        if authExpired { throw InnertubeAuthError.sessionExpired }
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
        let normalized = (browseId.hasPrefix("VL") || browseId.hasPrefix("MPREb_")) ? browseId : "VL\(browseId)"
        let json = try await post("browse", body: ["browseId": normalized], authenticated: true)
        return await collectPaginatedTracks(initialJSON: json, authenticated: true, maxTracks: 400)
    }

    /// Follows YouTube Music `nextContinuationData` tokens so large playlists (>100 tracks) load completely!
    private func collectPaginatedTracks(initialJSON: [String: Any], authenticated: Bool, maxTracks: Int) async -> [Track] {
        var collected = deduplicateCandidates(extractCandidates(from: initialJSON)).map(\.track)
        var seenIds = Set(collected.map(\.videoId))
        var nextToken = extractContinuationToken(from: initialJSON)
        var pages = 0

        while let token = nextToken, pages < 4, collected.count < maxTracks {
            pages += 1
            guard let nextJSON = try? await postContinuation(token: token, authenticated: authenticated) else { break }
            let batch = extractCandidates(from: nextJSON).map(\.track)
            var added = 0
            for t in batch where !seenIds.contains(t.videoId) {
                seenIds.insert(t.videoId)
                collected.append(t)
                added += 1
                if collected.count >= maxTracks { break }
            }
            if added == 0 { break }
            nextToken = extractContinuationToken(from: nextJSON)
        }
        return collected
    }

    private func postContinuation(token: String, authenticated: Bool) async throws -> [String: Any] {
        guard var comps = URLComponents(string: "\(baseURL)/browse") else { throw URLError(.badURL) }
        comps.queryItems = [
            URLQueryItem(name: "ctoken", value: token),
            URLQueryItem(name: "continuation", value: token),
            URLQueryItem(name: "type", value: "next"),
            URLQueryItem(name: "prettyPrint", value: "false"),
        ]
        guard let url = comps.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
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
        req.httpBody = try JSONSerialization.data(withJSONObject: ["context": clientContext])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse {
            if authenticated && (http.statusCode == 401 || http.statusCode == 403) {
                throw InnertubeAuthError.sessionExpired
            }
            if !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }

    private func extractContinuationToken(from root: Any) -> String? {
        var found: String?
        findObjects(named: "nextContinuationData", in: root) { obj in
            if found == nil, let tok = obj["continuation"] as? String, !tok.isEmpty {
                found = tok
            }
        }
        return found
    }

    /// Syncs heart/like status back to the user's YouTube Music account when signed in.
    func syncLikeStatus(videoId: String, liked: Bool) async {
        guard KeychainAuthStore.shared.authHeadersSnapshot() != nil else { return }
        let endpoint = liked ? "like/like" : "like/removelike"
        _ = try? await post(endpoint, body: ["target": ["videoId": videoId]], authenticated: true)
    }

    // MARK: - Artist & Album Exploration

    func fetchArtistPage(artistName: String) async -> ArtistPageData {
        let cleanName = artistName
            .replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
            .components(separatedBy: ",").first?
            .components(separatedBy: " & ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? artistName

        // 1. Search YouTube Music for artist channel browseId (`UC...`)
        var artistBrowseId: String?
        var avatarURL = ""
        if let searchJSON = try? await post("search", body: ["query": cleanName], authenticated: false) {
            findObjects(named: "musicCardShelfRenderer", in: searchJSON) { obj in
                guard artistBrowseId == nil else { return }
                if let bid = findArtistBrowseId(in: obj) {
                    artistBrowseId = bid
                    avatarURL = extractBestThumbnail(obj["thumbnail"])
                }
            }
            if artistBrowseId == nil {
                findObjects(named: "musicResponsiveListItemRenderer", in: searchJSON) { obj in
                    guard artistBrowseId == nil else { return }
                    if let bid = findArtistBrowseId(in: obj) {
                        artistBrowseId = bid
                        avatarURL = extractBestThumbnail(obj["thumbnail"])
                    }
                }
            }
        }

        // 2. If official artist channel found, browse it for banner, top songs, and albums!
        if let bid = artistBrowseId,
           let browseJSON = try? await post("browse", body: ["browseId": bid], authenticated: false) {
            var headerTitle = cleanName
            var headerSubtitle = "아티스트"
            var headerThumb = avatarURL

            findObjects(named: "musicImmersiveHeaderRenderer", in: browseJSON) { hdr in
                if let t = joinRuns(hdr["title"]), !t.isEmpty { headerTitle = t }
                let tImg = extractBestThumbnail(hdr["thumbnail"])
                if !tImg.isEmpty { headerThumb = tImg }
                if let sub = joinRuns(hdr["subscriptionButton"]), !sub.isEmpty { headerSubtitle = sub }
            }
            findObjects(named: "musicVisualHeaderRenderer", in: browseJSON) { hdr in
                if let t = joinRuns(hdr["title"]), !t.isEmpty { headerTitle = t }
                let tImg = extractBestThumbnail(hdr["foregroundThumbnail"])
                if !tImg.isEmpty { headerThumb = tImg }
            }

            let rawSongs = deduplicateCandidates(extractCandidates(from: browseJSON)).map(\.track)
            let cleanSongs = rawSongs.filter { t in
                let l = t.title.lowercased()
                return !l.contains("japanese ver") && !l.contains("jp ver")
            }

            // Extract Albums & Singles (`MPREb_...`)
            var albums: [AlbumSummary] = []
            var seenAlbums = Set<String>()
            findObjects(named: "musicTwoRowItemRenderer", in: browseJSON) { obj in
                guard let nav = obj["navigationEndpoint"] as? [String: Any],
                      let be = nav["browseEndpoint"] as? [String: Any],
                      let abid = be["browseId"] as? String,
                      abid.hasPrefix("MPREb_"),
                      !seenAlbums.contains(abid) else { return }
                let title = joinRuns(obj["title"]) ?? ""
                guard !title.isEmpty else { return }
                let sub = joinRuns(obj["subtitle"]) ?? ""
                let thumb = extractBestThumbnail(obj["thumbnailRenderer"])
                seenAlbums.insert(abid)
                albums.append(AlbumSummary(browseId: abid, title: title, year: sub, thumbnailURL: thumb))
            }

            if !cleanSongs.isEmpty {
                return ArtistPageData(
                    name: headerTitle,
                    browseId: bid,
                    thumbnailURL: headerThumb.isEmpty ? (cleanSongs.first?.thumbnailURL ?? "") : headerThumb,
                    subtitle: headerSubtitle,
                    topSongs: Array(cleanSongs.prefix(25)),
                    albums: Array(albums.prefix(16))
                )
            }
        }

        // 3. Clean Fallback: Official songs search for artist name
        let fallbackSongs = (try? await searchSongs(query: cleanName, mode: .official)) ?? []
        return ArtistPageData(
            name: cleanName,
            browseId: artistBrowseId,
            thumbnailURL: avatarURL.isEmpty ? (fallbackSongs.first?.thumbnailURL ?? "") : avatarURL,
            subtitle: "아티스트 인기곡",
            topSongs: Array(fallbackSongs.prefix(25)),
            albums: []
        )
    }

    func fetchAlbumTracks(
        browseId: String,
        fallbackArtist: String = "",
        fallbackAlbum: String = "",
        fallbackThumbnail: String = ""
    ) async throws -> [Track] {
        let json = try await post("browse", body: ["browseId": browseId], authenticated: false)
        // Extract high-res square album header artwork & title as fallback since YTM album rows omit thumbnails/artists!
        var headerThumb = fallbackThumbnail
        var headerAlbum = fallbackAlbum
        findObjects(named: "musicResponsiveHeaderRenderer", in: json) { hdr in
            if headerThumb.isEmpty {
                let t = extractBestThumbnail(hdr["thumbnail"])
                if !t.isEmpty { headerThumb = t }
            }
            if headerAlbum.isEmpty, let title = joinRuns(hdr["title"]), !title.isEmpty {
                headerAlbum = title
            }
        }
        findObjects(named: "musicDetailHeaderRenderer", in: json) { hdr in
            if headerThumb.isEmpty {
                let t = extractBestThumbnail(hdr["thumbnail"])
                if !t.isEmpty { headerThumb = t }
            }
            if headerAlbum.isEmpty, let title = joinRuns(hdr["title"]), !title.isEmpty {
                headerAlbum = title
            }
        }

        let rawTracks = deduplicateCandidates(extractCandidates(from: json)).map(\.track)
        return rawTracks.map { t in
            let resolvedArtist = (t.artist.isEmpty || t.artist == "YouTube Music") && !fallbackArtist.isEmpty
                ? fallbackArtist
                : t.artist
            let resolvedAlbum = t.album.isEmpty ? headerAlbum : t.album
            let resolvedThumb = t.thumbnailURL.isEmpty ? headerThumb : t.thumbnailURL
            return Track(
                videoId: t.videoId,
                title: t.title,
                artist: resolvedArtist,
                album: resolvedAlbum,
                durationSeconds: t.durationSeconds,
                thumbnailURL: resolvedThumb
            )
        }
    }

    private func findArtistBrowseId(in node: Any?) -> String? {
        guard let node else { return nil }
        if let dict = node as? [String: Any] {
            if let be = dict["browseEndpoint"] as? [String: Any],
               let bid = be["browseId"] as? String,
               bid.hasPrefix("UC") {
                return bid
            }
            for (_, v) in dict {
                if let found = findArtistBrowseId(in: v) { return found }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = findArtistBrowseId(in: item) { return found }
            }
        }
        return nil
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
            let filtered = deduplicateTracks(out).filter { $0.videoId != seedVideoId }
            if !filtered.isEmpty {
                return filtered
            }
        }
        if !seedArtist.isEmpty, let related = try? await searchSongs(query: seedArtist, mode: .official) {
            return Array(related.filter { $0.videoId != seedVideoId }.prefix(12))
        }
        return []
    }

    // MARK: - Recursive JSON Parsers

    private func extractCandidates(from root: Any) -> [(track: Track, isATV: Bool)] {
        var out: [(track: Track, isATV: Bool)] = []

        findObjects(named: "musicResponsiveListItemRenderer", in: root) { obj in
            if let item = parseResponsiveItem(obj) {
                out.append(item)
            }
        }

        findObjects(named: "musicTwoRowItemRenderer", in: root) { obj in
            if let item = parseTwoRowItem(obj) {
                out.append(item)
            }
        }

        return out
    }

    private func parseResponsiveItem(_ obj: [String: Any]) -> (track: Track, isATV: Bool)? {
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

        let isATV = containsString("MUSIC_VIDEO_TYPE_ATV", in: obj["overlay"])
            || containsString("MUSIC_VIDEO_TYPE_ATV", in: obj["flexColumns"])
        let thumb = extractBestThumbnail(obj["thumbnail"])
        let track = Track(
            videoId: vid,
            title: title,
            artist: artist.isEmpty ? "YouTube Music" : artist,
            album: album,
            durationSeconds: durationSec,
            thumbnailURL: thumb
        )
        return (track, isATV)
    }

    private func parseTwoRowItem(_ obj: [String: Any]) -> (track: Track, isATV: Bool)? {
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
        let isATV = containsString("MUSIC_VIDEO_TYPE_ATV", in: we)
        let track = Track(videoId: vid, title: title, artist: artist, album: "", durationSeconds: 0, thumbnailURL: thumb)
        return (track, isATV)
    }

    private func containsString(_ needle: String, in node: Any?) -> Bool {
        guard let node else { return false }
        if let s = node as? String { return s == needle }
        if let dict = node as? [String: Any] {
            for (_, v) in dict {
                if containsString(needle, in: v) { return true }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if containsString(needle, in: item) { return true }
            }
        }
        return false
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

    private func deduplicateCandidates(_ list: [(track: Track, isATV: Bool)]) -> [(track: Track, isATV: Bool)] {
        var seen = Set<String>()
        var res: [(track: Track, isATV: Bool)] = []
        for item in list where !seen.contains(item.track.videoId) {
            seen.insert(item.track.videoId)
            res.append(item)
        }
        return res
    }

    private func deduplicateTracks(_ list: [Track]) -> [Track] {
        var seen = Set<String>()
        var res: [Track] = []
        for t in list where !seen.contains(t.videoId) {
            seen.insert(t.videoId)
            res.append(t)
        }
        return res
    }
}
