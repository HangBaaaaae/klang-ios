import Foundation

/// Manages offline M4A track downloads so saved songs play with zero cellular data
/// (and still pass cleanly through Klang's 64-bit C99 Studio DSP).
@MainActor
final class OfflineDownloadManager: ObservableObject {
    static let shared = OfflineDownloadManager()

    @Published private(set) var downloadedTracks: [Track] = []
    @Published private(set) var activeDownloads: Set<String> = []
    @Published private(set) var totalBytes: Int64 = 0

    private let folderURL: URL
    private let indexURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.folderURL = docs.appendingPathComponent("KlangOffline", isDirectory: true)
        self.indexURL = docs.appendingPathComponent("klang_offline_index.json")
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        loadIndex()
        recalcStorage()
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
        activeDownloads.contains(videoId)
    }

    func download(_ track: Track) {
        guard !isDownloaded(track.videoId), !activeDownloads.contains(track.videoId) else { return }
        activeDownloads.insert(track.videoId)

        Task {
            defer {
                activeDownloads.remove(track.videoId)
            }
            do {
                let resolved = try await StreamResolver.shared.resolveAudio(videoId: track.videoId)
                var req = URLRequest(url: resolved.url)
                req.setValue(resolved.userAgent, forHTTPHeaderField: "User-Agent")
                let (tempURL, resp) = try await URLSession.shared.download(for: req)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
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
        // Filter out any missing files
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
