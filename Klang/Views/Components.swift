import AVKit
import SwiftUI
import UIKit

/// Fast in-memory image cache backed by URLCache for instant 120Hz ProMotion scrolling.
final class ArtworkMemoryCache {
    static let shared = ArtworkMemoryCache()
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 220
        return c
    }()

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func set(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

struct ArtworkImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 10

    @State private var loaded: UIImage?

    var body: some View {
        Group {
            if let img = loaded ?? url.flatMap({ ArtworkMemoryCache.shared.image(for: $0) }) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    KlangTheme.surfaceLight
                    Image(systemName: "waveform")
                        .font(.system(size: size * 0.30, weight: .semibold))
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
        .task(id: url) {
            guard let url else { loaded = nil; return }
            if let cached = ArtworkMemoryCache.shared.image(for: url) {
                loaded = cached
                return
            }
            var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let img = UIImage(data: data) {
                ArtworkMemoryCache.shared.set(img, for: url)
                loaded = img
            }
        }
    }
}

/// Sleek Apple Music-style slim interactive scrubber (no clunky system thumb circle).
struct KlangScrubber: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let onEditingChanged: (Bool) -> Void

    @State private var isDragging: Bool = false

    private var fraction: Double {
        let span = max(0.001, range.upperBound - range.lowerBound)
        return min(1.0, max(0.0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let barH: CGFloat = isDragging ? 8 : 4.5

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: barH)
                Capsule()
                    .fill(isDragging ? KlangTheme.accent : Color.white.opacity(0.92))
                    .frame(width: max(barH, w * fraction), height: barH)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.14), value: isDragging)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            KlangHaptics.selection()
                            onEditingChanged(true)
                        }
                        let pct = min(1.0, max(0.0, drag.location.x / w))
                        value = range.lowerBound + pct * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 28)
    }
}

/// Native iOS AirPlay / AirPods / Bluetooth output route button.
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(white: 0.92, alpha: 0.65)
        picker.activeTintColor = UIColor(red: 1.0, green: 0.302, blue: 0.427, alpha: 1.0)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct SettingsAvatarButton: View {
    let isSignedIn: Bool
    let isSyncing: Bool
    let action: () -> Void

    var body: some View {
        Button {
            KlangHaptics.light()
            action()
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
                                    .font(.system(size: 13, weight: .semibold))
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
        .buttonStyle(.plain)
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
                                    .font(.system(size: 13, weight: .semibold))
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
    var rank: Int? = nil
    var playlists: [UserPlaylist] = []
    var showDivider: Bool = true
    let onTap: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void
    let onToggleLike: () -> Void
    var onAddToPlaylist: ((UUID) -> Void)? = nil
    var onMore: (() -> Void)? = nil

    @ObservedObject private var offline = OfflineDownloadManager.shared

    var body: some View {
        let downloaded = offline.isDownloaded(track.videoId)
        let downloading = offline.isDownloading(track.videoId)

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    KlangHaptics.light()
                    onTap()
                } label: {
                    HStack(spacing: 12) {
                        if let rank {
                            Text("\(rank)")
                                .font(.system(size: rank <= 3 ? 17 : 15, weight: rank <= 3 ? .heavy : .bold))
                                .foregroundStyle(rank <= 3 ? KlangTheme.accent : Color.white.opacity(0.58))
                                .monospacedDigit()
                                .frame(width: 24, alignment: .center)
                        }

                        ZStack {
                            ArtworkImage(url: track.highResArtworkURL, size: 50, cornerRadius: 10)
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.black.opacity(0.48))
                                    .frame(width: 50, height: 50)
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
                                if isLiked {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(KlangTheme.accent)
                                }
                                Text(track.artist)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let onMore {
                    Button {
                        KlangHaptics.selection()
                        onMore()
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KlangTheme.textMuted)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Menu {
                        Button(action: {
                            KlangHaptics.light()
                            onToggleLike()
                        }) {
                            Label(isLiked ? "좋아요 취소" : "좋아요", systemImage: isLiked ? "heart.slash" : "heart")
                        }
                        Button(action: onPlayNext) {
                            Label("바로 다음에 재생", systemImage: "text.insert")
                        }
                        Button(action: onAddToQueue) {
                            Label("재생 목록에 추가", systemImage: "text.append")
                        }
                        if !playlists.isEmpty, let onAddToPlaylist {
                            Menu {
                                ForEach(playlists) { pl in
                                    Button(pl.name) { onAddToPlaylist(pl.id) }
                                }
                            } label: {
                                Label("플레이리스트에 담기", systemImage: "plus.rectangle.on.folder")
                            }
                        }
                        Divider()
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
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KlangTheme.textMuted)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.vertical, 7)
            .padding(.leading, rank != nil ? 16 : 20)
            .padding(.trailing, 10)

            if showDivider {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.leading, rank != nil ? 114 : 82)
                    .padding(.trailing, 20)
            }
        }
    }
}

struct MiniPlayerBar: View {
    @ObservedObject var player: AudioPlayerManager
    let onExpand: () -> Void

    @State private var swipeOffset: CGFloat = 0

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, player.currentTime / player.duration))
    }

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    ArtworkImage(url: track.highResArtworkURL, size: 42, cornerRadius: 9)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if player.isLoading {
                        ProgressView()
                            .tint(KlangTheme.accent)
                            .frame(width: 36, height: 36)
                    } else {
                        Button {
                            KlangHaptics.light()
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        KlangHaptics.light()
                        player.nextTrack(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Ultra-crisp 2px coral progress hairline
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
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(KlangTheme.surface.opacity(0.85))
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .padding(.horizontal, 14)
            .offset(x: swipeOffset)
            .contentShape(Rectangle())
            .onTapGesture {
                KlangHaptics.light()
                onExpand()
            }
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { val in
                        if abs(val.translation.width) > abs(val.translation.height) {
                            swipeOffset = val.translation.width * 0.25
                        }
                    }
                    .onEnded { val in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            swipeOffset = 0
                        }
                        if val.translation.width < -50 {
                            KlangHaptics.light()
                            player.nextTrack(userInitiated: true)
                        } else if val.translation.width > 50 {
                            KlangHaptics.light()
                            player.previousTrack()
                        } else if val.translation.height < -35 {
                            KlangHaptics.light()
                            onExpand()
                        }
                    }
            )
        }
    }
}
