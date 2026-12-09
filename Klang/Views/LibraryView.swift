import SwiftUI

struct LibraryView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @ObservedObject private var auth = KeychainAuthStore.shared
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var selectedSection: Int = 0 // 0: 좋아요, 1: 플레이리스트, 2: 오프라인
    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""
    @State private var showLoginSheet: Bool = false
    @State private var showClearOfflineAlert: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("보관함", selection: $selectedSection) {
                    Text("좋아요").tag(0)
                    Text("플레이리스트").tag(1)
                    Text("오프라인").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView {
                    VStack(spacing: 4) {
                        if selectedSection == 0 {
                            trackListSection(
                                tracks: library.allLikedTracks,
                                emptyText: "좋아요를 누른 곡이 여기에 모입니다."
                            )
                        } else if selectedSection == 1 {
                            playlistsSection
                        } else {
                            offlineSection
                        }
                        Spacer(minLength: 96)
                    }
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("보관함")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        if auth.isSignedIn {
                            Button {
                                Task { await library.syncAccountLibrary() }
                            } label: {
                                Label("YouTube Music 동기화", systemImage: "arrow.clockwise")
                            }
                            Button("다시 로그인") { showLoginSheet = true }
                            Divider()
                            Button("로그아웃", role: .destructive) {
                                auth.signOut()
                                library.clearAccountCache()
                            }
                        } else {
                            Button {
                                showLoginSheet = true
                            } label: {
                                Label("YouTube Music 로그인", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: auth.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(auth.isSignedIn ? Color(red: 0.55, green: 0.90, blue: 0.66) : KlangTheme.textSecondary)
                            if library.isSyncingAccount {
                                ProgressView().scaleEffect(0.65).tint(KlangTheme.accent)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .alert("새 플레이리스트", isPresented: $showNewPlaylistAlert) {
                TextField("플레이리스트 이름", text: $newPlaylistName)
                Button("취소", role: .cancel) {}
                Button("만들기") {
                    library.createPlaylist(name: newPlaylistName)
                    selectedSection = 1
                }
            }
            .alert("오프라인 저장 곡 전체 삭제", isPresented: $showClearOfflineAlert) {
                Button("취소", role: .cancel) {}
                Button("모두 삭제", role: .destructive) {
                    offline.clearAll()
                }
            } message: {
                Text("저장된 \(offline.downloadedTracks.count)곡(\(offline.formattedStorageSize))을 삭제합니다.")
            }
            .sheet(isPresented: $showLoginSheet) {
                GoogleSignInSheet {
                    Task { await library.syncAccountLibrary() }
                }
            }
        }
    }

    @ViewBuilder
    private var offlineSection: some View {
        if !offline.downloadedTracks.isEmpty {
            HStack {
                Text("\(offline.downloadedTracks.count)곡 · \(offline.formattedStorageSize)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KlangTheme.textSecondary)
                Spacer()
                Button("전체 삭제") {
                    showClearOfflineAlert = true
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(KlangTheme.textMuted)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }

        trackListSection(
            tracks: offline.downloadedTracks,
            emptyText: "곡을 길게 눌러 오프라인으로 저장할 수 있습니다."
        )
    }

    @ViewBuilder
    private func trackListSection(tracks: [Track], emptyText: String) -> some View {
        if tracks.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 32))
                    .foregroundStyle(KlangTheme.textMuted)
                Text(emptyText)
                    .font(.system(size: 14))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 70)
        } else {
            HStack {
                Button {
                    player.play(track: tracks[0], inList: tracks)
                } label: {
                    Label("모두 재생", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(KlangTheme.accent))
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            LazyVStack(spacing: 2) {
                ForEach(tracks) { track in
                    TrackRow(
                        track: track,
                        isCurrent: player.currentTrack?.videoId == track.videoId,
                        isPlaying: player.isPlaying,
                        isLiked: library.isLiked(track),
                        onTap: { player.play(track: track, inList: tracks) },
                        onPlayNext: { player.playNext(track) },
                        onAddToQueue: { player.appendToQueue(track) },
                        onToggleLike: { library.toggleLike(track) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !library.accountPlaylists.isEmpty {
                LazyVStack(spacing: 8) {
                    ForEach(library.accountPlaylists) { rpl in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: rpl, player: player, library: library)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(url: rpl.artworkURL, size: 52, cornerRadius: 10)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rpl.title)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(KlangTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(rpl.subtitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textMuted)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KlangTheme.surface)
                            )
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !library.playlists.isEmpty {
                LazyVStack(spacing: 8) {
                    ForEach(library.playlists) { pl in
                        HStack(spacing: 12) {
                            ArtworkImage(url: pl.tracks.first?.highResArtworkURL, size: 52, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pl.name)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(KlangTheme.textPrimary)
                                Text("\(pl.tracks.count)곡")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                            }
                            Spacer()
                            if let first = pl.tracks.first {
                                Button {
                                    player.play(track: first, inList: pl.tracks)
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(KlangTheme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(KlangTheme.surface)
                        )
                        .padding(.horizontal, 16)
                        .contextMenu {
                            Button(role: .destructive) {
                                library.deletePlaylist(id: pl.id)
                            } label: {
                                Label("플레이리스트 삭제", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            if library.accountPlaylists.isEmpty && library.playlists.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 32))
                        .foregroundStyle(KlangTheme.textMuted)
                    Text("좌측 상단 계정 연동 또는 + 버튼으로 추가하세요.")
                        .font(.system(size: 14))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 70)
            }
        }
        .padding(.top, 4)
    }
}

private struct RemotePlaylistDetailView: View {
    let playlist: RemotePlaylist
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var tracks: [Track] = []
    @State private var isLoading: Bool = true

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    ArtworkImage(url: playlist.artworkURL, size: 74, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(playlist.title)
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let first = tracks.first {
                            Button {
                                player.play(track: first, inList: tracks)
                            } label: {
                                Label("모두 재생", systemImage: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(KlangTheme.accent))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if isLoading {
                    ProgressView()
                        .tint(KlangTheme.accent)
                        .padding(.top, 44)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(tracks) { track in
                            TrackRow(
                                track: track,
                                isCurrent: player.currentTrack?.videoId == track.videoId,
                                isPlaying: player.isPlaying,
                                isLiked: library.isLiked(track),
                                onTap: { player.play(track: track, inList: tracks) },
                                onPlayNext: { player.playNext(track) },
                                onAddToQueue: { player.appendToQueue(track) },
                                onToggleLike: { library.toggleLike(track) }
                            )
                        }
                    }
                }

                Spacer(minLength: 96)
            }
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            tracks = (try? await InnertubeService.shared.fetchPlaylistTracks(browseId: playlist.browseId)) ?? []
            isLoading = false
        }
    }
}
