import SwiftUI

struct HomeView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let reselectTrigger: Int
    let onOpenSettings: () -> Void

    @ObservedObject private var auth = KeychainAuthStore.shared
    @ObservedObject private var offline = OfflineDownloadManager.shared
    @State private var selectedMood: HomeMood = .top100
    @State private var chartTracks: [Track] = InnertubeService.loadDiskSnapshot(for: .top100)
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var actionTrack: Track?

    private var quickResumeTracks: [Track] {
        let base = !library.recentTracks.isEmpty ? library.recentTracks : chartTracks
        if library.recentTracks.count <= 2 && !library.recentTracks.isEmpty {
            return Array(base.prefix(2))
        }
        return Array(base.prefix(4))
    }

    private var sectionTitle: String {
        switch selectedMood {
        case .top100: return "한국 인기 TOP 100"
        case .newReleases: return "최신 발매 신곡"
        default: return "\(selectedMood.rawValue) 추천"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Color.clear.frame(height: 0).id("home_top")

                        // Compact 1-Line Greeting + 1-Tap Liked / Offline Quick Buttons (keeps TOP 100 #1-#4 above the fold!)
                        HStack(alignment: .center, spacing: 8) {
                            Text(KlangTheme.timeGreeting)
                                .font(.system(size: 23, weight: .heavy))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)

                            Spacer(minLength: 4)

                            if !library.allLikedTracks.isEmpty {
                                Button {
                                    KlangHaptics.medium()
                                    player.playShuffled(library.allLikedTracks)
                                    ToastManager.shared.show("좋아요한 곡을 셔플 재생합니다", icon: "heart.fill")
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "heart.fill")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(KlangTheme.accent)
                                        Text("셔플")
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule()
                                            .fill(KlangTheme.surfaceLight)
                                            .overlay(Capsule().stroke(KlangTheme.hairline, lineWidth: 0.7))
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            if !offline.downloadedTracks.isEmpty {
                                Button {
                                    KlangHaptics.medium()
                                    player.playShuffled(offline.downloadedTracks)
                                    ToastManager.shared.show("오프라인 저장 곡을 재생합니다", icon: "arrow.down.circle.fill")
                                } label: {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color(red: 0.36, green: 0.86, blue: 0.58))
                                        .frame(width: 28, height: 28)
                                        .background(
                                            Circle()
                                                .fill(KlangTheme.surfaceLight)
                                                .overlay(Circle().stroke(KlangTheme.hairline, lineWidth: 0.7))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 2)

                        // 2x2 Quick-Resume Tiles + Recent 80-Track Full History Link
                        if !quickResumeTracks.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                if !library.recentTracks.isEmpty {
                                    HStack {
                                        Text("최근 재생")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(KlangTheme.textSecondary)
                                        Spacer()
                                        NavigationLink {
                                            RecentHistoryView(player: player, library: library)
                                        } label: {
                                            HStack(spacing: 3) {
                                                Text("전체 보기")
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 10, weight: .bold))
                                            }
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(KlangTheme.textMuted)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 20)
                                }

                                LazyVGrid(
                                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                    spacing: 10
                                ) {
                                    ForEach(quickResumeTracks) { track in
                                        let isActive = player.currentTrack?.videoId == track.videoId
                                        Button {
                                            KlangHaptics.light()
                                            let sourceList = library.recentTracks.isEmpty ? chartTracks : library.recentTracks
                                            player.play(track: track, inList: sourceList)
                                        } label: {
                                            HStack(spacing: 10) {
                                                ArtworkImage(url: track.highResArtworkURL, size: 46, cornerRadius: 8)
                                                Text(track.title)
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(isActive ? KlangTheme.accent : .white)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                Spacer(minLength: 2)
                                            }
                                            .padding(6)
                                            .frame(height: 58)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(KlangTheme.surface)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .stroke(isActive ? KlangTheme.accent.opacity(0.45) : KlangTheme.hairline, lineWidth: 0.8)
                                                    )
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button {
                                                actionTrack = track
                                            } label: {
                                                Label("곡 옵션 열기", systemImage: "ellipsis.circle")
                                            }
                                            Button {
                                                player.playNext(track)
                                                ToastManager.shared.show("바로 다음에 재생됩니다", icon: "text.insert")
                                            } label: {
                                                Label("바로 다음에 재생", systemImage: "text.insert")
                                            }
                                            Button {
                                                library.toggleLike(track)
                                            } label: {
                                                Label(library.isLiked(track) ? "좋아요 취소" : "좋아요", systemImage: library.isLiked(track) ? "heart.slash" : "heart")
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }

                        // FLO-Inspired Situation & Mood Filter Strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(HomeMood.allCases) { mood in
                                    let active = selectedMood == mood
                                    Button {
                                        guard selectedMood != mood else { return }
                                        KlangHaptics.selection()
                                        selectedMood = mood
                                        Task { await loadFeed(mood: mood, force: false) }
                                    } label: {
                                        Text(mood.rawValue)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(active ? KlangTheme.canvas : KlangTheme.textPrimary)
                                            .padding(.horizontal, 15)
                                            .padding(.vertical, 8)
                                            .background(
                                                Capsule()
                                                    .fill(active ? Color.white : KlangTheme.surface)
                                                    .overlay(
                                                        Capsule()
                                                            .stroke(active ? Color.clear : KlangTheme.hairline, lineWidth: 0.8)
                                                    )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }

                        // TOP 100 Chart / Mood Recommendation List
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(sectionTitle)
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white)
                                Spacer()
                                if !chartTracks.isEmpty {
                                    Button {
                                        KlangHaptics.light()
                                        player.play(track: chartTracks[0], inList: chartTracks)
                                    } label: {
                                        Text("모두 재생")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(KlangTheme.textPrimary)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 6)
                                            .background(
                                                Capsule()
                                                    .fill(KlangTheme.surfaceLight)
                                                    .overlay(Capsule().stroke(KlangTheme.hairline, lineWidth: 0.7))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 4)

                            if isLoading && chartTracks.isEmpty {
                                TrackRowSkeletonList(count: 6)
                            } else if let err = loadError, chartTracks.isEmpty {
                                VStack(spacing: 12) {
                                    Text(err)
                                        .font(.system(size: 13))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                    Button("다시 시도") {
                                        Task { await loadFeed(mood: selectedMood, force: true) }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(KlangTheme.accent)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 44)
                            } else {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(chartTracks.enumerated()), id: \.element.videoId) { idx, track in
                                        TrackRow(
                                            track: track,
                                            isCurrent: player.currentTrack?.videoId == track.videoId,
                                            isPlaying: player.isPlaying,
                                            isLiked: library.isLiked(track),
                                            rank: selectedMood == .top100 ? (idx + 1) : nil,
                                            playlists: library.playlists,
                                            showDivider: idx < chartTracks.count - 1,
                                            onTap: { player.play(track: track, inList: chartTracks) },
                                            onPlayNext: { player.playNext(track) },
                                            onAddToQueue: { player.appendToQueue(track) },
                                            onToggleLike: { library.toggleLike(track) },
                                            onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                                            onMore: { actionTrack = track }
                                        )
                                    }
                                }
                            }
                        }

                        Spacer(minLength: 16)
                    }
                }
                .onChange(of: reselectTrigger) { _ in
                    withAnimation(.easeOut(duration: 0.28)) {
                        scrollProxy.scrollTo("home_top", anchor: .top)
                    }
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .refreshable {
                await loadFeed(mood: selectedMood, force: true)
                if auth.isSignedIn {
                    await library.syncAccountLibrary()
                }
            }
            .task {
                await loadFeed(mood: selectedMood, force: false)
                if auth.isSignedIn && library.accountLikedTracks.isEmpty {
                    await library.syncAccountLibrary()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform")
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(KlangTheme.accent)
                        Text("Klang")
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsAvatarButton(
                        isSignedIn: auth.isSignedIn,
                        isSyncing: library.isSyncingAccount,
                        action: onOpenSettings
                    )
                }
            }
            .sheet(item: $actionTrack) { track in
                TrackActionSheet(track: track, player: player, library: library)
                    .presentationDetents([.fraction(0.56), .medium])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func loadFeed(mood: HomeMood, force: Bool) async {
        // Stale-While-Revalidate: show cached disk snapshot in 0.0ms immediately while refreshing!
        if !force {
            let snap = InnertubeService.loadDiskSnapshot(for: mood)
            if !snap.isEmpty {
                chartTracks = snap
            }
        }
        isLoading = chartTracks.isEmpty
        loadError = nil
        if mood != selectedMood { return }
        do {
            let tracks = try await InnertubeService.shared.fetchMoodFeed(mood, force: force)
            guard mood == selectedMood else { return }
            chartTracks = tracks
            // Aggressively prefetch top 4 tracks (plus quick-resume) so tapping plays near-instantly!
            let prefetchIds = Array(tracks.prefix(4).map(\.videoId))
            Task.detached(priority: .utility) {
                await StreamResolver.shared.prefetch(videoIds: prefetchIds, limit: 4)
            }
        } catch {
            if mood == selectedMood && chartTracks.isEmpty {
                loadError = "차트를 불러오지 못했습니다. 아래로 당겨 새로고침해 주세요."
            }
        }
        if mood == selectedMood {
            isLoading = false
        }
    }
}

/// Full 80-track Recent Play History view accessible from HomeView.
struct RecentHistoryView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var actionTrack: Track?
    @State private var showClearAlert: Bool = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if library.recentTracks.isEmpty {
                    Text("최근 재생한 곡이 없습니다.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .padding(.top, 90)
                } else {
                    HStack(spacing: 10) {
                        Button {
                            KlangHaptics.medium()
                            player.play(track: library.recentTracks[0], inList: library.recentTracks)
                        } label: {
                            Label("전체 재생", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Capsule().fill(KlangTheme.accent))
                        }
                        .buttonStyle(.plain)

                        Button {
                            KlangHaptics.light()
                            player.playShuffled(library.recentTracks)
                        } label: {
                            Label("셔플", systemImage: "shuffle")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(
                                    Capsule()
                                        .fill(KlangTheme.surfaceLight)
                                        .overlay(Capsule().stroke(KlangTheme.hairline, lineWidth: 0.8))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)

                    LazyVStack(spacing: 0) {
                        ForEach(Array(library.recentTracks.enumerated()), id: \.element.videoId) { idx, track in
                            TrackRow(
                                track: track,
                                isCurrent: player.currentTrack?.videoId == track.videoId,
                                isPlaying: player.isPlaying,
                                isLiked: library.isLiked(track),
                                playlists: library.playlists,
                                showDivider: idx < library.recentTracks.count - 1,
                                onTap: { player.play(track: track, inList: library.recentTracks) },
                                onPlayNext: { player.playNext(track) },
                                onAddToQueue: { player.appendToQueue(track) },
                                onToggleLike: { library.toggleLike(track) },
                                onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                                onMore: { actionTrack = track }
                            )
                        }
                    }
                }
                Spacer(minLength: 20)
            }
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .navigationTitle("최근 재생 (\(library.recentTracks.count))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !library.recentTracks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("비우기") { showClearAlert = true }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
        }
        .alert("최근 재생 기록 비우기", isPresented: $showClearAlert) {
            Button("취소", role: .cancel) {}
            Button("모두 삭제", role: .destructive) {
                library.clearRecentTracks()
                ToastManager.shared.show("최근 재생 기록을 비웠습니다", icon: "trash")
            }
        } message: {
            Text("저장된 최근 재생 기록 \(library.recentTracks.count)건을 모두 삭제합니다.")
        }
        .sheet(item: $actionTrack) { track in
            TrackActionSheet(track: track, player: player, library: library)
                .presentationDetents([.fraction(0.60), .medium])
                .presentationDragIndicator(.visible)
        }
    }
}
