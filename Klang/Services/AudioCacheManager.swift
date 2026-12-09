import Foundation

/// Automatic 250 MB LRU disk ring-buffer for recently played audio tracks.
/// Once a song plays once, replaying it starts in 0ms with zero cellular data!
@MainActor
final class AudioCacheManager: ObservableObject {
    static let shared = AudioCacheManager()

    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var cachedCount: Int = 0

    private let maxBytes: Int64 = 250 * 1024 * 1024 // 250 MB LRU limit
    private let folderURL: URL
    private var inFlight: Set<String> = []

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.folderURL = caches.appendingPathComponent("KlangAudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        recalcStats()
    }

    nonisolated func cachedFileURL(for videoId: String) -> URL? {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let file = caches.appendingPathComponent("KlangAudioCache", isDirectory: true)
            .appendingPathComponent("\(videoId).m4a")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        // Touch modification date for LRU recency!
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return file
    }

    /// Quietly caches a streamed M4A track in the background without blocking playback.
    func cacheInBackground(videoId: String, stream: ResolvedAudioStream) {
        guard !stream.url.isFileURL else { return }
        // Skip if already offline-saved or already cached or currently downloading
        if OfflineDownloadManager.shared.localFileURL(for: videoId) != nil { return }
        if cachedFileURL(for: videoId) != nil { return }
        if inFlight.contains(videoId) { return }
        // Skip very large streams (> 25 MB) to keep LRU cache nimble for standard tracks
        if let clen = stream.contentLength, clen > 25 * 1024 * 1024 { return }

        inFlight.insert(videoId)
        let folder = folderURL

        Task.detached(priority: .background) {
            defer {
                Task { @MainActor in
                    AudioCacheManager.shared.inFlight.remove(videoId)
                }
            }
            var req = URLRequest(url: stream.url)
            req.timeoutInterval = 25
            if !stream.userAgent.isEmpty {
                req.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
            }
            guard let (tempURL, resp) = try? await URLSession.shared.download(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return
            }
            let dest = folder.appendingPathComponent("\(videoId).m4a")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: tempURL, to: dest)
                await AudioCacheManager.shared.evictIfNeededAndRecalc()
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }
    }

    func clearAll() {
        if let files = try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil) {
            for f in files {
                try? FileManager.default.removeItem(at: f)
            }
        }
        totalBytes = 0
        cachedCount = 0
    }

    var formattedCacheSize: String {
        let mb = Double(totalBytes) / (1024.0 * 1024.0)
        if mb < 1.0 {
            return String(format: "%.0f KB", Double(totalBytes) / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }

    private func evictIfNeededAndRecalc() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: keys) else {
            return
        }
        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }
        var entries: [Entry] = files.compactMap { url in
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  let sz = vals.fileSize else { return nil }
            return Entry(url: url, size: Int64(sz), modified: vals.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        if total > maxBytes {
            entries.sort { $0.modified < $1.modified } // Evict least recently played first
            while total > maxBytes, !entries.isEmpty {
                let oldest = entries.removeFirst()
                try? FileManager.default.removeItem(at: oldest.url)
                total -= oldest.size
            }
        }
        totalBytes = max(0, total)
        cachedCount = entries.count
    }

    private func recalcStats() {
        evictIfNeededAndRecalc()
    }
}
