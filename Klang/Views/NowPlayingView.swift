import SwiftUI

struct NowPlayingView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: Int = 0 // 0: 커버, 1: 가사, 2: 재생 목록
    @State private var showEQ: Bool = false
    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0

    private let speedChoices: [Float] = [0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack {
            KlangTheme.canvas.ignoresSafeArea()
            if let track = player.currentTrack {
                AsyncImage(url: track.highResArtworkURL) { phase in
                    if case .success(let img) = phase {
                        img
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 64)
                            .opacity(0.32)
                            .ignoresSafeArea()
                    }
                }
                LinearGradient(
                    colors: [
                        KlangTheme.canvas.opacity(0.35),
                        KlangTheme.canvas.opacity(0.88),
                        KlangTheme.canvas,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 12) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 40, height: 4)
                    .padding(.top, 10)

                // Top Header Bar
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Picker("모드", selection: $activeTab) {
                        Text("커버").tag(0)
                        Text("가사").tag(1)
                        Text("재생 목록").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 224)

                    Spacer()

                    if let track = player.currentTrack {
                        let isSaved = offline.isDownloaded(track.videoId)
                        let isBusy = offline.isDownloading(track.videoId)
                        Button {
                            if isSaved {
                                offline.delete(videoId: track.videoId)
                            } else {
                                offline.download(track)
                            }
                        } label: {
                            if isBusy {
                                ProgressView()
                                    .scaleEffect(0.75)
                                    .tint(KlangTheme.accent)
                                    .frame(width: 36, height: 36)
                            } else {
                                Image(systemName: isSaved ? "arrow.down.circle.fill" : "arrow.down.circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(isSaved ? Color(red: 0.55, green: 0.90, blue: 0.66) : KlangTheme.textSecondary)
                                    .frame(width: 36, height: 36)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)

                // Center Content: Artwork / Synced Lyrics / Queue
                Group {
                    if activeTab == 0 {
                        artworkStage
                    } else if activeTab == 1 {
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
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(0.18)))
                }

                // Track Metadata + Like
                if let track = player.currentTrack {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(track.title)
                                    .font(.system(size: 20, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if player.isPlayingOffline {
                                    Text("OFFLINE")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(Color(red: 0.55, green: 0.90, blue: 0.66))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color(red: 0.55, green: 0.90, blue: 0.66).opacity(0.16)))
                                }
                            }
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

                // Scrubbable Timeline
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
                .padding(.vertical, 2)

                // Bottom Utility Strip: Studio EQ · Playback Speed · Sleep Timer
                HStack(spacing: 8) {
                    Button {
                        showEQ = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 12, weight: .bold))
                            Text(player.dsp.activePresetLabel)
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(pillBackground(active: player.dsp.enabled))
                    }
                    .buttonStyle(.plain)

                    // Playback Speed Menu
                    Menu {
                        ForEach(speedChoices, id: \.self) { rate in
                            Button {
                                player.setPlaybackRate(rate)
                            } label: {
                                let label = String(format: "%.2gx", rate)
                                if abs(player.playbackRate - rate) < 0.01 {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gauge.with.needle")
                                .font(.system(size: 12, weight: .bold))
                            Text(String(format: "%.2gx", player.playbackRate))
                                .font(.system(size: 12, weight: .bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(abs(player.playbackRate - 1.0) > 0.01 ? KlangTheme.accent : KlangTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(pillBackground(active: abs(player.playbackRate - 1.0) > 0.01))
                    }

                    // Sleep Timer Menu
                    Menu {
                        ForEach([15, 30, 45, 60], id: \.self) { mins in
                            Button("\(mins)분 후 종료") {
                                player.setSleepTimer(minutes: mins)
                            }
                        }
                        Button("현재 곡 끝나면 종료") {
                            player.setSleepAtEndOfTrack()
                        }
                        if player.sleepTimerBadgeText != nil {
                            Divider()
                            Button("타이머 끄기", role: .destructive) {
                                player.cancelSleepTimer()
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "moon.zzz")
                                .font(.system(size: 12, weight: .bold))
                            Text(player.sleepTimerBadgeText ?? "타이머")
                                .font(.system(size: 12, weight: .bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(player.sleepTimerBadgeText != nil ? KlangTheme.accent : KlangTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(pillBackground(active: player.sleepTimerBadgeText != nil))
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
        }
    }

    private func pillBackground(active: Bool) -> some View {
        Capsule()
            .fill(active ? KlangTheme.accent.opacity(0.15) : KlangTheme.surfaceLight)
            .overlay(
                Capsule().stroke(
                    active ? KlangTheme.accent.opacity(0.42) : KlangTheme.hairline,
                    lineWidth: 1
                )
            )
    }

    private var artworkStage: some View {
        VStack {
            Spacer()
            if let track = player.currentTrack {
                ArtworkImage(url: track.highResArtworkURL, size: 296, cornerRadius: 20)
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
                ProgressView("가사를 불러오는 중...")
                    .tint(KlangTheme.accent)
                    .foregroundStyle(KlangTheme.textSecondary)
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

                // Compact 1-Row Lyrics Utility Bar: Korean Translation + ±0.1s Sync Adjust
                HStack(spacing: 8) {
                    if lyr.needsKoreanTranslation {
                        Button {
                            player.toggleLyricsTranslation()
                        } label: {
                            HStack(spacing: 5) {
                                if player.isTranslatingLyrics {
                                    ProgressView().scaleEffect(0.65).tint(.white)
                                } else {
                                    Image(systemName: "character.bubble")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                Text("한글 번역")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(player.showLyricsTranslation ? .white : KlangTheme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(pillBackground(active: player.showLyricsTranslation))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            player.adjustLyricsOffset(by: -0.1)
                        } label: {
                            Text("-0.1s")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(KlangTheme.surfaceLight))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.resetLyricsOffset()
                        } label: {
                            Text(String(format: "싱크 %+.1fs", player.lyricsOffsetSeconds))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(abs(player.lyricsOffsetSeconds) > 0.01 ? KlangTheme.accent : KlangTheme.textMuted)
                                .monospacedDigit()
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.adjustLyricsOffset(by: 0.1)
                        } label: {
                            Text("+0.1s")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(KlangTheme.surfaceLight))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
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
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 32))
                        .foregroundStyle(KlangTheme.textMuted)
                    Text("이 곡의 싱크 가사를 찾지 못했습니다.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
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
