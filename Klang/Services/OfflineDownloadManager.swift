import Foundation

/// Manages offline M4A track downloads with a concurrency-limited queue (max 2 concurrent)
/// so batch-downloading large playlists never triggers rate-limits or device heat.
@MainActor
final class OfflineDownloadManager: ObservableObject {
    static let shared = OfflineDownloadManager()

    @Published private(set) var downloadedTracks: [Track] = []
    @Published private(set) var activeDownloads: Set<String> = []
    @Published private(set) var pendingQueue: [Track] = []
    @Published private(set) var failedQueue: [Track] = []
    @Published private(set) var totalBytes: Int64 = 0

    private let maxConcurrent = 2
    private let folderURL: URL
    private let indexURL: URL

    var totalInProgressCount: Int {
        activeDownloads.count + pendingQueue.count
    }

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.folderURL = docs.appendingPathComponent("KlangOffline", isDirectory: true)
        self.indexURL = docs.appendingPathComponent("klang_offline_index.json")
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        loadIndex()
        recalcStorage()
        NetworkMonitor.shared.registerReconnectHandler { [weak self] in
            self?.retryFailedDownloads()
        }
    }

    func retryFailedDownloads() {
        guard !failedQueue.isEmpty else { return }
        let toRetry = failedQueue
        failedQueue.removeAll()
        for t in toRetry where !isDownloaded(t.videoId) && !isDownloading(t.videoId) {
            pendingQueue.append(t)
        }
        drainQueue()
    }

    nonisolated func localFileURL(for videoId: String) -> URL? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let file = docs.appendingPathComponent("KlangOffline", isDirectory: true)
            .appendingPathComponent("\(videoId).m4a")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func isDownloaded(_ videoId: String) -> Bool {
        localFileURL(for: videoId) != nil
    }

    func isDownloading(_ videoId: String) -> Bool {
        activeDownloads.contains(videoId) || pendingQueue.contains { $0.videoId == videoId }
    }

    func download(_ track: Track) {
        guard !isDownloaded(track.videoId), !isDownloading(track.videoId) else { return }
        pendingQueue.append(track)
        drainQueue()
    }

    @discardableResult
    func downloadAll(_ tracks: [Track]) -> Int {
        var added = 0
        for track in tracks {
            if !isDownloaded(track.videoId) && !isDownloading(track.videoId) {
                pendingQueue.append(track)
                added += 1
            }
        }
        drainQueue()
        return added
    }

    private func drainQueue() {
        while activeDownloads.count < maxConcurrent, !pendingQueue.isEmpty {
            let track = pendingQueue.removeFirst()
            if isDownloaded(track.videoId) { continue }
            activeDownloads.insert(track.videoId)

            Task {
                defer {
                    activeDownloads.remove(track.videoId)
                    drainQueue()
                }
                do {
                    let resolved = try await StreamResolver.shared.resolveAudio(videoId: track.videoId)
                    var req = URLRequest(url: resolved.url)
                    req.setValue(resolved.userAgent, forHTTPHeaderField: "User-Agent")
                    let (tempURL, resp) = try await URLSession.shared.download(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        throw URLError(.badServerResponse)
                    }
                    let dest = folderURL.appendingPathComponent("\(track.videoId).m4a")
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try? FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: dest)

                    downloadedTracks.removeAll { $0.videoId == track.videoId }
                    downloadedTracks.insert(track, at: 0)
                    saveIndex()
                    recalcStorage()
                } catch {
                    await StreamResolver.shared.invalidate(videoId: track.videoId)
                    if !NetworkMonitor.shared.isConnected {
                        if !failedQueue.contains(where: { $0.videoId == track.videoId }) {
                            failedQueue.append(track)
                        }
                    } else {
                        ToastManager.shared.show("'\(track.title)' 오프라인 저장 실패", icon: "exclamationmark.triangle.fill")
                    }
                }
            }
        }
    }

    func delete(videoId: String) {
        let dest = folderURL.appendingPathComponent("\(videoId).m4a")
        try? FileManager.default.removeItem(at: dest)
        downloadedTracks.removeAll { $0.videoId == videoId }
        saveIndex()
        recalcStorage()
    }

    func clearAll() {
        pendingQueue.removeAll()
        if let files = try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil) {
            for f in files {
                try? FileManager.default.removeItem(at: f)
            }
        }
        downloadedTracks.removeAll()
        saveIndex()
        recalcStorage()
    }

    var formattedStorageSize: String {
        let mb = Double(totalBytes) / (1024.0 * 1024.0)
        if mb < 1.0 {
            return String(format: "%.0f KB", Double(totalBytes) / 1024.0)
        }
        return String(format: "%.1f MB", mb)
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([Track].self, from: data) else { return }
        downloadedTracks = list.filter { localFileURL(for: $0.videoId) != nil }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(downloadedTracks) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func recalcStorage() {
        var sum: Int64 = 0
        if let files = try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.fileSizeKey]) {
            for f in files {
                if let vals = try? f.resourceValues(forKeys: [.fileSizeKey]),
                   let sz = vals.fileSize {
                    sum += Int64(sz)
                }
            }
        }
        totalBytes = sum
    }
}
