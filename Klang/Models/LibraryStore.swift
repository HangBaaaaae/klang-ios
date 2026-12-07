import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published var likedTracks: [Track] = []
    @Published var recentTracks: [Track] = []
    @Published var playlists: [UserPlaylist] = []

    private let likedURL: URL
    private let recentURL: URL
    private let playlistsURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.likedURL = docs.appendingPathComponent("klang_liked.json")
        self.recentURL = docs.appendingPathComponent("klang_recent.json")
        self.playlistsURL = docs.appendingPathComponent("klang_playlists.json")
        loadAll()
    }

    func isLiked(_ track: Track) -> Bool {
        likedTracks.contains { $0.videoId == track.videoId }
    }

    func toggleLike(_ track: Track) {
        if let idx = likedTracks.firstIndex(where: { $0.videoId == track.videoId }) {
            likedTracks.remove(at: idx)
        } else {
            likedTracks.insert(track, at: 0)
        }
        save(likedTracks, to: likedURL)
    }

    func recordPlay(_ track: Track) {
        recentTracks.removeAll { $0.videoId == track.videoId }
        recentTracks.insert(track, at: 0)
        if recentTracks.count > 80 {
            recentTracks = Array(recentTracks.prefix(80))
        }
        save(recentTracks, to: recentURL)
    }

    func createPlaylist(name: String, initialTrack: Track? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let pl = UserPlaylist(name: trimmed, tracks: initialTrack.map { [$0] } ?? [])
        playlists.insert(pl, at: 0)
        save(playlists, to: playlistsURL)
    }

    func deletePlaylist(id: UUID) {
        playlists.removeAll { $0.id == id }
        save(playlists, to: playlistsURL)
    }

    func addTrack(_ track: Track, toPlaylist playlistId: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        if !playlists[idx].tracks.contains(where: { $0.videoId == track.videoId }) {
            playlists[idx].tracks.append(track)
            save(playlists, to: playlistsURL)
        }
    }

    func removeTrack(videoId: String, fromPlaylist playlistId: UUID) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[idx].tracks.removeAll { $0.videoId == videoId }
        save(playlists, to: playlistsURL)
    }

    private func loadAll() {
        likedTracks = load([Track].self, from: likedURL) ?? []
        recentTracks = load([Track].self, from: recentURL) ?? []
        playlists = load([UserPlaylist].self, from: playlistsURL) ?? []
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
