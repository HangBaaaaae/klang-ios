import SwiftUI

private enum LibraryRoute: Hashable {
    case liked
    case offline
    case localPlaylist(UUID)
    case remotePlaylist(RemotePlaylist)
}

struct LibraryView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let reselectTrigger: Int
    let onOpenSettings: () -> Void

    @ObservedObject private var auth = KeychainAuthStore.shared
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var navPath = NavigationPath()
    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Top Hero 2-Column Glass Cards (Liked Songs & Offline Downloads)
                    HStack(spacing: 12) {
                        NavigationLink(value: LibraryRoute.liked) {
                            heroCard(
                                icon: "heart.fill",
                                iconColors: [Color(red: 1.0, green: 0.36, blue: 0.48), Color(red: 0.90, green: 0.22, blue: 0.38)],
                                title: "좋아요한 곡",
                                subtitle: "\(library.allLikedTracks.count)곡"
                            )
                        }
                        .buttonStyle(.plain)

                        NavigationLink(value: LibraryRoute.offline) {
                            heroCard(
                                icon: "arrow.down.to.line.compact",
                                iconColors: [Color(red: 0.30, green: 0.86, blue: 0.62), Color(red: 0.18, green: 0.72, blue: 0.50)],
                                title: "오프라인 저장",
                                subtitle: offlineSubtitle
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    // Playlists Section (Unified YouTube Music + Local)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("플레이리스트")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)

                        if library.accountPlaylists.isEmpty && library.playlists.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 30))
                                    .foregroundStyle(KlangTheme.textMuted)
                                Text("우측 상단 + 버튼으로 만들거나\n프로필에서 YouTube Music을 연동하세요")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 52)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(library.accountPlaylists) { rpl in
                                    NavigationLink(value: LibraryRoute.remotePlaylist(rpl)) {
                                        playlistRow(
                                            artworkURL: rpl.artworkURL,
                                            title: rpl.title,
                                            subtitle: rpl.subtitle
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }

                                ForEach(library.playlists) { pl in
                                    NavigationLink(value: LibraryRoute.localPlaylist(pl.id)) {
                                        playlistRow(
                                            artworkURL: pl.tracks.first?.highResArtworkURL,
                                            title: pl.name,
                                            subtitle: "\(pl.tracks.count)곡"
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            library.deletePlaylist(id: pl.id)
                                            ToastManager.shared.show("'\(pl.name)'을(를) 삭제했습니다", icon: "trash")
                                        } label: {
                                            Label("플레이리스트 삭제", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Spacer(minLength: 16)
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .liked:
                    SimpleTrackCollectionView(
                        title: "좋아요한 곡",
                        tracks: library.allLikedTracks,
                        emptyMessage: "좋아요를 누른 곡이 여기에 모입니다.",
                        heroIcon: "heart.fill",
                        heroColors: [Color(red: 1.0, green: 0.36, blue: 0.48), Color(red: 0.90, green: 0.22, blue: 0.38)],
                        player: player,
                        library: library
                    )
                case .offline:
                    OfflineCollectionView(player: player, library: library)
                case .localPlaylist(let pid):
                    LocalPlaylistDetailView(playlistId: pid, player: player, library: library)
                case .remotePlaylist(let rpl):
                    RemotePlaylistDetailView(playlist: rpl, player: player, library: library)
                }
            }
            .onChange(of: reselectTrigger) { _ in
                if !navPath.isEmpty {
                    navPath = NavigationPath()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("보관함")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            newPlaylistName = ""
                            showNewPlaylistAlert = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(KlangTheme.surfaceLight))
                        }
                        .buttonStyle(.plain)

                        SettingsAvatarButton(
                            isSignedIn: auth.isSignedIn,
                            isSyncing: library.isSyncingAccount,
                            action: onOpenSettings
                        )
                    }
                }
            }
            .alert("새 플레이리스트", isPresented: $showNewPlaylistAlert) {
                TextField("플레이리스트 이름", text: $newPlaylistName)
                Button("취소", role: .cancel) {}
                Button("만들기") {
                    let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    library.createPlaylist(name: name)
                    ToastManager.shared.show("'\(name)' 플레이리스트를 만들었습니다", icon: "music.note.list")
                }
            }
        }
    }

    private var offlineSubtitle: String {
        if offline.totalInProgressCount > 0 {
            return "\(offline.downloadedTracks.count)곡 · \(offline.totalInProgressCount)곡 저장 중"
        }
        return offline.downloadedTracks.isEmpty
            ? "0곡"
            : "\(offline.downloadedTracks.count)곡 · \(offline.formattedStorageSize)"
    }

    private func heroCard(icon: String, iconColors: [Color], title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(
                    LinearGradient(colors: iconColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .lineLimit(1)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(KlangTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(KlangTheme.hairline, lineWidth: 0.8)
                )
        )
    }

    private func playlistRow(artworkURL: URL?, title: String, subtitle: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                ArtworkImage(url: artworkURL, size: 54, cornerRadius: 11)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KlangTheme.textMuted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 0.5)
                .padding(.leading, 87)
                .padding(.trailing, 20)
        }
    }
}

private struct LocalPlaylistDetailView: View {
    let playlistId: UUID
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var showRenameAlert: Bool = false
    @State private var renameText: String = ""

    private var playlist: UserPlaylist? {
        library.playlists.first { $0.id == playlistId }
    }

    var body: some View {
        SimpleTrackCollectionView(
            title: playlist?.name ?? "플레이리스트",
            tracks: playlist?.tracks ?? [],
            emptyMessage: "곡 우측 ⋯ 메뉴에서 이 플레이리스트에 곡을 담아보세요.",
            coverURL: playlist?.tracks.first?.highResArtworkURL,
            onRemoveTrack: { track in
                library.removeTrack(videoId: track.videoId, fromPlaylist: playlistId)
            },
            player: player,
            library: library
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    renameText = playlist?.name ?? ""
                    showRenameAlert = true
                } label: {
                    Text("이름 변경")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
        }
        .alert("플레이리스트 이름 변경", isPresented: $showRenameAlert) {
            TextField("새 이름", text: $renameText)
            Button("취소", role: .cancel) {}
            Button("저장") {
                library.renamePlaylist(id: playlistId, newName: renameText)
                ToastManager.shared.show("플레이리스트 이름을 변경했습니다", icon: "pencil")
            }
        }
    }
}

private struct SimpleTrackCollectionView: View {
    let title: String
    let tracks: [Track]
    let emptyMessage: String
    var coverURL: URL? = nil
    var heroIcon: String? = nil
    var heroColors: [Color] = [KlangTheme.accent, KlangTheme.accent.opacity(0.6)]
    var showBatchDownload: Bool = true
    var onRemoveTrack: ((Track) -> Void)? = nil
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var actionTrack: Track?

    private var effectiveCoverURL: URL? {
        coverURL ?? tracks.first?.highResArtworkURL
    }

    private var totalDurationText: String {
        let totalSeconds = tracks.reduce(0) { $0 + max(0, $1.durationSeconds) }
        guard totalSeconds > 0 else { return "" }
        let hours = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        if hours > 0 {
            return "\(hours)시간 \(mins)분"
        }
        return "\(max(1, mins))분"
    }

    private var allDownloaded: Bool {
        !tracks.isEmpty && tracks.allSatisfy { offline.isDownloaded($0.videoId) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if tracks.isEmpty {
                    VStack(spacing: 14) {
                        if let heroIcon {
                            Image(systemName: heroIcon)
                                .font(.system(size: 40, weight: .bold))
                                .foregroundStyle(
                                    LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                )
                        }
                        Text(emptyMessage)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 100)
                } else {
                    // Rich Playlist Detail Hero Header
                    VStack(spacing: 14) {
                        if let artURL = effectiveCoverURL, heroIcon == nil {
                            ArtworkImage(url: artURL, size: 176, cornerRadius: 18)
                                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
                        } else if let heroIcon {
                            ZStack {
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(
                                        LinearGradient(colors: heroColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                    )
                                    .frame(width: 156, height: 156)
                                    .shadow(color: heroColors[0].opacity(0.35), radius: 20, y: 10)
                                Image(systemName: heroIcon)
                                    .font(.system(size: 56, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        } else {
                            ArtworkImage(url: nil, size: 176, cornerRadius: 18)
                        }

                        VStack(spacing: 4) {
                            Text(title)
                                .font(.system(size: 22, weight: .heavy))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)

                            Text(totalDurationText.isEmpty ? "\(tracks.count)곡" : "\(tracks.count)곡 · 총 \(totalDurationText)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 24)

                        // Action Bar: Play All (Coral) + Shuffle (Glass) + Safe Batch Download
                        HStack(spacing: 10) {
                            Button {
                                KlangHaptics.medium()
                                player.isShuffled = false
                                player.play(track: tracks[0], inList: tracks)
                            } label: {
                                Label("전체 재생", systemImage: "play.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(Capsule().fill(KlangTheme.accent))
                            }
                            .buttonStyle(.plain)

                            Button {
                                KlangHaptics.light()
                                player.playShuffled(tracks)
                            } label: {
                                Label("셔플", systemImage: "shuffle")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(
                                        Capsule()
                                            .fill(KlangTheme.surfaceLight)
                                            .overlay(Capsule().stroke(KlangTheme.hairline, lineWidth: 0.8))
                                    )
                            }
                            .buttonStyle(.plain)

                            if showBatchDownload {
                                Button {
                                    KlangHaptics.light()
                                    let added = offline.downloadAll(tracks)
                                    if added > 0 {
                                        ToastManager.shared.show("\(added)곡 순차 오프라인 저장을 시작합니다", icon: "arrow.down.circle.fill")
                                    } else {
                                        ToastManager.shared.show("이미 모든 곡이 저장되어 있습니다", icon: "checkmark.circle.fill")
                                    }
                                } label: {
                                    Image(systemName: allDownloaded ? "checkmark.circle.fill" : "arrow.down.to.line")
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundStyle(allDownloaded ? Color(red: 0.36, green: 0.86, blue: 0.58) : .white)
                                        .frame(width: 46, height: 46)
                                        .background(
                                            Circle()
                                                .fill(KlangTheme.surfaceLight)
                                                .overlay(Circle().stroke(KlangTheme.hairline, lineWidth: 0.8))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 4)
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity)
                    .background {
                        GeometryReader { geo in
                            ZStack {
                                if let artURL = effectiveCoverURL {
                                    ArtworkImage(url: artURL, size: max(geo.size.width, geo.size.height), cornerRadius: 0)
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .blur(radius: 56)
                                        .opacity(0.32)
                                        .clipped()
                                }
                                LinearGradient(
                                    colors: [
                                        KlangTheme.canvas.opacity(0.15),
                                        KlangTheme.canvas.opacity(0.85),
                                        KlangTheme.canvas,
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        }
                    }

                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.videoId) { idx, track in
                            TrackRow(
                                track: track,
                                isCurrent: player.currentTrack?.videoId == track.videoId,
                                isPlaying: player.isPlaying,
                                isLiked: library.isLiked(track),
                                playlists: library.playlists,
                                showDivider: idx < tracks.count - 1,
                                onTap: { player.play(track: track, inList: tracks) },
                                onPlayNext: { player.playNext(track) },
                                onAddToQueue: { player.appendToQueue(track) },
                                onToggleLike: { library.toggleLike(track) },
                                onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                                onMore: { actionTrack = track }
                            )
                        }
                    }
                }
                Spacer(minLength: 16)
            }
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Prefetch top 3 tracks in opened playlist for instant start!
            let topIds = Array(tracks.prefix(3).map(\.videoId))
            if !topIds.isEmpty {
                Task.detached(priority: .utility) {
                    await StreamResolver.shared.prefetch(videoIds: topIds, limit: 3)
                }
            }
        }
        .sheet(item: $actionTrack) { track in
            TrackActionSheet(
                track: track,
                player: player,
                library: library,
                onRemoveFromPlaylist: onRemoveTrack.map { fn in { fn(track) } }
            )
            .presentationDetents([.fraction(onRemoveTrack != nil ? 0.64 : 0.56), .medium])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct OfflineCollectionView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var showClearAlert: Bool = false

    var body: some View {
        SimpleTrackCollectionView(
            title: "오프라인 저장",
            tracks: offline.downloadedTracks,
            emptyMessage: "곡 우측 ⋯ 메뉴에서 오프라인으로 저장하면 데이터 없이 재생됩니다.",
            heroIcon: "arrow.down.to.line.compact",
            heroColors: [Color(red: 0.30, green: 0.86, blue: 0.62), Color(red: 0.18, green: 0.72, blue: 0.50)],
            showBatchDownload: false,
            player: player,
            library: library
        )
        .toolbar {
            if !offline.downloadedTracks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("비우기") { showClearAlert = true }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
        }
        .alert("오프라인 저장 비우기", isPresented: $showClearAlert) {
            Button("취소", role: .cancel) {}
            Button("모두 삭제", role: .destructive) {
                offline.clearAll()
                ToastManager.shared.show("오프라인 저장 음원을 모두 삭제했습니다", icon: "trash")
            }
        } message: {
            Text("\(offline.downloadedTracks.count)곡(\(offline.formattedStorageSize))을 기기에서 삭제합니다.")
        }
    }
}

private struct RemotePlaylistDetailView: View {
    let playlist: RemotePlaylist
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var tracks: [Track] = []
    @State private var isLoading: Bool = true

    var body: some View {
        Group {
            if isLoading {
                ZStack {
                    KlangTheme.canvas.ignoresSafeArea()
                    ProgressView().tint(KlangTheme.accent)
                }
            } else {
                SimpleTrackCollectionView(
                    title: playlist.title,
                    tracks: tracks,
                    emptyMessage: "트랙을 불러오지 못했습니다.",
                    coverURL: playlist.artworkURL,
                    player: player,
                    library: library
                )
            }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            tracks = (try? await InnertubeService.shared.fetchPlaylistTracks(browseId: playlist.browseId)) ?? []
            isLoading = false
        }
    }
}
