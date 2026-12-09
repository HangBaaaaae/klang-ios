import Foundation
import YouTubeKit

/// Resolves direct AVPlayer-native M4A audio stream URLs.
/// Tier 1: Direct YouTube `IOS` InnerTube player API (<250ms, verified HTTP 206 with AppleCoreMedia).
/// Tier 2: `YouTubeKit` (.local -> .remote) automatic fallback if Tier 1 is unavailable.
actor StreamResolver {
    static let shared = StreamResolver()

    private struct CachedURL {
        let url: URL
        let expiresAt: Date
    }

    private var cache: [String: CachedURL] = [:]

    func resolveAudioURL(videoId: String) async throws -> URL {
        if let cached = cache[videoId], cached.expiresAt > Date() {
            return cached.url
        }

        // Tier 1: Ultra-fast direct IOS InnerTube extraction (native audio/mp4 M4A)
        if let directURL = await resolveViaIOSInnertube(videoId: videoId) {
            cache[videoId] = CachedURL(url: directURL, expiresAt: Date().addingTimeInterval(20 * 60))
            return directURL
        }

        // Tier 2: YouTubeKit fallback (JS signature decipher + Cloudflare Worker remote fallback)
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
        cache[videoId] = CachedURL(url: stream.url, expiresAt: Date().addingTimeInterval(20 * 60))
        return stream.url
    }

    func invalidate(videoId: String) {
        cache.removeValue(forKey: videoId)
    }

    private func resolveViaIOSInnertube(videoId: String) async -> URL? {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            return nil
        }

        let payload: [String: Any] = [
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "context": [
                "client": [
                    "clientName": "IOS",
                    "clientVersion": "20.10.4",
                    "deviceMake": "Apple",
                    "deviceModel": "iPhone16,2",
                    "osName": "iPhone",
                    "osVersion": "18.3.2.22D82",
                    "hl": "ko",
                    "gl": "KR",
                ]
            ],
        ]

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)", forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let playability = root["playabilityStatus"] as? [String: Any],
              (playability["status"] as? String) == "OK",
              let streaming = root["streamingData"] as? [String: Any] else {
            return nil
        }

        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        var bestURL: URL?
        var bestBitrate = -1

        for fmt in adaptive {
            guard let mime = fmt["mimeType"] as? String,
                  mime.contains("audio/mp4"),
                  let urlStr = fmt["url"] as? String,
                  let parsed = URL(string: urlStr) else { continue }
            let br = fmt["bitrate"] as? Int ?? 0
            if br > bestBitrate {
                bestBitrate = br
                bestURL = parsed
            }
        }

        if let bestURL {
            return bestURL
        }

        // HLS manifest fallback if adaptive audio/mp4 wasn't returned directly
        if let hls = streaming["hlsManifestUrl"] as? String, let hlsURL = URL(string: hls) {
            return hlsURL
        }
        return nil
    }
}
