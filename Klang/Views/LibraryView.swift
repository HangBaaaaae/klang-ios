import SwiftUI

struct LibraryView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @ObservedObject private var auth = KeychainAuthStore.shared
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var selectedSection: Int = 0 // 0: 좋아요, 1: 오프라인, 2: 플레이리스트, 3: 최근
    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""
    @State private var showLoginSheet: Bool = false
    @State private var showClearOfflineAlert: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                // Account Sync Status Card
                accountBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                Picker("보관함", selection: $selectedSection) {
                    Text("좋아요").tag(0)
                    Text("오프라인").tag(1)
                    Text("목록").tag(2)
                    Text("최근").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                ScrollView {
                    VStack(spacing: 4) {
                        if selectedSection == 0 {
                            trackListSection(
                                tracks: library.allLikedTracks,
                                emptyText: "좋아요를 누른 곡이나 YouTube Music 좋아요 곡이 여기에 모입니다."
                            )
                        } else if selectedSection == 1 {
                            offlineSection
                        } else if selectedSection == 2 {
                            playlistsSection
                        } else {
                            trackListSection(
                                tracks: library.recentTracks,
                                emptyText: "아직 감상한 곡이 없습니다."
                            )
                        }
                        Spacer(minLength: 96)
                    }
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("보관함")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
                    selectedSection = 2
                }
            }
            .alert("오프라인 저장 곡 전체 삭제", isPresented: $showClearOfflineAlert) {
                Button("취소", role: .cancel) {}
                Button("모두 삭제", role: .destructive) {
                    offline.clearAll()
                }
            } message: {
                Text("저장된 \(offline.downloadedTracks.count)곡(\(offline.formattedStorageSize))을 기기에서 삭제합니다.")
            }
            .sheet(isPresented: $showLoginSheet) {
                GoogleSignInSheet {
                    Task { await library.syncAccountLibrary() }
                }
            }
        }
    }

    private var accountBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: auth.isSignedIn ? "checkmark.seal.fill" : "person.crop.circle.badge.plus")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(auth.isSignedIn ? Color(red: 0.55, green: 0.90, blue: 0.66) : KlangTheme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(auth.isSignedIn ? "YouTube Music 연동됨" : "YouTube Music 계정 연동")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                Text(auth.isSignedIn
                     ? "좋아요 \(library.accountLikedTracks.count)곡 · 재생목록 \(library.accountPlaylists.count)개"
                     : "로그인하면 내 좋아요·재생목록·맞춤 추천이 동기화됩니다")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if auth.isSignedIn {
                Button {
                    Task { await library.syncAccountLibrary() }
                } label: {
                    if library.isSyncingAccount {
                        ProgressView().scaleEffect(0.75).tint(KlangTheme.accent)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Circle().fill(KlangTheme.surfaceLight))
                    }
                }
                .buttonStyle(.plain)

                Menu {
                    Button("다시 로그인") { showLoginSheet = true }
                    Button("로그아웃", role: .destructive) {
                        auth.signOut()
                        library.clearAccountCache()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .padding(7)
                }
            } else {
                Button {
                    showLoginSheet = true
                } label: {
                    Text("로그인")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(KlangTheme.accent))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(KlangTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(KlangTheme.hairline, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var offlineSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("저장된 곡 \(offline.downloadedTracks.count)곡")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Text("사용 용량: \(offline.formattedStorageSize) · 비행기 모드 재생 지원")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)
            }
            Spacer()
            if !offline.downloadedTracks.isEmpty {
                Button("전체 삭제") {
                    showClearOfflineAlert = true
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.54))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)

        trackListSection(
            tracks: offline.downloadedTracks,
            emptyText: "곡을 길게 누르거나 재생 화면에서 ↓ 버튼을 누르면 오프라인으로 저장됩니다."
        )
    }

    @ViewBuilder
    private func trackListSection(tracks: [Track], emptyText: String) -> some View {
        if tracks.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 34))
                    .foregroundStyle(KlangTheme.textMuted)
                Text(emptyText)
                    .font(.system(size: 14))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else {
            HStack {
                Button {
                    player.play(track: tracks[0], inList: tracks)
                } label: {
                    Label("모두 재생", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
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
        VStack(alignment: .leading, spacing: 14) {
            // Synced YouTube Music Playlists
            if !library.accountPlaylists.isEmpty {
                Text("YouTube Music 재생목록")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                LazyVStack(spacing: 8) {
                    ForEach(library.accountPlaylists) { rpl in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: rpl, player: player, library: library)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(url: rpl.artworkURL, size: 54, cornerRadius: 10)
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
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textMuted)
                            }
                            .padding(11)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(KlangTheme.surface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .stroke(KlangTheme.hairline, lineWidth: 1)
                                    )
                            )
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Local Custom Playlists
            if !library.playlists.isEmpty {
                Text("내 로컬 플레이리스트")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .padding(.horizontal, 16)

                LazyVStack(spacing: 8) {
                    ForEach(library.playlists) { pl in
                        HStack(spacing: 12) {
                            ArtworkImage(url: pl.tracks.first?.highResArtworkURL, size: 54, cornerRadius: 10)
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
                                        .font(.system(size: 28))
                                        .foregroundStyle(KlangTheme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(11)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(KlangTheme.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(KlangTheme.hairline, lineWidth: 1)
                                )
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
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 34))
                        .foregroundStyle(KlangTheme.textMuted)
                    Text("YouTube Music 계정을 연동하거나 우측 상단 + 버튼으로 플레이리스트를 만들어보세요.")
                        .font(.system(size: 14))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            }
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
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    ArtworkImage(url: playlist.artworkURL, size: 78, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(playlist.title)
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(tracks.isEmpty ? playlist.subtitle : "\(tracks.count)곡")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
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
                    ProgressView("트랙을 불러오는 중...")
                        .tint(KlangTheme.accent)
                        .foregroundStyle(KlangTheme.textSecondary)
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
