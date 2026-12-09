import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published var likedTracks: [Track] = []
    @Published var recentTracks: [Track] = []
    @Published var playlists: [UserPlaylist] = []

    // Synced from authenticated YouTube Music account
    @Published var accountLikedTracks: [Track] = []
    @Published var accountPlaylists: [RemotePlaylist] = []
    @Published var isSyncingAccount: Bool = false

    private let likedURL: URL
    private let recentURL: URL
    private let playlistsURL: URL
    private let accountLikedURL: URL
    private let accountPlaylistsURL: URL

    var allLikedTracks: [Track] {
        var seen = Set<String>()
        var merged: [Track] = []
        for t in likedTracks + accountLikedTracks where !seen.contains(t.videoId) {
            seen.insert(t.videoId)
            merged.append(t)
        }
        return merged
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.likedURL = docs.appendingPathComponent("klang_liked.json")
        self.recentURL = docs.appendingPathComponent("klang_recent.json")
        self.playlistsURL = docs.appendingPathComponent("klang_playlists.json")
        self.accountLikedURL = docs.appendingPathComponent("klang_account_liked.json")
        self.accountPlaylistsURL = docs.appendingPathComponent("klang_account_playlists.json")
        loadAll()
    }

    func syncAccountLibrary() async {
        guard KeychainAuthStore.shared.isSignedIn else { return }
        isSyncingAccount = true
        defer { isSyncingAccount = false }

        async let likedTask = try? InnertubeService.shared.fetchAccountLikedSongs()
        async let playlistsTask = try? InnertubeService.shared.fetchAccountPlaylists()

        if let liked = await likedTask, !liked.isEmpty {
            accountLikedTracks = liked
            save(liked, to: accountLikedURL)
        }
        if let pls = await playlistsTask {
            accountPlaylists = pls
            save(pls, to: accountPlaylistsURL)
        }
    }

    func clearAccountCache() {
        accountLikedTracks = []
        accountPlaylists = []
        try? FileManager.default.removeItem(at: accountLikedURL)
        try? FileManager.default.removeItem(at: accountPlaylistsURL)
    }

    func isLiked(_ track: Track) -> Bool {
        likedTracks.contains { $0.videoId == track.videoId }
            || accountLikedTracks.contains { $0.videoId == track.videoId }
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

    func renamePlaylist(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].name = trimmed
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
        accountLikedTracks = load([Track].self, from: accountLikedURL) ?? []
        accountPlaylists = load([RemotePlaylist].self, from: accountPlaylistsURL) ?? []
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
