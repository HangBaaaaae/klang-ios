import SwiftUI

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

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack {
            // Full-bleed dreamy ambient color wash from album artwork
            KlangTheme.canvas.ignoresSafeArea()
            if let track = player.currentTrack {
                AsyncImage(url: track.highResArtworkURL) { phase in
                    if case .success(let img) = phase {
                        img
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 74)
                            .opacity(0.42)
                            .ignoresSafeArea()
                    }
                }
                LinearGradient(
                    colors: [
                        KlangTheme.canvas.opacity(0.24),
                        KlangTheme.canvas.opacity(0.76),
                        KlangTheme.canvas.opacity(0.96),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                if mode == 0 {
                    coverModeLayout
                } else if mode == 1 {
                    lyricsModeLayout
                } else {
                    queueModeLayout
                }

                // Minimalist 3-Icon Bottom Row (Apple Music Style): Lyrics · EQ · Queue
                HStack(spacing: 62) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            mode = (mode == 1) ? 0 : 1
                        }
                    } label: {
                        Image(systemName: mode == 1 ? "quote.bubble.fill" : "quote.bubble")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(mode == 1 ? .white : KlangTheme.textSecondary)
                            .frame(width: 42, height: 38)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showEQ = true
                    } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 42, height: 38)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            mode = (mode == 2) ? 0 : 2
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(mode == 2 ? .white : KlangTheme.textSecondary)
                            .frame(width: 42, height: 38)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Mode 0: Cover Mode (Mockup Left)

    private var coverModeLayout: some View {
        VStack(spacing: 16) {
            Capsule()
                .fill(Color.white.opacity(0.28))
                .frame(width: 38, height: 4)
                .padding(.top, 10)

            HStack {
                Button { dismiss() } label: {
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
            .padding(.horizontal, 18)

            Spacer(minLength: 6)

            // Large Centered Album Artwork with Horizontal Swipe Next/Prev
            if let track = player.currentTrack {
                ArtworkImage(url: track.highResArtworkURL, size: 312, cornerRadius: 20)
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                    .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                    .offset(x: artworkDragOffset)
                    .animation(.spring(response: 0.4, dampingFraction: 0.78), value: player.isPlaying)
                    .gesture(
                        DragGesture(minimumDistance: 24)
                            .onChanged { val in
                                artworkDragOffset = val.translation.width * 0.35
                            }
                            .onEnded { val in
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    artworkDragOffset = 0
                                }
                                if val.translation.width < -65 {
                                    player.nextTrack(userInitiated: true)
                                } else if val.translation.width > 65 {
                                    player.previousTrack()
                                }
                            }
                    )
            }

            Spacer(minLength: 8)

            if let err = player.errorMessage {
                Text(err)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.60))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.red.opacity(0.18)))
            }

            // Title + Artist + Coral Heart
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
                    Spacer()
                    Button {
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

            // Sleek Scrubber
            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubTime : player.currentTime },
                        set: { newVal in
                            scrubTime = newVal
                            isScrubbing = true
                        }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if !editing {
                            player.seek(to: scrubTime)
                            isScrubbing = false
                        }
                    }
                )
                .tint(.white)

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

            // Spacious Transport Controls
            HStack(spacing: 30) {
                Button { player.isShuffled.toggle() } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(player.isShuffled ? KlangTheme.accent : KlangTheme.textSecondary)
                }
                .buttonStyle(.plain)

                Button { player.previousTrack() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button { player.togglePlayPause() } label: {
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

                Button { player.nextTrack(userInitiated: true) } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button { player.repeatMode = player.repeatMode.next } label: {
                    Image(systemName: player.repeatMode.systemImage)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(player.repeatMode == .off ? KlangTheme.textSecondary : KlangTheme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Mode 1: Fullscreen Synced Lyrics (Mockup Right)

    private var lyricsModeLayout: some View {
        VStack(spacing: 0) {
            // Compact Mini Track Header
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkImage(url: track.highResArtworkURL, size: 40, cornerRadius: 8)
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(KlangTheme.textMuted)
                        Text(track.artist)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    moreMenu
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 8)
            }

            // Fullscreen Lyrics Stage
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
                                Spacer(minLength: 42)
                                ForEach(Array(lyr.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                    let isCurrent = idx == activeIdx
                                    Button {
                                        player.seek(to: max(0, line.timeSeconds - player.lyricsOffsetSeconds))
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(line.text)
                                                .font(.system(size: isCurrent ? 26 : 20, weight: isCurrent ? .heavy : .bold))
                                                .foregroundStyle(isCurrent ? .white : Color.white.opacity(0.32))
                                                .shadow(color: isCurrent ? .white.opacity(0.22) : .clear, radius: 8)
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
                                Spacer(minLength: 100)
                            }
                            .padding(.horizontal, 26)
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
                            .padding(26)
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

            // Bottom Lyrics Bar: [한글 번역] (only if foreign) + Compact Pause Circle
            HStack {
                if let lyr = player.lyrics, lyr.needsKoreanTranslation {
                    Button {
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
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(.white)
                            .frame(width: 42, height: 42)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .black))
                            .foregroundStyle(.black)
                            .offset(x: player.isPlaying ? 0 : 1.5)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 26)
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
                .padding(.top, 18)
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
                            showDivider: idx < player.queue.count - 1,
                            onTap: { player.playAt(index: idx) },
                            onPlayNext: { player.playNext(track) },
                            onAddToQueue: { player.appendToQueue(track) },
                            onToggleLike: { library.toggleLike(track) }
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
