import SwiftUI

struct NowPlayingView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: Int = 0 // 0: 커버, 1: 가사, 2: 재생 목록
    @State private var showEQ: Bool = false
    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0

    var body: some View {
        ZStack {
            // Ambient Blurred Artwork Backdrop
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

            VStack(spacing: 14) {
                // Top Drag Handle & Mode Switcher
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 40, height: 4)
                    .padding(.top, 10)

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

                    Button {
                        showEQ = true
                    } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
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

                // Error Banner if any
                if let err = player.errorMessage {
                    Text(err)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.60))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(0.18)))
                }

                // Track Metadata + Like + EQ Pill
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
                                ProgressView()
                                    .tint(.black)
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

                // Bottom Utility Strip (Studio EQ Chip)
                HStack {
                    Button {
                        showEQ = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 12, weight: .bold))
                            Text("사운드 · \(player.dsp.activePresetLabel)")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(player.dsp.enabled ? KlangTheme.accent.opacity(0.15) : KlangTheme.surfaceLight)
                                .overlay(
                                    Capsule().stroke(
                                        player.dsp.enabled ? KlangTheme.accent.opacity(0.42) : KlangTheme.hairline,
                                        lineWidth: 1
                                    )
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 18)
            }
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
        }
    }

    private var artworkStage: some View {
        VStack {
            Spacer()
            if let track = player.currentTrack {
                ArtworkImage(url: track.highResArtworkURL, size: 300, cornerRadius: 20)
                    .shadow(color: .black.opacity(0.55), radius: 26, y: 14)
                    .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                    .animation(.spring(response: 0.4, dampingFraction: 0.78), value: player.isPlaying)
            }
            Spacer()
        }
    }

    private var lyricsStage: some View {
        Group {
            if player.isLoadingLyrics {
                ProgressView("가사를 불러오는 중...")
                    .tint(KlangTheme.accent)
                    .foregroundStyle(KlangTheme.textSecondary)
            } else if let lyr = player.lyrics, lyr.isSynced {
                let activeIdx = activeLyricIndex(lines: lyr.syncedLines, time: player.currentTime)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            Spacer(minLength: 40)
                            ForEach(Array(lyr.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                let isCurrent = idx == activeIdx
                                Button {
                                    player.seek(to: line.timeSeconds)
                                } label: {
                                    Text(line.text)
                                        .font(.system(size: isCurrent ? 22 : 17, weight: isCurrent ? .heavy : .semibold))
                                        .foregroundStyle(isCurrent ? .white : Color.white.opacity(0.36))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .animation(.easeOut(duration: 0.2), value: isCurrent)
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
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(KlangTheme.textPrimary.opacity(0.86))
                        .lineSpacing(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 32))
                        .foregroundStyle(KlangTheme.textMuted)
                    Text("이 곡의 싱크 가사를 찾지 못했습니다.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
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
