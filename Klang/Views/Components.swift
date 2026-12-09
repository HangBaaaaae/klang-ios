import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let img):
                img
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    KlangTheme.surfaceLight
                    Image(systemName: "waveform")
                        .font(.system(size: size * 0.32, weight: .semibold))
                        .foregroundStyle(KlangTheme.textMuted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
        )
    }
}

struct AccountAvatarButton: View {
    let isSignedIn: Bool
    let isSyncing: Bool
    let onSignIn: () -> Void
    let onSync: () -> Void
    let onSignOut: () -> Void

    var body: some View {
        Menu {
            if isSignedIn {
                Button(action: onSync) {
                    Label("YouTube Music 동기화", systemImage: "arrow.clockwise")
                }
                Button("계정 다시 로그인", action: onSignIn)
                Divider()
                Button("로그아웃", role: .destructive, action: onSignOut)
            } else {
                Button(action: onSignIn) {
                    Label("YouTube Music 로그인", systemImage: "person.crop.circle.badge.plus")
                }
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(KlangTheme.surfaceLight)
                    .frame(width: 32, height: 32)
                    .overlay(
                        Group {
                            if isSyncing {
                                ProgressView().scaleEffect(0.65).tint(KlangTheme.accent)
                            } else {
                                Image(systemName: "person.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isSignedIn ? .white : KlangTheme.textSecondary)
                            }
                        }
                    )
                    .overlay(Circle().stroke(KlangTheme.hairline, lineWidth: 0.8))

                if isSignedIn {
                    Circle()
                        .fill(Color(red: 0.32, green: 0.86, blue: 0.54))
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(KlangTheme.canvas, lineWidth: 1.5))
                }
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    var showDivider: Bool = true
    let onTap: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void
    let onToggleLike: () -> Void

    @ObservedObject private var offline = OfflineDownloadManager.shared

    var body: some View {
        let downloaded = offline.isDownloaded(track.videoId)
        let downloading = offline.isDownloading(track.videoId)

        VStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 13) {
                    ZStack {
                        ArtworkImage(url: track.highResArtworkURL, size: 48, cornerRadius: 9)
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.48))
                                .frame(width: 48, height: 48)
                            Image(systemName: isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(KlangTheme.accent)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.system(size: 15, weight: isCurrent ? .bold : .semibold))
                            .foregroundStyle(isCurrent ? KlangTheme.accent : KlangTheme.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            if downloaded {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color(red: 0.36, green: 0.86, blue: 0.58))
                            } else if downloading {
                                ProgressView()
                                    .scaleEffect(0.55)
                                    .tint(KlangTheme.accent)
                            }
                            Text(track.artist)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    Button(action: onToggleLike) {
                        Image(systemName: isLiked ? "heart.fill" : "heart")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isLiked ? KlangTheme.accent : KlangTheme.textMuted)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(action: onPlayNext) {
                    Label("바로 다음에 재생", systemImage: "text.insert")
                }
                Button(action: onAddToQueue) {
                    Label("재생 목록에 추가", systemImage: "text.append")
                }
                if downloaded {
                    Button(role: .destructive) {
                        offline.delete(videoId: track.videoId)
                    } label: {
                        Label("오프라인 저장 삭제", systemImage: "trash")
                    }
                } else {
                    Button {
                        offline.download(track)
                    } label: {
                        Label("오프라인 저장", systemImage: "arrow.down.circle")
                    }
                }
                Button(action: onToggleLike) {
                    Label(isLiked ? "좋아요 취소" : "좋아요", systemImage: isLiked ? "heart.slash" : "heart")
                }
            }

            if showDivider {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.leading, 77)
                    .padding(.trailing, 16)
            }
        }
    }
}

struct MiniPlayerBar: View {
    @ObservedObject var player: AudioPlayerManager
    let onExpand: () -> Void

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, player.currentTime / player.duration))
    }

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    ArtworkImage(url: track.highResArtworkURL, size: 40, cornerRadius: 8)

                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("·")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textMuted)
                        Text(track.artist)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if player.isLoading {
                        ProgressView()
                            .tint(KlangTheme.accent)
                            .frame(width: 32, height: 32)
                    } else {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        player.nextTrack(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 30, height: 34)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Sleek 2px bottom coral progress hairline (matching Calm Obsidian mockup)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.08))
                        Rectangle()
                            .fill(KlangTheme.accent)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 2)
            }
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(KlangTheme.surface.opacity(0.82))
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: onExpand)
        }
    }
}
