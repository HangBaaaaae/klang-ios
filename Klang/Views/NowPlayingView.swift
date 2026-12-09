import SwiftUI
import UIKit

/// Immersive full-screen Now Playing & Synced Lyrics view calibrated for iPhone 17 Pro (402×874 pt).
/// Features:
/// - Cover Mode: Swipe-down dismiss, horizontal artwork swipe, 2-line FLO-style live synced lyric preview
/// - Lyrics Mode: Immediate auto-scroll on enter, screen stay-awake while singing along, font scale,
///   collapsible Inline Sync Adjuster, Multi-Source Apple Music/LRCLIB Lyrics Picker
/// - Queue Mode: Swipe-to-delete, drag-to-reorder, clear upcoming queue
/// - Clean 3-Icon Bottom Row (Lyrics · AirPlay · Queue) — EQ clutter removed!
struct NowPlayingView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Int = 0 // 0: 커버, 1: 가사, 2: 재생 목록
    @State private var showSyncAdjuster: Bool = false
    @State private var showLyricsPicker: Bool = false
    @State private var showLyricShare: Bool = false
    @State private var showArtistSheet: Bool = false
    @State private var userPausedAutoScroll: Bool = false
    @State private var autoScrollResumeTask: Task<Void, Never>?
    @State private var actionTrack: Track?
    @State private var isScrubbing: Bool = false
    @State private var scrubTime: Double = 0
    @State private var artworkDragOffset: CGFloat = 0
    @State private var dismissDragY: CGFloat = 0

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if mode == 0 {
                    coverModeLayout
                } else if mode == 1 {
                    lyricsModeLayout
                } else {
                    queueModeLayout
                }

                // Ultra-Clean 3-Icon Apple Music Bottom Row: Lyrics · AirPlay · Queue (zero EQ clutter!)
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
                            .frame(width: 48, height: 40)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    AirPlayRouteButton()
                        .frame(width: 48, height: 40)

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
                            .frame(width: 48, height: 40)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
            }

            ToastOverlayView()
                .padding(.bottom, 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: max(0, dismissDragY))
        .background {
            ambientBackdrop
        }
        .onAppear { updateIdleTimer() }
        .onChange(of: mode) { _ in updateIdleTimer() }
        .onChange(of: player.isPlaying) { _ in updateIdleTimer() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .sheet(isPresented: $showLyricsPicker) {
            LyricsPickerSheet(player: player)
                .presentationDetents([.fraction(0.76), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showLyricShare) {
            if let track = player.currentTrack {
                let rawLines: [String] = {
                    if let lyr = player.selectedLyrics, lyr.isSynced {
                        return lyr.syncedLines.map(\.text)
                    }
                    return (player.selectedLyrics?.plainText ?? "")
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                }()
                let activeIdx = player.selectedLyrics.flatMap {
                    $0.isSynced ? activeLyricIndex(lines: $0.syncedLines, time: player.effectiveLyricTime) : nil
                }
                LyricShareSheet(track: track, lines: rawLines, initialActiveIndex: activeIdx)
                    .presentationDetents([.fraction(0.88), .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showArtistSheet) {
            if let track = player.currentTrack {
                NavigationStack {
                    ArtistDetailView(artistName: track.artist, player: player, library: library, showsCloseButton: true)
                }
            }
        }
        .sheet(item: $actionTrack) { track in
            TrackActionSheet(track: track, player: player, library: library)
                .presentationDetents([.fraction(0.56), .medium])
                .presentationDragIndicator(.visible)
        }
    }

    private func updateIdleTimer() {
        // Keep iPhone screen awake while viewing Fullscreen Lyrics during active playback!
        UIApplication.shared.isIdleTimerDisabled = (mode == 1 && player.isPlaying)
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

    // MARK: - Mode 0: Cover Mode (Exact 402×874 iPhone 17 Pro Proportions + 2-Line Live Lyric Preview)

    private var coverModeLayout: some View {
        GeometryReader { geo in
            let artSize = min(geo.size.width - 68, geo.size.height * 0.42, 316)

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

                    HStack(spacing: 6) {
                        if abs(player.playbackRate - 1.0) > 0.01 {
                            Button {
                                KlangHaptics.selection()
                                player.setPlaybackRate(1.0)
                                ToastManager.shared.show("재생 속도를 1.0x로 되돌렸습니다", icon: "gauge.with.needle")
                            } label: {
                                Label(String(format: "%.2gx", player.playbackRate), systemImage: "gauge.with.needle")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(KlangTheme.accent)
                                    .monospacedDigit()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(KlangTheme.accent.opacity(0.16)))
                            }
                            .buttonStyle(.plain)
                        }

                        if let timerText = player.sleepTimerBadgeText {
                            Label(timerText, systemImage: "moon.zzz")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(KlangTheme.accent)
                                .monospacedDigit()
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(KlangTheme.accent.opacity(0.16)))
                        }
                    }

                    Spacer()

                    moreMenu
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)

                Spacer(minLength: 8)

                // Large Album Artwork (Swipe Left/Right = Next/Prev)
                if let track = player.currentTrack {
                    ArtworkImage(url: track.highResArtworkURL, size: max(200, artSize), cornerRadius: 20)
                        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
                        .scaleEffect(player.isPlaying ? 1.0 : 0.94)
                        .offset(x: artworkDragOffset)
                        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: player.isPlaying)
                        .gesture(
                            DragGesture(minimumDistance: 20)
                                .onChanged { val in
                                    if abs(val.translation.width) > abs(val.translation.height) {
                                        artworkDragOffset = val.translation.width * 0.35
                                    }
                                }
                                .onEnded { val in
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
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

                // FLO-Style 2-Line Live Synced Lyric Preview (Tap to Expand Fullscreen Lyrics)
                Button {
                    KlangHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mode = 1
                    }
                } label: {
                    VStack(spacing: 4) {
                        if let pair = player.liveLyricPreviewPair {
                            if !pair.current.isEmpty {
                                Text(pair.current)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            if !pair.next.isEmpty {
                                Text(pair.next)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.46))
                                    .lineLimit(1)
                            }
                        } else if player.isLoadingLyrics {
                            Text("가사 불러오는 중...")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.32))
                        } else if let plainPreview = player.selectedLyrics?.previewText, !plainPreview.isEmpty {
                            Text(plainPreview)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.70))
                                .lineLimit(1)
                            Text("탭하여 전체 가사 보기")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.36))
                        } else {
                            Text("가사 보기 · 직접 선택")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.30))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .padding(.horizontal, 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 14)

                Spacer(minLength: 8)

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
                            Button {
                                KlangHaptics.light()
                                showArtistSheet = true
                            } label: {
                                HStack(spacing: 4) {
                                    Text(track.artist)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(KlangTheme.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 8)
                        Button {
                            KlangHaptics.medium()
                            let willLike = !library.isLiked(track)
                            library.toggleLike(track)
                            ToastManager.shared.show(
                                willLike ? "좋아요한 곡에 추가했습니다" : "좋아요를 취소했습니다",
                                icon: willLike ? "heart.fill" : "heart.slash"
                            )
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
                .padding(.top, 12)
                .padding(.bottom, 6)

                // Subtle 1-Line "Next Up" Preview (Tap to open Queue!)
                if let next = player.upcomingTrack {
                    Button {
                        KlangHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            mode = 2
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("다음 곡")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(KlangTheme.textMuted)
                            Text("\(next.title) · \(next.artist)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            // Full-screen swipe-down to dismiss anywhere in Cover Mode!
            .simultaneousGesture(
                DragGesture(minimumDistance: 28)
                    .onChanged { val in
                        guard val.translation.height > 14,
                              val.translation.height > abs(val.translation.width) * 1.4 else { return }
                        dismissDragY = val.translation.height * 0.65
                    }
                    .onEnded { _ in
                        if dismissDragY > 95 {
                            KlangHaptics.light()
                            dismiss()
                            dismissDragY = 0
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                dismissDragY = 0
                            }
                        }
                    }
            )
        }
    }

    // MARK: - Mode 1: Fullscreen Synced Lyrics + Immediate Auto-Scroll + Inline Sync + Candidate Picker

    private var lyricsModeLayout: some View {
        let scale = player.lyricFontScale
        return VStack(spacing: 0) {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    Button {
                        KlangHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            mode = 0
                        }
                    } label: {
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
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
                } else if let lyr = player.selectedLyrics, lyr.isSynced {
                    let effectiveTime = player.effectiveLyricTime
                    let activeIdx = activeLyricIndex(lines: lyr.syncedLines, time: effectiveTime)
                    ScrollViewReader { proxy in
                        ZStack(alignment: .bottom) {
                            ScrollView(showsIndicators: false) {
                                LazyVStack(alignment: .leading, spacing: 22) {
                                    Spacer(minLength: 36)
                                    ForEach(Array(lyr.syncedLines.enumerated()), id: \.element.id) { idx, line in
                                        let isCurrent = idx == activeIdx
                                        let fontSize = (isCurrent ? 25.0 : 19.0) * scale
                                        Button {
                                            KlangHaptics.selection()
                                            resumeLyricsAutoScroll()
                                            player.seek(to: max(0, line.timeSeconds - player.lyricsOffsetSeconds + player.autoIntroOffsetSeconds))
                                        } label: {
                                            VStack(alignment: .leading, spacing: 5) {
                                                if isCurrent && line.hasSyllableTimings {
                                                    Text(syllableKaraokeText(line: line, time: effectiveTime, fontSize: fontSize))
                                                        .shadow(color: .white.opacity(0.22), radius: 8)
                                                } else {
                                                    Text(line.text)
                                                        .font(.system(size: fontSize, weight: isCurrent ? .heavy : .bold))
                                                        .foregroundStyle(isCurrent ? .white : Color.white.opacity(0.32))
                                                        .shadow(color: isCurrent ? .white.opacity(0.2) : .clear, radius: 8)
                                                }
                                                if player.showLyricsTranslation,
                                                   idx < player.translatedLines.count,
                                                   !player.translatedLines[idx].isEmpty {
                                                    Text(player.translatedLines[idx])
                                                        .font(.system(size: (isCurrent ? 15 : 13) * scale, weight: .semibold))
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
                            // Detect manual vertical drag (pause auto-scroll 5s) OR horizontal swipe (next/prev track!)
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 16)
                                    .onChanged { val in
                                        if abs(val.translation.height) > abs(val.translation.width) {
                                            pauseLyricsAutoScrollTemporarily()
                                        }
                                    }
                                    .onEnded { val in
                                        if abs(val.translation.width) > abs(val.translation.height) * 1.5 {
                                            if val.translation.width < -65 {
                                                KlangHaptics.light()
                                                resumeLyricsAutoScroll()
                                                player.nextTrack(userInitiated: true)
                                            } else if val.translation.width > 65 {
                                                KlangHaptics.light()
                                                resumeLyricsAutoScroll()
                                                player.previousTrack()
                                            }
                                        }
                                    }
                            )
                            .onAppear {
                                resumeLyricsAutoScroll()
                                if let activeIdx {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        proxy.scrollTo(activeIdx, anchor: .center)
                                    }
                                }
                            }
                            .onChange(of: activeIdx) { newIdx in
                                guard !userPausedAutoScroll, let newIdx else { return }
                                withAnimation(.easeInOut(duration: 0.32)) {
                                    proxy.scrollTo(newIdx, anchor: .center)
                                }
                            }

                            if userPausedAutoScroll, let activeIdx {
                                Button {
                                    KlangHaptics.selection()
                                    resumeLyricsAutoScroll()
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        proxy.scrollTo(activeIdx, anchor: .center)
                                    }
                                } label: {
                                    Label("현재 가사로", systemImage: "arrow.uturn.down")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule()
                                                .fill(KlangTheme.surface.opacity(0.92))
                                                .overlay(Capsule().stroke(KlangTheme.accent.opacity(0.65), lineWidth: 1))
                                        )
                                        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                                }
                                .buttonStyle(.plain)
                                .padding(.bottom, 10)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                    }
                } else if let plain = player.selectedLyrics?.plainText, !plain.isEmpty {
                    ScrollView {
                        Text(plain)
                            .font(.system(size: 18 * scale, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineSpacing(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(24)
                    }
                } else {
                    Spacer()
                    VStack(spacing: 14) {
                        Text("자동 매칭된 싱크 가사가 없습니다.")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
                        Button {
                            KlangHaptics.light()
                            showLyricsPicker = true
                        } label: {
                            Label("가사 직접 검색 · 선택", systemImage: "text.magnifyingglass")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(KlangTheme.accent))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Collapsible Inline Real-Time Sync Offset Adjuster Bar
            if showSyncAdjuster {
                VStack(spacing: 4) {
                    if player.autoIntroOffsetSeconds >= 1.0 {
                        Text("MV 인트로 \(Int(player.autoIntroOffsetSeconds.rounded()))초 자동 보정 적용됨")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.36, green: 0.86, blue: 0.58))
                    }
                    HStack(spacing: 6) {
                        syncButton("-0.5s") { player.adjustLyricsOffset(by: -0.5) }
                        syncButton("-0.1s") { player.adjustLyricsOffset(by: -0.1) }

                        Button {
                            KlangHaptics.medium()
                            player.resetLyricsOffset()
                        } label: {
                            Text(abs(player.lyricsOffsetSeconds) < 0.01 ? "0.0s" : String(format: "%+.1fs", player.lyricsOffsetSeconds))
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(abs(player.lyricsOffsetSeconds) < 0.01 ? .white : KlangTheme.accent)
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(Capsule().fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)

                        syncButton("+0.1s") { player.adjustLyricsOffset(by: 0.1) }
                        syncButton("+0.5s") { player.adjustLyricsOffset(by: 0.5) }
                    }
                    .padding(6)
                    .background(
                        Capsule()
                            .fill(KlangTheme.surface.opacity(0.92))
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                    )
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Clean 1-Row Lyrics Utility Bar: [번역] · [싱크] · [가사 선택] + Play/Pause
            HStack(spacing: 7) {
                if let lyr = player.selectedLyrics, lyr.needsKoreanTranslation {
                    Button {
                        KlangHaptics.light()
                        player.toggleLyricsTranslation()
                    } label: {
                        HStack(spacing: 4) {
                            if player.isTranslatingLyrics {
                                ProgressView().scaleEffect(0.6).tint(.white)
                            }
                            Text("번역")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(player.showLyricsTranslation ? .white : KlangTheme.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(player.showLyricsTranslation ? KlangTheme.accent.opacity(0.85) : Color.white.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)
                }

                if player.selectedLyrics?.isSynced == true {
                    let hasOffset = abs(player.lyricsOffsetSeconds) >= 0.05
                    Button {
                        KlangHaptics.selection()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            showSyncAdjuster.toggle()
                        }
                    } label: {
                        Text(hasOffset ? String(format: "싱크 %+.1fs", player.lyricsOffsetSeconds) : "싱크")
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle((showSyncAdjuster || hasOffset) ? .white : KlangTheme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill((showSyncAdjuster || hasOffset) ? KlangTheme.accent.opacity(0.85) : Color.white.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    KlangHaptics.light()
                    showLyricsPicker = true
                } label: {
                    HStack(spacing: 4) {
                        Text("가사 선택")
                            .font(.system(size: 12, weight: .bold))
                        if player.lyricCandidates.count > 1 {
                            Text("\(player.lyricCandidates.count)")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.white.opacity(0.18)))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)

                if let lyr = player.selectedLyrics, !lyr.isEmpty {
                    Button {
                        KlangHaptics.light()
                        showLyricShare = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 6)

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
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private func syncButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            KlangHaptics.selection()
            action()
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Mode 2: Interactive Up Next Queue (Swipe Delete + Drag Reorder + Clear!)

    private var queueModeLayout: some View {
        VStack(spacing: 0) {
            if let track = player.currentTrack {
                HStack(spacing: 10) {
                    ArtworkImage(url: track.highResArtworkURL, size: 40, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("다음 재생 목록")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                        Text("\(player.queue.count)곡 · 스와이프 삭제 · 길게 눌러 순서 변경")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if player.queue.count > 1 {
                        Button("비우기") {
                            KlangHaptics.light()
                            player.clearUpcomingQueue()
                            ToastManager.shared.show("다음 재생 목록을 비웠습니다", icon: "trash")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)
            }

            ScrollViewReader { queueProxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.element.videoId) { idx, track in
                        TrackRow(
                            track: track,
                            isCurrent: idx == player.currentIndex,
                            isPlaying: player.isPlaying,
                            isLiked: library.isLiked(track),
                            playlists: library.playlists,
                            showDivider: idx < player.queue.count - 1,
                            enableQuickSwipe: false,
                            onTap: { player.playAt(index: idx) },
                            onPlayNext: { player.playNext(track) },
                            onAddToQueue: { player.appendToQueue(track) },
                            onToggleLike: { library.toggleLike(track) },
                            onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                            onMore: { actionTrack = track }
                        )
                        .id(idx)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                    .onDelete { offsets in
                        for idx in offsets.sorted(by: >) {
                            player.removeFromQueue(at: idx)
                        }
                    }
                    .onMove { source, destination in
                        player.moveQueueItems(from: source, to: destination)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear {
                    if player.currentIndex >= 0 && player.currentIndex < player.queue.count {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            queueProxy.scrollTo(player.currentIndex, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            if let track = player.currentTrack {
                let isSaved = offline.isDownloaded(track.videoId)
                Button {
                    if isSaved {
                        offline.delete(videoId: track.videoId)
                        ToastManager.shared.show("오프라인 저장 파일을 삭제했습니다", icon: "trash")
                    } else {
                        offline.download(track)
                        ToastManager.shared.show("오프라인 저장을 시작합니다", icon: "arrow.down.circle.fill")
                    }
                } label: {
                    Label(isSaved ? "오프라인 저장 삭제" : "오프라인 저장", systemImage: isSaved ? "trash" : "arrow.down.circle")
                }

                if !library.playlists.isEmpty {
                    Menu {
                        ForEach(library.playlists) { pl in
                            Button(pl.name) {
                                library.addTrack(track, toPlaylist: pl.id)
                                ToastManager.shared.show("'\(pl.name)'에 추가했습니다", icon: "checkmark.circle.fill")
                            }
                        }
                    } label: {
                        Label("플레이리스트에 담기", systemImage: "plus.rectangle.on.folder")
                    }
                }
            }

            Button {
                showLyricsPicker = true
            } label: {
                Label("가사 선택 · 검색", systemImage: "quote.bubble")
            }

            Menu {
                ForEach(speedChoices, id: \.self) { rate in
                    Button {
                        player.setPlaybackRate(rate)
                        ToastManager.shared.show("재생 속도 \(String(format: "%.2gx", rate))", icon: "gauge.with.needle")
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
                    Button("\(mins)분 후 종료") {
                        player.setSleepTimer(minutes: mins)
                        ToastManager.shared.show("\(mins)분 후 재생을 종료합니다", icon: "moon.zzz")
                    }
                }
                Button("이 곡 끝나면 종료") {
                    player.setSleepAtEndOfTrack()
                    ToastManager.shared.show("이 곡이 끝나면 재생을 종료합니다", icon: "moon.zzz")
                }
                if player.sleepTimerBadgeText != nil {
                    Divider()
                    Button("타이머 끄기", role: .destructive) {
                        player.cancelSleepTimer()
                        ToastManager.shared.show("수면 타이머를 껐습니다", icon: "moon.zzz")
                    }
                }
            } label: {
                Label("수면 타이머", systemImage: "moon.zzz")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
    }

    /// Renders Apple Music style syllable-by-syllable karaoke illumination without layout reflow.
    private func syllableKaraokeText(line: LyricLine, time: Double, fontSize: CGFloat) -> AttributedString {
        var result = AttributedString()
        let baseFont = Font.system(size: fontSize, weight: .heavy)
        for word in line.words {
            var seg = AttributedString(word.text)
            seg.font = baseFont
            if time >= word.endSeconds {
                seg.foregroundColor = Color.white
            } else if time >= word.timeSeconds {
                let progress = min(1.0, max(0.0, (time - word.timeSeconds) / max(0.05, word.durationSeconds)))
                seg.foregroundColor = Color.white.opacity(0.52 + 0.48 * progress)
            } else {
                seg.foregroundColor = Color.white.opacity(0.36)
            }
            result.append(seg)
        }
        return result
    }

    private func pauseLyricsAutoScrollTemporarily() {
        autoScrollResumeTask?.cancel()
        if !userPausedAutoScroll {
            withAnimation(.easeOut(duration: 0.18)) {
                userPausedAutoScroll = true
            }
        }
        autoScrollResumeTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                userPausedAutoScroll = false
            }
        }
    }

    private func resumeLyricsAutoScroll() {
        autoScrollResumeTask?.cancel()
        autoScrollResumeTask = nil
        if userPausedAutoScroll {
            withAnimation(.easeOut(duration: 0.18)) {
                userPausedAutoScroll = false
            }
        }
    }

    private func activeLyricIndex(lines: [LyricLine], time: Double) -> Int? {
        var found: Int?
        for (idx, line) in lines.enumerated() {
            if line.timeSeconds <= time + 0.12 {
                found = idx
            } else {
                break
            }
        }
        return found
    }
}
