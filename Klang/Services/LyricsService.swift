import Foundation

struct LyricsResult {
    let syncedLines: [LyricLine]
    let plainText: String?
    let source: String

    var isSynced: Bool { !syncedLines.isEmpty }
    var isEmpty: Bool { syncedLines.isEmpty && (plainText?.isEmpty ?? true) }

    /// True if lyrics contain mostly non-Korean text (e.g., English/Japanese) worth translating.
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

private struct LRCLibResponse: Decodable {
    let syncedLyrics: String?
    let plainLyrics: String?
}

/// Fetches time-synced LRC lyrics from LRCLIB and provides on-demand Korean line translations.
actor LyricsService {
    static let shared = LyricsService()

    private var cache: [String: LyricsResult] = [:]
    private var translationCache: [String: [String]] = [:]

    func fetchLyrics(for track: Track) async -> LyricsResult {
        if let cached = cache[track.videoId] {
            return cached
        }

        let cleanTitle = normalizeTitle(track.title)
        let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        if let result = await queryExact(title: cleanTitle, artist: cleanArtist, duration: track.durationSeconds),
           !result.isEmpty {
            cache[track.videoId] = result
            return result
        }

        if let result = await querySearch(query: "\(cleanArtist) \(cleanTitle)"),
           !result.isEmpty {
            cache[track.videoId] = result
            return result
        }

        if let result = await querySearch(query: cleanTitle), !result.isEmpty {
            cache[track.videoId] = result
            return result
        }

        let empty = LyricsResult(syncedLines: [], plainText: nil, source: "")
        cache[track.videoId] = empty
        return empty
    }

    func translateLinesToKorean(videoId: String, lines: [String]) async -> [String] {
        if let cached = translationCache[videoId], cached.count == lines.count {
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
                    // Omit redundant translation when identical to original
                    translated.append(tr.caseInsensitiveCompare(batch[i]) == .orderedSame ? "" : tr)
                }
            } else {
                translated.append(contentsOf: Array(repeating: "", count: batch.count))
            }
            idx = end
        }
        translationCache[videoId] = translated
        return translated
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

    private func queryExact(title: String, artist: String, duration: Int) async -> LyricsResult? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        if duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(duration)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Klang-iOS/1.0 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode(LRCLibResponse.self, from: data) else {
            return nil
        }
        return buildResult(from: decoded)
    }

    private func querySearch(query: String) async -> LyricsResult? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Klang-iOS/1.0 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode([LRCLibResponse].self, from: data) else {
            return nil
        }
        if let synced = decoded.first(where: { !($0.syncedLyrics ?? "").isEmpty }) {
            return buildResult(from: synced)
        }
        if let plain = decoded.first(where: { !($0.plainLyrics ?? "").isEmpty }) {
            return buildResult(from: plain)
        }
        return nil
    }

    private func buildResult(from resp: LRCLibResponse) -> LyricsResult {
        if let synced = resp.syncedLyrics, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty {
                return LyricsResult(syncedLines: lines, plainText: resp.plainLyrics, source: "LRCLIB")
            }
        }
        return LyricsResult(syncedLines: [], plainText: resp.plainLyrics, source: "LRCLIB")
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
