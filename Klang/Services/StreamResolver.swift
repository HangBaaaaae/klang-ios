import Foundation
import YouTubeKit

/// Resolves direct AVPlayer-native M4A/MP4 audio stream URLs via YouTubeKit
/// with automatic `.local` -> `.remote` fallback and short-term URL caching.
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

        let yt = YouTube(videoID: videoId, methods: [.local, .remote])
        let streams = try await yt.streams

        // Prefer highest-bitrate audio-only M4A/native stream for AVPlayer + lowest cellular data usage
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
}
