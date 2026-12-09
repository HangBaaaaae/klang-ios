import SwiftUI

/// Immersive full-screen Now Playing & Synced Lyrics view calibrated for iPhone 17 Pro (402×874 pt).
/// Supports swipe-down to dismiss, horizontal cover swipe for next/prev, Apple Music slim scrubber,
/// native AirPlay/AirPods route picker, and full-screen synced Korean-translated lyrics.
struct NowPlayingView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Int = 0 // 0: 커버, 1: 가사, 2: 재생 목록
    @State private var showEQ: Bool = false
    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0
    @State private var artworkDragOffset: CGFloat = 0
    @State private var dismissDragY: CGFloat = 0

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        VStack(spacing: 0) {
            if mode == 0 {
                coverModeLayout
            } else if mode == 1 {
                lyricsModeLayout
            } else {
                queueModeLayout
            }

            // Minimalist 4-Icon Apple Music Bottom Row: Lyrics · EQ · AirPlay · Queue
            HStack {
                Spacer()
                Button {
                    KlangHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mode = (mode == 1) ? 0 : 1
                    }
                } label: {
                    Image(systemName: mode == 1 ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(mode == 1 ? .white : KlangTheme.textSecondary)
                        .frame(width: 44, height: 40)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    KlangHaptics.light()
                    showEQ = true
                } label: {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                        .frame(width: 44, height: 40)
                }
                .buttonStyle(.plain)

                Spacer()

                AirPlayRouteButton()
                    .frame(width: 44, height: 40)

                Spacer()

                Button {
                    KlangHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mode = (mode == 2) ? 0 : 2
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(mode == 2 ? .white : KlangTheme.textSecondary)
                        .frame(width: 44, height: 40)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: max(0, dismissDragY))
        .background {
            ambientBackdrop
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var ambientBackdrop: some View {
        GeometryReader { geo in
            ZStack {
                KlangTheme.canvas
                if let track = player.currentTrack {
                    ArtworkImage(url: track.highResArtworkURL, size: max(geo.size.width, geo.size.height), cornerRadius: 0)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 74)
                        .opacity(0.42)
                        .clipped()
                }
                LinearGradient(
                    colors: [
                        KlangTheme.canvas.opacity(0.24),
                        KlangTheme.canvas.opacity(0.76),
                        KlangTheme.canvas.opacity(0.97),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    // MARK: - Mode 0: Cover Mode (Exact 402×874 iPhone 17 Pro Proportions + Swipe Down Dismiss)

    private var coverModeLayout: some View {
        GeometryReader { geo in
            let artSize = min(geo.size.width - 52, geo.size.height * 0.48, 350)

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 38, height: 4)
                    .padding(.top, 8)

                HStack {
                    Button {
                        KlangHaptics.light()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if let timerText = player.sleepTimerBadgeText {
                        Label(timerText, systemImage: "moon.zzz")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(KlangTheme.accent)
                            .monospacedDigit()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(KlangTheme.accent.opacity(0.16)))
                    }

                    Spacer()

                    moreMenu
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)

                Spacer(minLength: 10)

                // Large Album Artwork (Swipe Left/Right = Next/Prev, Swipe Down = Dismiss)
                if let track = player.currentTrack {
                    ArtworkImage(url: track.highResArtworkURL, size: max(220, artSize), cornerRadius: 20)
                        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
                        .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                        .offset(x: artworkDragOffset)
                        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: player.isPlaying)
                        .gesture(
                            DragGesture(minimumDistance: 20)
                                .onChanged { val in
                                    if abs(val.translation.height) > abs(val.translation.width) && val.translation.height > 0 {
                                        dismissDragY = val.translation.height * 0.65
                                    } else {
                                        artworkDragOffset = val.translation.width * 0.35
                                    }
                                }
                                .onEnded { val in
                                    if dismissDragY > 90 {
                                        KlangHaptics.light()
                                        dismiss()
                                        dismissDragY = 0
                                        return
                                    }
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                        dismissDragY = 0
                                        artworkDragOffset = 0
                                    }
                                    if val.translation.width < -60 {
                                        KlangHaptics.light()
                                        player.nextTrack(userInitiated: true)
                                    } else if val.translation.width > 60 {
                                        KlangHaptics.light()
                                        player.previousTrack()
                                    }
                                }
                        )
                }

                Spacer(minLength: 14)

                if let err = player.errorMessage {
                    Text(err)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.60))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.18)))
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }

                // Title + Artist + Heart
                if let track = player.currentTrack {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.system(size: 21, weight: .heavy))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button {
                            KlangHaptics.medium()
                            library.toggleLike(track)
                        } label: {
                            let liked = library.isLiked(track)
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(liked ? KlangTheme.accent : KlangTheme.textSecondary)
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 26)
                }

                // Apple Music Style Slim Interactive Scrubber
                VStack(spacing: 2) {
                    KlangScrubber(
                        value: Binding(
                            get: { isScrubbing ? scrubTime : player.currentTime },
                            set: { newVal in scrubTime = newVal }
                        ),
                        range: 0...max(player.duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                scrubTime = player.currentTime
                                isScrubbing = true
                            } else {
                                player.seek(to: scrubTime)
                                isScrubbing = false
                            }
                        }
                    )

                    HStack {
                        Text(KlangTheme.formatTime(isScrubbing ? scrubTime : player.currentTime))
                        Spacer()
                        Text(KlangTheme.formatTime(player.duration))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KlangTheme.textMuted)
                    .monospacedDigit()
                }
                .padding(.horizontal, 26)
                .padding(.top, 10)

                // Spacious Transport Controls
                HStack {
                    Button {
                        KlangHaptics.selection()
                        player.isShuffled.toggle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(player.isShuffled ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        KlangHaptics.light()
                        player.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        KlangHaptics.medium()
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(.white)
                                .frame(width: 68, height: 68)
                            if player.isLoading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 27, weight: .black))
                                    .foregroundStyle(.black)
                                    .offset(x: player.isPlaying ? 0 : 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        KlangHaptics.light()
                        player.nextTrack(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        KlangHaptics.selection()
                        player.repeatMode = player.repeatMode.next
                    } label: {
                        Image(systemName: player.repeatMode.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(player.repeatMode == .off ? KlangTheme.textSecondary : KlangTheme.accent)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 26)
                .padding(.top, 14)
                .padding(.bottom, 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: - Mode 1: Fullscreen Synced Lyrics

    private var lyricsModeLayout: some View {
        VStack(spacing: 0) {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkImage(url: track.highResArtworkURL, size: 40, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    moreMenu
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }

            Group {
                if player.isLoadingLyrics {
                    Spacer()
                    ProgressView().tint(.white)
                    Spacer()
                } else if let lyr = player.lyrics, lyr.isSynced {
                    let effectiveTime = player.currentTime + player.lyricsOffsetSeconds
                    let activeIdx = activeLyricIndex(lines: lyr.syncedLines, time: effectiveTime)
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 22) {
                                Spacer(minLength: 36)
                                ForEach(Array(lyr.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                    let isCurrent = idx == activeIdx
                                    Button {
                                        KlangHaptics.selection()
                                        player.seek(to: max(0, line.timeSeconds - player.lyricsOffsetSeconds))
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(line.text)
                                                .font(.system(size: isCurrent ? 25 : 19, weight: isCurrent ? .heavy : .bold))
                                                .foregroundStyle(isCurrent ? .white : Color.white.opacity(0.32))
                                                .shadow(color: isCurrent ? .white.opacity(0.2) : .clear, radius: 8)
                                            if player.showLyricsTranslation,
                                               idx < player.translatedLines.count,
                                               !player.translatedLines[idx].isEmpty {
                                                Text(player.translatedLines[idx])
                                                    .font(.system(size: isCurrent ? 15 : 13, weight: .semibold))
                                                    .foregroundStyle(isCurrent ? KlangTheme.accent.opacity(0.95) : Color.white.opacity(0.26))
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .animation(.easeOut(duration: 0.22), value: isCurrent)
                                    }
                                    .buttonStyle(.plain)
                                    .id(idx)
                                }
                                Spacer(minLength: 90)
                            }
                            .padding(.horizontal, 24)
                        }
                        .onChange(of: activeIdx) { newIdx in
                            if let newIdx {
                                withAnimation(.easeInOut(duration: 0.35)) {
                                    proxy.scrollTo(newIdx, anchor: .center)
                                }
                            }
                        }
                    }
                } else if let plain = player.lyrics?.plainText, !plain.isEmpty {
                    ScrollView {
                        Text(plain)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineSpacing(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(24)
                    }
                } else {
                    Spacer()
                    Text("싱크 가사가 없습니다.")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                if let lyr = player.lyrics, lyr.needsKoreanTranslation {
                    Button {
                        KlangHaptics.light()
                        player.toggleLyricsTranslation()
                    } label: {
                        HStack(spacing: 5) {
                            if player.isTranslatingLyrics {
                                ProgressView().scaleEffect(0.65).tint(.white)
                            }
                            Text("한글 번역")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(player.showLyricsTranslation ? .white : KlangTheme.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(player.showLyricsTranslation ? Color.white.opacity(0.22) : Color.white.opacity(0.10))
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    KlangHaptics.medium()
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(.white)
                            .frame(width: 44, height: 44)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .black))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 1.5)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Mode 2: Up Next Queue

    private var queueModeLayout: some View {
        VStack(spacing: 0) {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkImage(url: track.highResArtworkURL, size: 40, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("다음 재생 목록")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                        Text("\(player.queue.count)곡")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                    }
                    Spacer()
                    moreMenu
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(player.queue.enumerated()), id: \.element.videoId) { idx, track in
                        TrackRow(
                            track: track,
                            isCurrent: idx == player.currentIndex,
                            isPlaying: player.isPlaying,
                            isLiked: library.isLiked(track),
                            playlists: library.playlists,
                            showDivider: idx < player.queue.count - 1,
                            onTap: { player.playAt(index: idx) },
                            onPlayNext: { player.playNext(track) },
                            onAddToQueue: { player.appendToQueue(track) },
                            onToggleLike: { library.toggleLike(track) },
                            onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) }
                        )
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            if let track = player.currentTrack {
                let isSaved = offline.isDownloaded(track.videoId)
                Button {
                    if isSaved { offline.delete(videoId: track.videoId) } else { offline.download(track) }
                } label: {
                    Label(isSaved ? "오프라인 저장 삭제" : "오프라인 저장", systemImage: isSaved ? "trash" : "arrow.down.circle")
                }

                if !library.playlists.isEmpty {
                    Menu {
                        ForEach(library.playlists) { pl in
                            Button(pl.name) { library.addTrack(track, toPlaylist: pl.id) }
                        }
                    } label: {
                        Label("플레이리스트에 담기", systemImage: "plus.rectangle.on.folder")
                    }
                }
            }

            Menu {
                ForEach(speedChoices, id: \.self) { rate in
                    Button {
                        player.setPlaybackRate(rate)
                    } label: {
                        let txt = String(format: "%.2gx", rate)
                        if abs(player.playbackRate - rate) < 0.01 {
                            Label(txt, systemImage: "checkmark")
                        } else {
                            Text(txt)
                        }
                    }
                }
            } label: {
                Label("재생 속도 (\(String(format: "%.2gx", player.playbackRate)))", systemImage: "gauge.with.needle")
            }

            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { mins in
                    Button("\(mins)분 후 종료") { player.setSleepTimer(minutes: mins) }
                }
                Button("이 곡 끝나면 종료") { player.setSleepAtEndOfTrack() }
                if player.sleepTimerBadgeText != nil {
                    Divider()
                    Button("타이머 끄기", role: .destructive) { player.cancelSleepTimer() }
                }
            } label: {
                Label("수면 타이머", systemImage: "moon.zzz")
            }

            if mode == 1 {
                Menu {
                    Button("가사 0.2초 빠르게 (-0.2s)") { player.adjustLyricsOffset(by: -0.2) }
                    Button("가사 0.2초 느리게 (+0.2s)") { player.adjustLyricsOffset(by: 0.2) }
                    Button("싱크 초기화 (0.0s)") { player.resetLyricsOffset() }
                } label: {
                    Label("가사 싱크 조절 (\(String(format: "%+.1fs", player.lyricsOffsetSeconds)))", systemImage: "clock.arrow.2.circlepath")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
    }

    private func activeLyricIndex(lines: [LyricLine], time: Double) -> Int? {
        var found: Int?
        for (idx, line) in lines.enumerated() {
            if line.timeSeconds <= time + 0.15 {
                found = idx
            } else {
                break
            }
        }
        return found
    }
}
