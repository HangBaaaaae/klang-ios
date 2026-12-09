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

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack {
            KlangTheme.canvas.ignoresSafeArea()
            if let track = player.currentTrack {
                AsyncImage(url: track.highResArtworkURL) { phase in
                    if case .success(let img) = phase {
                        img
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 68)
                            .opacity(0.30)
                            .ignoresSafeArea()
                    }
                }
                LinearGradient(
                    colors: [
                        KlangTheme.canvas.opacity(0.32),
                        KlangTheme.canvas.opacity(0.88),
                        KlangTheme.canvas,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 14) {
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(width: 38, height: 4)
                    .padding(.top, 10)

                // Ultra-clean Top Bar: Close + More Menu (Offline / Speed / Sleep Timer / Sync)
                HStack {
                    Button {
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
                            .background(Capsule().fill(KlangTheme.accent.opacity(0.15)))
                    }

                    Spacer()

                    moreMenu
                }
                .padding(.horizontal, 16)

                // Center Stage
                Group {
                    if mode == 0 {
                        artworkStage
                    } else if mode == 1 {
                        lyricsStage
                    } else {
                        queueStage
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let err = player.errorMessage {
                    Text(err)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.60))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.red.opacity(0.18)))
                }

                // Track Metadata + Heart
                if let track = player.currentTrack {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.system(size: 20, weight: .heavy))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            library.toggleLike(track)
                        } label: {
                            let liked = library.isLiked(track)
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(liked ? KlangTheme.accent : KlangTheme.textSecondary)
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                }

                // Timeline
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
                    .tint(KlangTheme.accent)

                    HStack {
                        Text(KlangTheme.formatTime(isScrubbing ? scrubTime : player.currentTime))
                        Spacer()
                        Text(KlangTheme.formatTime(player.duration))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KlangTheme.textMuted)
                    .monospacedDigit()
                }
                .padding(.horizontal, 24)

                // Transport Controls
                HStack(spacing: 28) {
                    Button {
                        player.isShuffled.toggle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(player.isShuffled ? KlangTheme.accent : KlangTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.previousTrack()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(.white)
                                .frame(width: 66, height: 66)
                            if player.isLoading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 26, weight: .black))
                                    .foregroundStyle(.black)
                                    .offset(x: player.isPlaying ? 0 : 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.nextTrack(userInitiated: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.repeatMode = player.repeatMode.next
                    } label: {
                        Image(systemName: player.repeatMode.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(player.repeatMode == .off ? KlangTheme.textSecondary : KlangTheme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)

                // Minimalist 3-Icon Bottom Row (Apple Music Style): Lyrics · EQ · Queue
                HStack(spacing: 56) {
                    Button {
                        mode = (mode == 1) ? 0 : 1
                    } label: {
                        Image(systemName: mode == 1 ? "quote.bubble.fill" : "quote.bubble")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(mode == 1 ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 40, height: 36)
                    }
                    .buttonStyle(.plain)

                    Button {
                        showEQ = true
                    } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 40, height: 36)
                    }
                    .buttonStyle(.plain)

                    Button {
                        mode = (mode == 2) ? 0 : 2
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(mode == 2 ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 40, height: 36)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
        }
    }

    private var moreMenu: some View {
        Menu {
            if let track = player.currentTrack {
                let isSaved = offline.isDownloaded(track.videoId)
                Button {
                    if isSaved {
                        offline.delete(videoId: track.videoId)
                    } else {
                        offline.download(track)
                    }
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
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(KlangTheme.textSecondary)
                .frame(width: 38, height: 38)
        }
    }

    private var artworkStage: some View {
        VStack {
            Spacer()
            if let track = player.currentTrack {
                ArtworkImage(url: track.highResArtworkURL, size: 304, cornerRadius: 20)
                    .shadow(color: .black.opacity(0.55), radius: 26, y: 14)
                    .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                    .animation(.spring(response: 0.4, dampingFraction: 0.78), value: player.isPlaying)
            }
            Spacer()
        }
    }

    private var lyricsStage: some View {
        VStack(spacing: 6) {
            if player.isLoadingLyrics {
                Spacer()
                ProgressView()
                    .tint(KlangTheme.accent)
                Spacer()
            } else if let lyr = player.lyrics, lyr.isSynced {
                let effectiveTime = player.currentTime + player.lyricsOffsetSeconds
                let activeIdx = activeLyricIndex(lines: lyr.syncedLines, time: effectiveTime)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            Spacer(minLength: 32)
                            ForEach(Array(lyr.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                let isCurrent = idx == activeIdx
                                Button {
                                    player.seek(to: max(0, line.timeSeconds - player.lyricsOffsetSeconds))
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(line.text)
                                            .font(.system(size: isCurrent ? 21 : 16, weight: isCurrent ? .heavy : .semibold))
                                            .foregroundStyle(isCurrent ? .white : Color.white.opacity(0.36))
                                        if player.showLyricsTranslation,
                                           idx < player.translatedLines.count,
                                           !player.translatedLines[idx].isEmpty {
                                            Text(player.translatedLines[idx])
                                                .font(.system(size: isCurrent ? 14 : 12, weight: .semibold))
                                                .foregroundStyle(isCurrent ? KlangTheme.accent.opacity(0.92) : Color.white.opacity(0.28))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .animation(.easeOut(duration: 0.2), value: isCurrent)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                            Spacer(minLength: 90)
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

                if lyr.needsKoreanTranslation {
                    Button {
                        player.toggleLyricsTranslation()
                    } label: {
                        HStack(spacing: 5) {
                            if player.isTranslatingLyrics {
                                ProgressView().scaleEffect(0.65).tint(.white)
                            }
                            Text(player.showLyricsTranslation ? "한글 번역 켜짐" : "한글 번역")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(player.showLyricsTranslation ? KlangTheme.accent : KlangTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(KlangTheme.surfaceLight))
                    }
                    .buttonStyle(.plain)
                }
            } else if let plain = player.lyrics?.plainText, !plain.isEmpty {
                ScrollView {
                    Text(plain)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(KlangTheme.textPrimary.opacity(0.86))
                        .lineSpacing(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            } else {
                Spacer()
                Text("싱크 가사가 없습니다.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)
                Spacer()
            }
        }
    }

    private var queueStage: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(player.queue.enumerated()), id: \.element.videoId) { idx, track in
                    TrackRow(
                        track: track,
                        isCurrent: idx == player.currentIndex,
                        isPlaying: player.isPlaying,
                        isLiked: library.isLiked(track),
                        onTap: { player.playAt(index: idx) },
                        onPlayNext: { player.playNext(track) },
                        onAddToQueue: { player.appendToQueue(track) },
                        onToggleLike: { library.toggleLike(track) }
                    )
                }
            }
            .padding(.vertical, 8)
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
