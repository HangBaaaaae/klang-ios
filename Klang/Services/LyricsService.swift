import Foundation

struct LyricCandidate: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    let source: String       // "Apple Music", "LyricsPlus", "LRCLIB", "Netease"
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

    var sampleBodyText: String {
        if !syncedLines.isEmpty {
            return syncedLines.prefix(24).map(\.text).joined(separator: " ")
        }
        return String((plainText ?? "").prefix(600))
    }

    var needsKoreanTranslation: Bool {
        let sample = sampleBodyText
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

private struct ITunesSearchResponse: Decodable {
    let results: [ITunesTrack]?
}

private struct ITunesTrack: Decodable {
    let trackName: String?
    let artistName: String?
    let collectionName: String?
    let trackTimeMillis: Int?
}

private struct LyricsPlusResponse: Decodable {
    struct Metadata: Decodable {
        let source: String?
        let title: String?
        let artist: String?
        let totalDuration: String?
    }
    struct Syllable: Decodable {
        let time: Double?
        let duration: Double?
        let text: String?
    }
    struct Line: Decodable {
        let time: Double?
        let text: String?
        let syllabus: [Syllable]?
    }
    let metadata: Metadata?
    let lyrics: [Line]?
}

private struct SponsorBlockSegment: Decodable {
    let segment: [Double]?
}

/// Korean-first Multi-Source Synced Lyrics Engine:
/// 1. iTunes US Global Metadata Bridge (maps Korean titles like "아일릿 체포하겠어" -> "ILLIT - You're Under Arrest")
/// 2. Apple Music / LyricsPlus official synced lyrics (authentic Hangul!)
/// 3. LRCLIB synced & plain lyrics (queried with both global iTunes & Korean metadata)
/// 4. Strictly sanitized Netease fallback (blocks Chinese covers, 中文版, and Chinese-only lyric spam)
actor LyricsService {
    static let shared = LyricsService()

    private var candidateCache: [String: [LyricCandidate]] = [:]
    private var translationCache: [String: [String]] = [:]

    private static var lyricsDiskFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("KlangLyricsCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func diskCandidatesURL(for videoId: String) -> URL {
        let safe = videoId.replacingOccurrences(of: "/", with: "_")
        return Self.lyricsDiskFolder.appendingPathComponent("lyr_\(safe).json")
    }

    private func diskTranslationURL(for candidateId: String) -> URL {
        let safe = Data(candidateId.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .prefix(48)
        return Self.lyricsDiskFolder.appendingPathComponent("tr_\(safe).json")
    }

    func fetchCandidates(for track: Track, customQuery: String? = nil) async -> [LyricCandidate] {
        let trimmedCustom = customQuery?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isManual = (trimmedCustom != nil && !(trimmedCustom?.isEmpty ?? true))
        let cacheKey = isManual ? "q:\(trimmedCustom!.lowercased())" : "v:\(track.videoId)"
        if let cached = candidateCache[cacheKey], !cached.isEmpty {
            return cached
        }
        // Offline-first 0ms disk lyrics cache! Works seamlessly in Airplane Mode & subways!
        if !isManual,
           let data = try? Data(contentsOf: diskCandidatesURL(for: track.videoId)),
           let diskList = try? JSONDecoder().decode([LyricCandidate].self, from: data),
           !diskList.isEmpty {
            candidateCache[cacheKey] = diskList
            return diskList
        }

        let cleanTitle = Self.normalizeTitle(track.title)
        let cleanArtist = Self.normalizeArtist(track.artist)
        let primaryQuery = isManual ? trimmedCustom! : "\(cleanArtist) \(cleanTitle)".trimmingCharacters(in: .whitespaces)

        // Step 1: Fast iTunes US metadata bridge (~200ms) so Korean songs hit Apple Music & LRCLIB accurately!
        let itunesMatches = await resolveITunesMetadata(query: primaryQuery, targetDuration: isManual ? 0 : track.durationSeconds)
        let topITunes = itunesMatches.first

        // Step 2: Parallel multi-provider fetches
        async let appleFromITunesTask = fetchLyricsPlusOptional(topITunes, fallbackDuration: track.durationSeconds)
        let shouldQueryRawApple = !isManual && !(
            topITunes != nil
            && topITunes!.title.caseInsensitiveCompare(cleanTitle) == .orderedSame
            && topITunes!.artist.caseInsensitiveCompare(cleanArtist) == .orderedSame
        )
        async let appleFromRawTask: [LyricCandidate] = shouldQueryRawApple
            ? fetchLyricsPlus(title: cleanTitle, artist: cleanArtist, album: track.album, duration: track.durationSeconds)
            : []
        async let lrcITunesExactTask = fetchLRCLibExactOptional(topITunes)
        async let lrcITunesSearchTask: [LyricCandidate] = topITunes != nil
            ? fetchLRCLibSearch(query: "\(topITunes!.artist) \(topITunes!.title)")
            : []
        async let lrcRawExactTask: [LyricCandidate] = isManual
            ? []
            : fetchLRCLibExact(title: cleanTitle, artist: cleanArtist, duration: track.durationSeconds)
        async let lrcRawSearchTask = fetchLRCLibSearch(query: primaryQuery)
        async let lrcTitleOnlyTask: [LyricCandidate] = isManual
            ? []
            : fetchLRCLibSearch(query: cleanTitle)
        // Netease queried only as sanitized backup (never overrides Apple Music / LRCLIB with Chinese junk)
        async let neteaseTask = fetchNeteaseCandidates(query: primaryQuery)

        let combined = await (
            appleFromITunesTask
            + appleFromRawTask
            + lrcITunesExactTask
            + lrcITunesSearchTask
            + lrcRawExactTask
            + lrcRawSearchTask
            + lrcTitleOnlyTask
            + neteaseTask
        )

        let contextString = isManual ? trimmedCustom! : "\(track.title) \(track.artist)"
        let wantsHangul = Self.containsHangul(contextString)
        let wantsChinese = Self.containsHanzi(contextString) && !wantsHangul && !Self.containsKana(contextString)

        let ranked = rankAndFilter(
            combined,
            targetDuration: isManual ? (topITunes?.durationSeconds ?? 0) : track.durationSeconds,
            wantsHangul: wantsHangul,
            wantsChinese: wantsChinese
        )
        if !ranked.isEmpty {
            candidateCache[cacheKey] = ranked
            if !isManual, let data = try? JSONEncoder().encode(ranked) {
                try? data.write(to: diskCandidatesURL(for: track.videoId), options: .atomic)
            }
        }
        return ranked
    }

    /// Saves a manually selected lyric candidate to disk for this track so offline replay remembers it!
    func persistSelectedCandidate(_ candidate: LyricCandidate, for videoId: String) {
        var existing = candidateCache["v:\(videoId)"] ?? []
        existing.removeAll { $0.id == candidate.id }
        existing.insert(candidate, at: 0)
        candidateCache["v:\(videoId)"] = existing
        if let data = try? JSONEncoder().encode(existing) {
            try? data.write(to: diskCandidatesURL(for: videoId), options: .atomic)
        }
    }

    func translateLinesToKorean(candidateId: String, lines: [String]) async -> [String] {
        if let cached = translationCache[candidateId], cached.count == lines.count {
            return cached
        }
        if let data = try? Data(contentsOf: diskTranslationURL(for: candidateId)),
           let diskTr = try? JSONDecoder().decode([String].self, from: data),
           diskTr.count == lines.count {
            translationCache[candidateId] = diskTr
            return diskTr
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
        if let data = try? JSONEncoder().encode(translated) {
            try? data.write(to: diskTranslationURL(for: candidateId), options: .atomic)
        }
        return translated
    }

    /// Queries SponsorBlock `music_offtopic` to detect leading MV intros/dialogue (e.g. 2s-60s)
    /// so studio synced lyrics align automatically onto Music Videos without manual offset!
    func fetchSponsorBlockIntroOffset(videoId: String) async -> Double {
        guard videoId.count == 11,
              var comps = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments") else { return 0 }
        comps.queryItems = [
            URLQueryItem(name: "videoID", value: videoId),
            URLQueryItem(name: "category", value: "music_offtopic"),
        ]
        guard let url = comps.url else { return 0 }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        req.setValue("Klang-iOS/2.2", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let segments = try? JSONDecoder().decode([SponsorBlockSegment].self, from: data) else {
            return 0
        }

        // Find a leading non-music intro segment starting near 0s (<= 3.0s) lasting 2.0s..60.0s
        for seg in segments {
            guard let bounds = seg.segment, bounds.count == 2 else { continue }
            let start = bounds[0]
            let end = bounds[1]
            if start <= 3.0 && end >= 2.0 && end <= 60.0 {
                return end
            }
        }
        return 0
    }

    // MARK: - Provider 0: iTunes US Official Metadata Bridge

    private struct ResolvedITunes {
        let title: String
        let artist: String
        let album: String
        let durationSeconds: Int
    }

    private func resolveITunesMetadata(query: String, targetDuration: Int) async -> [ResolvedITunes] {
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "country", value: "US"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.5
        req.setValue("Klang-iOS/2.0", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data),
              let results = decoded.results else {
            return []
        }

        let badKeywords = ["instrumental", "karaoke", "inst.", "(inst)", "sped up", "slowed", "remix"]
        let queryLower = query.lowercased()

        var matches: [ResolvedITunes] = []
        for item in results {
            guard let t = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
                  let a = item.artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty else { continue }
            let tl = t.lowercased()
            if badKeywords.contains(where: { tl.contains($0) && !queryLower.contains($0) }) { continue }
            let dur = (item.trackTimeMillis ?? 0) / 1000
            if targetDuration > 0 && dur > 0 && abs(dur - targetDuration) > 25 { continue }
            matches.append(ResolvedITunes(title: t, artist: a, album: item.collectionName ?? "", durationSeconds: dur))
        }
        return matches
    }

    private func fetchLyricsPlusOptional(_ it: ResolvedITunes?, fallbackDuration: Int) async -> [LyricCandidate] {
        guard let it else { return [] }
        return await fetchLyricsPlus(
            title: it.title,
            artist: it.artist,
            album: it.album,
            duration: it.durationSeconds > 0 ? it.durationSeconds : fallbackDuration
        )
    }

    private func fetchLRCLibExactOptional(_ it: ResolvedITunes?) async -> [LyricCandidate] {
        guard let it else { return [] }
        return await fetchLRCLibExact(title: it.title, artist: it.artist, duration: it.durationSeconds)
    }

    // MARK: - Provider 1: Apple Music / LyricsPlus Official Synced Lyrics

    private func fetchLyricsPlus(title: String, artist: String, album: String, duration: Int) async -> [LyricCandidate] {
        guard !title.isEmpty, !artist.isEmpty,
              var comps = URLComponents(string: "https://lyricsplus.binimum.org/v2/lyrics/get") else { return [] }
        var items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "source", value: "apple,lyricsplus,musixmatch,spotify"),
        ]
        if !album.isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        if duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(duration)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 5.5
        req.setValue("Klang-iOS/2.0", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode(LyricsPlusResponse.self, from: data),
              let rawLines = decoded.lyrics, !rawLines.isEmpty else {
            return []
        }

        let lines: [LyricLine] = rawLines.compactMap { item in
            guard let ms = item.time, let txt = item.text?.trimmingCharacters(in: .whitespacesAndNewlines), !txt.isEmpty else {
                return nil
            }
            let words: [LyricWord] = (item.syllabus ?? []).compactMap { syl in
                guard let st = syl.time, let wtxt = syl.text, !wtxt.isEmpty else { return nil }
                let dur = max(0.04, (syl.duration ?? 200.0) / 1000.0)
                return LyricWord(timeSeconds: max(0, st / 1000.0), durationSeconds: dur, text: wtxt)
            }
            return LyricLine(timeSeconds: max(0, ms / 1000.0), text: txt, words: words)
        }.sorted { $0.timeSeconds < $1.timeSeconds }

        guard lines.count >= 4 else { return [] }

        let meta = decoded.metadata
        let rawSource = (meta?.source ?? "LyricsPlus").lowercased()
        let label = (rawSource == "apple" || rawSource == "lrc.red") ? "Apple Music" : "LyricsPlus"
        let outTitle = (meta?.title?.isEmpty == false) ? meta!.title! : title
        let outArtist = (meta?.artist?.isEmpty == false) ? meta!.artist! : artist
        let parsedDur = parseDurationString(meta?.totalDuration) ?? duration

        return [
            LyricCandidate(
                id: "lp:\(label):\(outTitle.lowercased()):\(outArtist.lowercased()):\(parsedDur)",
                title: outTitle,
                artist: outArtist,
                source: label,
                durationSeconds: parsedDur,
                syncedLines: lines,
                plainText: nil
            )
        ]
    }

    // MARK: - Provider 2: LRCLIB

    private func fetchLRCLibExact(title: String, artist: String, duration: Int) async -> [LyricCandidate] {
        guard !title.isEmpty, !artist.isEmpty,
              var comps = URLComponents(string: "https://lrclib.net/api/get") else { return [] }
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
        req.timeoutInterval = 6.0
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
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6.5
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

    // MARK: - Provider 3: Sanitized Netease Backup (Blocks Chinese Cover Spam!)

    private func fetchNeteaseCandidates(query: String) async -> [LyricCandidate] {
        guard !query.isEmpty,
              let url = URL(string: "https://music.163.com/api/cloudsearch/pc") else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5.5
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("os=pc; appver=2.9.7", forHTTPHeaderField: "Cookie")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComps = URLComponents()
        bodyComps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "4"),
            URLQueryItem(name: "offset", value: "0"),
        ]
        req.httpBody = bodyComps.percentEncodedQuery?.data(using: .utf8)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            return []
        }

        let blockedTerms = ["中文版", "翻唱", "纯音乐", "伴奏", "dj版", "inst.", "(inst)", "remix", "karaoke", "cover", "小迷妹"]
        var out: [LyricCandidate] = []

        for song in songs.prefix(3) {
            guard let sid = song["id"] as? Int else { continue }
            let name = song["name"] as? String ?? ""
            let durMs = (song["dt"] as? Int) ?? (song["duration"] as? Int) ?? 0
            let arList = (song["ar"] as? [[String: Any]]) ?? (song["artists"] as? [[String: Any]]) ?? []
            let artists = arList.compactMap { $0["name"] as? String }.joined(separator: ", ")

            let combinedMeta = "\(name) \(artists)".lowercased()
            if blockedTerms.contains(where: { combinedMeta.contains($0) }) { continue }

            guard let lyrURL = URL(string: "https://music.163.com/api/song/lyric?id=\(sid)&lv=1&tv=-1") else { continue }
            var lreq = URLRequest(url: lyrURL)
            lreq.timeoutInterval = 5.0
            lreq.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            lreq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            lreq.setValue("os=pc; appver=2.9.7", forHTTPHeaderField: "Cookie")

            guard let (ldata, lresp) = try? await URLSession.shared.data(for: lreq),
                  let lhttp = lresp as? HTTPURLResponse, lhttp.statusCode == 200,
                  let lroot = try? JSONSerialization.jsonObject(with: ldata) as? [String: Any],
                  let lrcObj = lroot["lrc"] as? [String: Any],
                  let lrcText = lrcObj["lyric"] as? String, !lrcText.isEmpty else { continue }

            let lines = parseLRC(lrcText).filter { !Self.isCreditLine($0.text) }
            guard lines.count >= 4 else { continue }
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

    // MARK: - Anti-Chinese Spam Filter & Korean-First Ranking

    private func rankAndFilter(
        _ list: [LyricCandidate],
        targetDuration: Int,
        wantsHangul: Bool,
        wantsChinese: Bool
    ) -> [LyricCandidate] {
        var seen = Set<String>()
        var filtered: [(score: Int, cand: LyricCandidate)] = []

        for c in list {
            let body = c.sampleBodyText
            guard !body.isEmpty else { continue }

            // HARD REJECT Chinese-only lyrics / Chinese cover songs unless user explicitly searched in Chinese Hanzi!
            if !wantsChinese {
                if Self.isChineseDominated(body) { continue }
                if c.source == "Netease" && Self.containsHanzi(c.artist) && !Self.containsHangul(body) {
                    continue
                }
            }

            let sig = "\(c.source):\(c.title.lowercased()):\(c.durationSeconds):\(c.isSynced):\(c.previewText.prefix(18))"
            if seen.contains(sig) { continue }
            seen.insert(sig)

            var score = 0
            if c.isSynced { score += 50 }

            switch c.source {
            case "Apple Music": score += 28
            case "LyricsPlus": score += 20
            case "LRCLIB": score += 16
            default: score += 2 // Netease sits cleanly below Apple Music & LRCLIB
            }

            if wantsHangul {
                if Self.containsHangul(body) {
                    score += 35
                } else {
                    // Demote romanized-only lyrics (e.g. "Saekki songarak...") below authentic Hangul
                    score -= 18
                }
            }

            if targetDuration > 0 && c.durationSeconds > 0 {
                let diff = abs(c.durationSeconds - targetDuration)
                if diff <= 3 {
                    score += 25
                } else if diff <= 8 {
                    score += 12
                } else if diff > 25 {
                    score -= 22
                }
            }

            filtered.append((score, c))
        }

        return filtered
            .sorted { $0.score > $1.score }
            .prefix(12)
            .map(\.cand)
    }

    // MARK: - Script Detection & Text Cleaning Helpers

    private static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
    }

    private static func containsKana(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x3040...0x309F).contains($0.value) || (0x30A0...0x30FF).contains($0.value) }
    }

    private static func containsHanzi(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// Detects Chinese-only lyrics (Hanzi present without Japanese Kana or Korean Hangul).
    private static func isChineseDominated(_ s: String) -> Bool {
        var hanzi = 0
        var hangul = 0
        var kana = 0
        var letters = 0
        for sc in s.unicodeScalars {
            let v = sc.value
            if (0x4E00...0x9FFF).contains(v) {
                hanzi += 1
                letters += 1
            } else if (0xAC00...0xD7A3).contains(v) || (0x3131...0x318E).contains(v) {
                hangul += 1
                letters += 1
            } else if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                kana += 1
                letters += 1
            } else if CharacterSet.letters.contains(sc) {
                letters += 1
            }
        }
        guard letters > 0 else { return false }
        if kana >= 3 { return false } // Japanese lyrics use Kanji + Kana
        if hangul >= 4 && hanzi <= 3 { return false } // Korean lyrics with rare Hanja
        if hanzi >= 6 && hangul == 0 { return true }
        return Double(hanzi) / Double(letters) > 0.18
    }

    private static func isCreditLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "作词", "作曲", "编曲", "制作人", "混音", "母带", "录音", "监制", "出品",
            "词 :", "曲 :", "词:", "曲:", "和声", "吉他", "钢琴", "贝斯", "鼓", "弦乐",
            "发行", "版权", "统筹", "Lyrics by", "Composed by", "Arranged by", "Produced by"
        ]
        return prefixes.contains { t.localizedCaseInsensitiveHasPrefix($0) }
    }

    private func parseDurationString(_ str: String?) -> Int? {
        guard let str, !str.isEmpty else { return nil }
        let parts = str.split(separator: ":")
        if parts.count == 2, let m = Int(parts[0]), let s = Double(parts[1]) {
            return m * 60 + Int(s.rounded())
        }
        return nil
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

    static func normalizeTitle(_ title: String) -> String {
        var s = title
        let patterns = [
            #"\s*[\(\[](?:official\s*(?:music\s*)?(?:video|audio|mv|lyric\s*video)|mv|m/v|lyrics?|live|audio|4k|hd|remastered|prod\.?[^\)\]]*)[^\)\]]*[\)\]]"#,
            #"\s*[\(\[](?:feat\.?|ft\.?)[^\)\]]*[\)\]]"#,
        ]
        for p in patterns {
            if let rx = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) {
                s = rx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizeArtist(_ artist: String) -> String {
        var s = artist.replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
        // Strip bilingual parentheses like "아일릿 (ILLIT)" -> prefer clean first token for search
        if let range = s.range(of: #"\s*[\(\[].*?[\)\]]"#, options: .regularExpression) {
            let stripped = s.replacingCharacters(in: range, with: "").trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty { s = stripped }
        }
        if let first = s.components(separatedBy: " 및 ").first, !first.isEmpty {
            s = first
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension String {
    func localizedCaseInsensitiveHasPrefix(_ prefix: String) -> Bool {
        range(of: prefix, options: [.anchored, .caseInsensitive]) != nil
    }
}
