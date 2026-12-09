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
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(KlangTheme.textMuted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(KlangTheme.hairline, lineWidth: 0.5)
        )
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    let onTap: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void
    let onToggleLike: () -> Void

    @ObservedObject private var offline = OfflineDownloadManager.shared

    var body: some View {
        let downloaded = offline.isDownloaded(track.videoId)
        let downloading = offline.isDownloading(track.videoId)

        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    ArtworkImage(url: track.highResArtworkURL, size: 50, cornerRadius: 9)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 50, height: 50)
                        Image(systemName: isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 16, weight: .bold))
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
                                .font(.system(size: 11))
                                .foregroundStyle(Color(red: 0.55, green: 0.90, blue: 0.66))
                        } else if downloading {
                            ProgressView()
                                .scaleEffect(0.6)
                                .tint(KlangTheme.accent)
                        }
                        Text(track.artist)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                        if !track.durationText.isEmpty {
                            Text("· \(track.durationText)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(KlangTheme.textMuted)
                                .monospacedDigit()
                        }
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
            .padding(.vertical, 6)
            .padding(.horizontal, 14)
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
                    Label("오프라인 저장 (데이터 절약)", systemImage: "arrow.down.circle")
                }
            }
            Button(action: onToggleLike) {
                Label(isLiked ? "좋아요 취소" : "좋아요", systemImage: isLiked ? "heart.slash" : "heart")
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
                // Ultra-thin top progress hairline
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.08))
                        Rectangle()
                            .fill(KlangTheme.accent)
                            .frame(width: geo.size.width * progress)
                    }
                }
                .frame(height: 2)

                HStack(spacing: 11) {
                    ArtworkImage(url: track.highResArtworkURL, size: 42, cornerRadius: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(KlangTheme.textPrimary)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if player.isLoading {
                        ProgressView()
                            .tint(KlangTheme.accent)
                            .frame(width: 34, height: 34)
                    } else {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        player.nextTrack(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(KlangTheme.textPrimary.opacity(0.85))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(KlangTheme.surface.opacity(0.84))
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: onExpand)
        }
    }
}
