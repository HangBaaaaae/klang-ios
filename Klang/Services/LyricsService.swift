import Foundation

struct LyricCandidate: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let source: String       // "LRCLIB" or "Netease"
    let durationSeconds: Int
    let syncedLines: [LyricLine]
    let plainText: String?

    var isSynced: Bool { !syncedLines.isEmpty }
    var isEmpty: Bool { syncedLines.isEmpty && (plainText?.isEmpty ?? true) }

    var durationText: String {
        guard durationSeconds > 0 else { return "" }
        return String(format: "%d:%02d", durationSeconds / 60, durationSeconds % 60)
    }

    var previewText: String {
        if let first = syncedLines.first(where: { $0.text.count > 2 }) {
            return first.text
        }
        if let plain = plainText {
            let line = plain.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
            return line
        }
        return ""
    }

    var needsKoreanTranslation: Bool {
        let sample: String
        if !syncedLines.isEmpty {
            sample = syncedLines.prefix(16).map(\.text).joined(separator: " ")
        } else {
            sample = String((plainText ?? "").prefix(400))
        }
        guard !sample.isEmpty else { return false }
        var hangulCount = 0
        var letterCount = 0
        for scalar in sample.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) || (0x3131...0x318E).contains(v) {
                hangulCount += 1
                letterCount += 1
            } else if CharacterSet.letters.contains(scalar) {
                letterCount += 1
            }
        }
        guard letterCount >= 8 else { return false }
        return Double(hangulCount) / Double(letterCount) < 0.35
    }
}

private struct LRCLibRecord: Decodable {
    let id: Int?
    let trackName: String?
    let artistName: String?
    let duration: Double?
    let syncedLyrics: String?
    let plainLyrics: String?
}

/// Multi-source synced lyrics engine (LRCLIB + Netease Cloud Music) with candidate selection
/// and on-demand Korean line translation.
actor LyricsService {
    static let shared = LyricsService()

    private var candidateCache: [String: [LyricCandidate]] = [:]
    private var translationCache: [String: [String]] = [:]

    func fetchCandidates(for track: Track, customQuery: String? = nil) async -> [LyricCandidate] {
        let cacheKey = customQuery.map { "q:\($0.lowercased())" } ?? "v:\(track.videoId)"
        if let cached = candidateCache[cacheKey], !cached.isEmpty {
            return cached
        }

        let cleanTitle = normalizeTitle(track.title)
        let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchQuery = (customQuery?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "\(cleanArtist) \(cleanTitle)"

        // Fetch LRCLIB exact + LRCLIB search + Netease in parallel!
        async let lrcExactTask: [LyricCandidate] = customQuery == nil
            ? fetchLRCLibExact(title: cleanTitle, artist: cleanArtist, duration: track.durationSeconds)
            : []
        async let lrcSearchTask = fetchLRCLibSearch(query: searchQuery)
        async let lrcTitleOnlyTask: [LyricCandidate] = customQuery == nil
            ? fetchLRCLibSearch(query: cleanTitle)
            : []
        async let neteaseTask = fetchNeteaseCandidates(query: searchQuery)

        let combined = await (lrcExactTask + lrcSearchTask + neteaseTask + lrcTitleOnlyTask)
        let ranked = rankAndDeduplicate(combined, targetDuration: track.durationSeconds)
        if !ranked.isEmpty {
            candidateCache[cacheKey] = ranked
        }
        return ranked
    }

    func translateLinesToKorean(candidateId: String, lines: [String]) async -> [String] {
        if let cached = translationCache[candidateId], cached.count == lines.count {
            return cached
        }
        guard !lines.isEmpty else { return [] }

        var translated: [String] = []
        let chunkSize = 20
        var idx = 0
        while idx < lines.count {
            let end = min(idx + chunkSize, lines.count)
            let batch = Array(lines[idx..<end])
            let joined = batch.joined(separator: "\n")
            if let result = await translateBatch(joined) {
                let split = result.components(separatedBy: "\n")
                for i in 0..<batch.count {
                    let tr = i < split.count ? split[i].trimmingCharacters(in: .whitespaces) : ""
                    translated.append(tr.caseInsensitiveCompare(batch[i]) == .orderedSame ? "" : tr)
                }
            } else {
                translated.append(contentsOf: Array(repeating: "", count: batch.count))
            }
            idx = end
        }
        translationCache[candidateId] = translated
        return translated
    }

    // MARK: - LRCLIB

    private func fetchLRCLibExact(title: String, artist: String, duration: Int) async -> [LyricCandidate] {
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        if duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(duration)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Klang-iOS/2.0 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let rec = try? JSONDecoder().decode(LRCLibRecord.self, from: data),
              let cand = makeLRCLibCandidate(rec) else {
            return []
        }
        return [cand]
    }

    private func fetchLRCLibSearch(query: String) async -> [LyricCandidate] {
        var comps = URLComponents(string: "https://lrclib.net/api/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("Klang-iOS/2.0 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let list = try? JSONDecoder().decode([LRCLibRecord].self, from: data) else {
            return []
        }
        return list.prefix(10).compactMap(makeLRCLibCandidate)
    }

    private func makeLRCLibCandidate(_ rec: LRCLibRecord) -> LyricCandidate? {
        let synced = (rec.syncedLyrics ?? "").isEmpty ? [] : parseLRC(rec.syncedLyrics ?? "")
        let plain = rec.plainLyrics
        if synced.isEmpty && (plain?.isEmpty ?? true) { return nil }
        let title = rec.trackName ?? "가사"
        let artist = rec.artistName ?? ""
        let dur = Int((rec.duration ?? 0).rounded())
        let cid = "lrclib:\(rec.id ?? 0):\(title):\(dur)"
        return LyricCandidate(
            id: cid,
            title: title,
            artist: artist,
            source: "LRCLIB",
            durationSeconds: dur,
            syncedLines: synced,
            plainText: plain
        )
    }

    // MARK: - Netease Cloud Music (Great for Korean/K-POP & Japanese Synced LRC)

    private func fetchNeteaseCandidates(query: String) async -> [LyricCandidate] {
        var comps = URLComponents(string: "https://music.163.com/api/search/get")!
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "4"),
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 7
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            return []
        }

        var out: [LyricCandidate] = []
        for song in songs.prefix(3) {
            guard let sid = song["id"] as? Int else { continue }
            let name = song["name"] as? String ?? ""
            let durMs = song["duration"] as? Int ?? 0
            let artists = (song["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")

            guard let lyrURL = URL(string: "https://music.163.com/api/song/lyric?id=\(sid)&lv=1&tv=-1") else { continue }
            var lreq = URLRequest(url: lyrURL)
            lreq.timeoutInterval = 6
            lreq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            lreq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

            guard let (ldata, lresp) = try? await URLSession.shared.data(for: lreq),
                  let lhttp = lresp as? HTTPURLResponse, lhttp.statusCode == 200,
                  let lroot = try? JSONSerialization.jsonObject(with: ldata) as? [String: Any],
                  let lrcObj = lroot["lrc"] as? [String: Any],
                  let lrcText = lrcObj["lyric"] as? String, !lrcText.isEmpty else { continue }

            let lines = parseLRC(lrcText).filter { line in
                // Strip Chinese metadata credit lines (作词/作曲/编曲) just like PC Klang!
                let t = line.text
                return !t.hasPrefix("作词") && !t.hasPrefix("作曲") && !t.hasPrefix("编曲") && !t.hasPrefix("制作人")
            }
            guard !lines.isEmpty else { continue }
            out.append(LyricCandidate(
                id: "netease:\(sid)",
                title: name,
                artist: artists,
                source: "Netease",
                durationSeconds: durMs / 1000,
                syncedLines: lines,
                plainText: nil
            ))
        }
        return out
    }

    // MARK: - Ranking & Helpers

    private func rankAndDeduplicate(_ list: [LyricCandidate], targetDuration: Int) -> [LyricCandidate] {
        var seen = Set<String>()
        var unique: [LyricCandidate] = []
        for c in list {
            let sig = "\(c.source):\(c.title.lowercased()):\(c.durationSeconds):\(c.isSynced)"
            if !seen.contains(sig) {
                seen.insert(sig)
                unique.append(c)
            }
        }
        return unique.sorted { a, b in
            if a.isSynced != b.isSynced { return a.isSynced }
            if targetDuration > 0 && a.durationSeconds > 0 && b.durationSeconds > 0 {
                let da = abs(a.durationSeconds - targetDuration)
                let db = abs(b.durationSeconds - targetDuration)
                if abs(da - db) > 3 { return da < db }
            }
            return a.source == "LRCLIB" && b.source != "LRCLIB"
        }.prefix(12).map { $0 }
    }

    private func translateBatch(_ text: String) async -> String? {
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: "ko"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text),
        ]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [[Any]] else {
            return nil
        }
        return segments.compactMap { $0.first as? String }.joined()
    }

    private func parseLRC(_ lrc: String) -> [LyricLine] {
        let pattern = #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var lines: [LyricLine] = []

        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let text = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            for m in matches {
                let minStr = ns.substring(with: m.range(at: 1))
                let secStr = ns.substring(with: m.range(at: 2))
                let fracStr = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : "0"
                let mins = Double(minStr) ?? 0
                let secs = Double(secStr) ?? 0
                let frac: Double
                if fracStr.count == 3 {
                    frac = (Double(fracStr) ?? 0) / 1000.0
                } else if fracStr.count == 2 {
                    frac = (Double(fracStr) ?? 0) / 100.0
                } else {
                    frac = (Double(fracStr) ?? 0) / 10.0
                }
                lines.append(LyricLine(timeSeconds: mins * 60.0 + secs + frac, text: text))
            }
        }
        return lines.sorted { $0.timeSeconds < $1.timeSeconds }
    }

    private func normalizeTitle(_ title: String) -> String {
        var s = title
        let patterns = [
            #"\s*[\(\[](?:official\s*(?:music\s*)?(?:video|audio|mv|lyric\s*video)|mv|m/v|lyrics?|live|audio|4k|hd|remastered)[^\)\]]*[\)\]]"#,
            #"\s*[\(\[](?:feat\.?|ft\.?)[^\)\]]*[\)\]]"#,
        ]
        for p in patterns {
            if let rx = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
