import SwiftUI

/// Korean-music-app style spacious bottom sheet for track `⋯` actions.
/// Includes crisp Toast feedback, inline playlist picker, and optional remove-from-playlist action.
struct TrackActionSheet: View {
    let track: Track
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    var onRemoveFromPlaylist: (() -> Void)? = nil

    @ObservedObject private var offline = OfflineDownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showingPlaylists: Bool = false
    @State private var showNewPlaylistAlert: Bool = false
    @State private var showArtistSheet: Bool = false
    @State private var newPlaylistName: String = ""

    private var isLiked: Bool { library.isLiked(track) }
    private var isDownloaded: Bool { offline.isDownloaded(track.videoId) }
    private var isDownloading: Bool { offline.isDownloading(track.videoId) }

    var body: some View {
        VStack(spacing: 0) {
            // Track Preview Header
            HStack(spacing: 13) {
                ArtworkImage(url: track.highResArtworkURL, size: 52, cornerRadius: 11)

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(track.artist)
                            .lineLimit(1)
                        if !track.durationText.isEmpty {
                            Text("·")
                            Text(track.durationText)
                                .monospacedDigit()
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)
                }

                Spacer(minLength: 8)

                Button {
                    KlangHaptics.medium()
                    let willLike = !isLiked
                    library.toggleLike(track)
                    ToastManager.shared.show(
                        willLike ? "좋아요한 곡에 추가했습니다" : "좋아요를 취소했습니다",
                        icon: willLike ? "heart.fill" : "heart.slash"
                    )
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isLiked ? KlangTheme.accent : KlangTheme.textSecondary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.6)
                .padding(.horizontal, 20)

            if showingPlaylists {
                playlistPickerBody
            } else {
                mainActionsBody
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KlangTheme.canvas.ignoresSafeArea())
        .sheet(isPresented: $showArtistSheet) {
            NavigationStack {
                ArtistDetailView(artistName: track.artist, player: player, library: library, showsCloseButton: true)
            }
        }
        .alert("새 플레이리스트", isPresented: $showNewPlaylistAlert) {
            TextField("플레이리스트 이름", text: $newPlaylistName)
            Button("취소", role: .cancel) {}
            Button("만들고 담기") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                library.createPlaylist(name: name, initialTrack: track)
                KlangHaptics.medium()
                ToastManager.shared.show("'\(name)'에 곡을 담았습니다", icon: "plus.rectangle.on.folder")
                dismiss()
            }
        }
    }

    private var mainActionsBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 2) {
                actionRow(
                    icon: "text.insert",
                    title: "바로 다음에 재생",
                    subtitle: "현재 곡이 끝나면 바로 이어서 재생"
                ) {
                    KlangHaptics.light()
                    player.playNext(track)
                    ToastManager.shared.show("바로 다음에 재생됩니다", icon: "text.insert")
                    dismiss()
                }

                actionRow(
                    icon: "text.append",
                    title: "재생 목록 끝에 추가",
                    subtitle: "대기열 맨 뒤에 곡을 추가"
                ) {
                    KlangHaptics.light()
                    player.appendToQueue(track)
                    ToastManager.shared.show("재생 목록 끝에 추가했습니다", icon: "text.append")
                    dismiss()
                }

                actionRow(
                    icon: "dot.radiowaves.left.and.right",
                    title: "비슷한 곡 라디오 시작",
                    subtitle: "이 곡과 어울리는 노래를 계속 이어서 재생"
                ) {
                    KlangHaptics.medium()
                    player.startRadio(from: track)
                    ToastManager.shared.show("비슷한 곡 라디오를 시작합니다", icon: "dot.radiowaves.left.and.right")
                    dismiss()
                }

                actionRow(
                    icon: "person.wave.2",
                    title: "아티스트 보기",
                    subtitle: "\(track.artist)의 인기곡 및 앨범 보기",
                    trailingChevron: true
                ) {
                    KlangHaptics.light()
                    showArtistSheet = true
                }

                actionRow(
                    icon: "plus.rectangle.on.folder",
                    title: "플레이리스트에 담기",
                    subtitle: library.playlists.isEmpty ? "새 플레이리스트 만들어 담기" : "\(library.playlists.count)개의 내 플레이리스트",
                    trailingChevron: true
                ) {
                    KlangHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showingPlaylists = true
                    }
                }

                actionRow(
                    icon: isDownloaded ? "trash" : (isDownloading ? "arrow.down.circle.dotted" : "arrow.down.circle"),
                    title: isDownloaded ? "오프라인 저장 삭제" : (isDownloading ? "오프라인 저장 대기 중..." : "오프라인 저장"),
                    subtitle: isDownloaded ? "기기에 저장된 음원 파일 삭제" : "데이터 없이 비행기 모드에서도 재생",
                    accentTint: isDownloaded ? Color(red: 1.0, green: 0.45, blue: 0.48) : (isDownloading ? KlangTheme.accent : nil)
                ) {
                    KlangHaptics.light()
                    if isDownloaded {
                        offline.delete(videoId: track.videoId)
                        ToastManager.shared.show("오프라인 저장 파일을 삭제했습니다", icon: "trash")
                    } else if !isDownloading {
                        offline.download(track)
                        ToastManager.shared.show("오프라인 저장을 시작합니다", icon: "arrow.down.circle.fill")
                    }
                    dismiss()
                }

                if let onRemoveFromPlaylist {
                    actionRow(
                        icon: "minus.circle",
                        title: "이 플레이리스트에서 제거",
                        subtitle: "현재 플레이리스트에서만 곡을 뺍니다",
                        accentTint: Color(red: 1.0, green: 0.45, blue: 0.48)
                    ) {
                        KlangHaptics.light()
                        onRemoveFromPlaylist()
                        ToastManager.shared.show("플레이리스트에서 제거했습니다", icon: "minus.circle")
                        dismiss()
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    private var playlistPickerBody: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    KlangHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showingPlaylists = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .bold))
                        Text("뒤로")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(KlangTheme.textSecondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("플레이리스트에 담기")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    newPlaylistName = ""
                    showNewPlaylistAlert = true
                } label: {
                    Label("새로 만들기", systemImage: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(KlangTheme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            if library.playlists.isEmpty {
                VStack(spacing: 12) {
                    Text("아직 만든 플레이리스트가 없습니다.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Text("+ 새 플레이리스트 만들기")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(KlangTheme.accent))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 28)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(library.playlists) { pl in
                            let alreadyIn = pl.tracks.contains { $0.videoId == track.videoId }
                            Button {
                                KlangHaptics.medium()
                                library.addTrack(track, toPlaylist: pl.id)
                                ToastManager.shared.show("'\(pl.name)'에 추가했습니다", icon: "checkmark.circle.fill")
                                dismiss()
                            } label: {
                                HStack(spacing: 13) {
                                    ArtworkImage(url: pl.tracks.first?.highResArtworkURL, size: 42, cornerRadius: 9)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pl.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text("\(pl.tracks.count)곡")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(KlangTheme.textSecondary)
                                    }
                                    Spacer()
                                    if alreadyIn {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(KlangTheme.accent)
                                    } else {
                                        Image(systemName: "plus.circle")
                                            .font(.system(size: 18))
                                            .foregroundStyle(KlangTheme.textMuted)
                                    }
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func actionRow(
        icon: String,
        title: String,
        subtitle: String,
        accentTint: Color? = nil,
        trailingChevron: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accentTint ?? .white.opacity(0.88))
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accentTint ?? .white)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer()

                if trailingChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(KlangTheme.textMuted)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
