import SwiftUI

struct LibraryView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var selectedSection: Int = 0
    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistName: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("보관함", selection: $selectedSection) {
                    Text("좋아요 (\(library.likedTracks.count))").tag(0)
                    Text("최근 재생").tag(1)
                    Text("플레이리스트").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView {
                    VStack(spacing: 4) {
                        if selectedSection == 0 {
                            trackListSection(tracks: library.likedTracks, emptyText: "좋아요를 누른 곡이 여기에 모입니다.")
                        } else if selectedSection == 1 {
                            trackListSection(tracks: library.recentTracks, emptyText: "아직 감상한 곡이 없습니다.")
                        } else {
                            playlistsSection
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
        }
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
        if library.playlists.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 34))
                    .foregroundStyle(KlangTheme.textMuted)
                Text("우측 상단 + 버튼으로 나만의 플레이리스트를 만들어보세요.")
                    .font(.system(size: 14))
                    .foregroundStyle(KlangTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 70)
        } else {
            LazyVStack(spacing: 10) {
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
                    .padding(12)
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
            .padding(.top, 6)
        }
    }
}
