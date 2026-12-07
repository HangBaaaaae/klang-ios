import Foundation

struct LyricsResult {
    let syncedLines: [LyricLine]
    let plainText: String?
    let source: String

    var isSynced: Bool { !syncedLines.isEmpty }
    var isEmpty: Bool { syncedLines.isEmpty && (plainText?.isEmpty ?? true) }
}

private struct LRCLibResponse: Decodable {
    let syncedLyrics: String?
    let plainLyrics: String?
}

/// Fetches time-synced LRC lyrics from LRCLIB with clean title normalization.
actor LyricsService {
    static let shared = LyricsService()

    private var cache: [String: LyricsResult] = [:]

    func fetchLyrics(for track: Track) async -> LyricsResult {
        if let cached = cache[track.videoId] {
            return cached
        }

        let cleanTitle = normalizeTitle(track.title)
        let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Direct exact lookup
        if let result = await queryExact(title: cleanTitle, artist: cleanArtist, duration: track.durationSeconds),
           !result.isEmpty {
            cache[track.videoId] = result
            return result
        }

        // 2. Fuzzy search lookup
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
        req.setValue("Klang-iOS/0.1 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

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
        req.setValue("Klang-iOS/0.1 (https://github.com/HangBaaaaae/klang-ios)", forHTTPHeaderField: "User-Agent")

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
