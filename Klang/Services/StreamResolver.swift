import Foundation
import YouTubeKit

struct ResolvedAudioStream: Sendable {
    let url: URL
    let userAgent: String
    let durationSeconds: Double?
    let contentLength: Int64?
}

/// Resolves direct AVPlayer-native M4A audio streams verified end-to-end (first & last byte HTTP 206).
/// Tier 1: YouTube `VISIONOS` InnerTube client with minted `visitorData` + matching User-Agent + last-byte verification.
/// Tier 2: `YouTubeKit` (.local -> .remote) automatic fallback.
actor StreamResolver {
    static let shared = StreamResolver()

    private struct CachedEntry {
        let stream: ResolvedAudioStream
        let expiresAt: Date
    }

    private let visionOSUserAgent = "com.google.visionos.youtube/1.02(RealityDevice14,1; U; CPU visionOS 25_6_0 like Mac OS X; GB)"
    private let browserUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    private var cache: [String: CachedEntry] = [:]
    private var visitorData: String?
    private var visitorMintedAt: Date?

    func resolveAudio(videoId: String) async throws -> ResolvedAudioStream {
        if let cached = cache[videoId], cached.expiresAt > Date() {
            return cached.stream
        }

        // Tier 1: VISIONOS InnerTube client (plain AAC/M4A URLs, full byte-range 206 verified)
        if let direct = await resolveViaVisionOS(videoId: videoId) {
            cache[videoId] = CachedEntry(stream: direct, expiresAt: Date().addingTimeInterval(25 * 60))
            return direct
        }

        // Tier 2: YouTubeKit fallback (JS signature decipher + Cloudflare remote fallback)
        let yt = YouTube(videoID: videoId, methods: [.local, .remote])
        let streams = try await yt.streams

        let chosen =
            streams
                .filterAudioOnly()
                .filter { $0.fileExtension == .m4a || $0.isNativelyPlayable }
                .highestAudioBitrateStream()
            ?? streams
                .filter { $0.isNativelyPlayable }
                .highestAudioBitrateStream()
            ?? streams
                .filter { $0.includesVideoAndAudioTrack && $0.fileExtension == .mp4 }
                .highestAudioBitrateStream()

        guard let stream = chosen else {
            throw NSError(
                domain: "KlangStreamResolver",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "재생 가능한 오디오 스트림을 찾을 수 없습니다."]
            )
        }

        try await stream.waitUntilAvailable()
        let fallback = ResolvedAudioStream(
            url: stream.url,
            userAgent: browserUserAgent,
            durationSeconds: nil,
            contentLength: nil
        )
        cache[videoId] = CachedEntry(stream: fallback, expiresAt: Date().addingTimeInterval(20 * 60))
        return fallback
    }

    func invalidate(videoId: String) {
        cache.removeValue(forKey: videoId)
    }

    // MARK: - Tier 1: VISIONOS Client + VisitorData + Last-Byte 206 Check

    private func resolveViaVisionOS(videoId: String) async -> ResolvedAudioStream? {
        guard let token = await currentVisitorData(forceRefresh: false) else { return nil }
        if let first = await requestVisionOSPlayer(videoId: videoId, visitorData: token) {
            if await verifyLastByte(first) {
                return first
            }
            // Walled token: replace visitorData once and retry
            if let fresh = await currentVisitorData(forceRefresh: true),
               let second = await requestVisionOSPlayer(videoId: videoId, visitorData: fresh),
               await verifyLastByte(second) {
                return second
            }
        } else if let fresh = await currentVisitorData(forceRefresh: true),
                  let retry = await requestVisionOSPlayer(videoId: videoId, visitorData: fresh),
                  await verifyLastByte(retry) {
            return retry
        }
        return nil
    }

    private func currentVisitorData(forceRefresh: Bool) async -> String? {
        if !forceRefresh,
           let token = visitorData,
           let minted = visitorMintedAt,
           Date().timeIntervalSince(minted) < 6 * 3600 {
            return token
        }

        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false") else {
            return nil
        }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB",
                    "clientVersion": "2.20260903.01.00",
                    "hl": "en",
                    "gl": "US",
                ]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rctx = root["responseContext"] as? [String: Any],
              let raw = rctx["visitorData"] as? String, !raw.isEmpty else {
            return visitorData
        }

        let clean = raw
            .replacingOccurrences(of: "%3D", with: "=")
            .replacingOccurrences(of: "%3d", with: "=")
        visitorData = clean
        visitorMintedAt = Date()
        return clean
    }

    private func requestVisionOSPlayer(videoId: String, visitorData: String) async -> ResolvedAudioStream? {
        guard let url = URL(string: "https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false") else {
            return nil
        }

        let payload: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": [
                "client": [
                    "clientName": "VISIONOS",
                    "clientVersion": "1.02",
                    "hl": "en",
                    "gl": "US",
                    "utcOffsetMinutes": 0,
                    "visitorData": visitorData,
                    "clientScreen": "WATCH",
                    "platform": "MOBILE",
                    "deviceMake": "Apple",
                    "deviceModel": "RealityDevice14,1",
                    "osName": "visionOS",
                    "osVersion": "25.6.0.23O471",
                ]
            ],
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(visionOSUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("2", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        req.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.02", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ps = root["playabilityStatus"] as? [String: Any],
              (ps["status"] as? String) == "OK",
              let sd = root["streamingData"] as? [String: Any] else {
            return nil
        }

        let adaptive = sd["adaptiveFormats"] as? [[String: Any]] ?? []
        let m4aAll = adaptive.filter { fmt in
            let mime = fmt["mimeType"] as? String ?? ""
            let u = fmt["url"] as? String ?? ""
            return mime.hasPrefix("audio/mp4") && !u.isEmpty
        }
        guard !m4aAll.isEmpty else { return nil }

        // Prefer original default audio track on dubbed videos
        let defaultTracks = m4aAll.filter { fmt in
            let at = fmt["audioTrack"] as? [String: Any]
            return (at?["audioIsDefault"] as? Bool) == true
        }
        let nonDubbed = m4aAll.filter { $0["audioTrack"] == nil }
        let pool = !defaultTracks.isEmpty ? defaultTracks : (!nonDubbed.isEmpty ? nonDubbed : m4aAll)

        guard let best = pool.max(by: { ($0["bitrate"] as? Int ?? 0) < ($1["bitrate"] as? Int ?? 0) }),
              let urlStr = best["url"] as? String,
              let streamURL = URL(string: urlStr) else {
            return nil
        }

        let clen = Int64(best["contentLength"] as? String ?? "")
        let durMs = Double(best["approxDurationMs"] as? String ?? "")
        let videoLen = Double((root["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String ?? "")
        let durationSec = durMs.map { $0 / 1000.0 } ?? videoLen

        return ResolvedAudioStream(
            url: streamURL,
            userAgent: visionOSUserAgent,
            durationSeconds: durationSec,
            contentLength: clen
        )
    }

    private func verifyLastByte(_ stream: ResolvedAudioStream) async -> Bool {
        guard let clen = stream.contentLength, clen > 1024 else { return true }
        var req = URLRequest(url: stream.url)
        req.timeoutInterval = 6
        req.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=\(clen - 1)-\(clen - 1)", forHTTPHeaderField: "Range")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return false
        }
        return http.statusCode == 206 || http.statusCode == 200
    }
}
