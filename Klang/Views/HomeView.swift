import SwiftUI

struct HomeView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let onOpenEQ: () -> Void

    @ObservedObject private var auth = KeychainAuthStore.shared
    @State private var selectedMood: HomeMood = .top100
    @State private var chartTracks: [Track] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var showLoginSheet: Bool = false
    @State private var actionTrack: Track?

    private var quickResumeTracks: [Track] {
        if !library.recentTracks.isEmpty {
            return Array(library.recentTracks.prefix(4))
        }
        return Array(chartTracks.prefix(4))
    }

    private var sectionTitle: String {
        switch selectedMood {
        case .top100: return "한국 인기 TOP 100"
        default: return "\(selectedMood.rawValue) 추천"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(KlangTheme.timeGreeting)
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.top, 6)

                    // 2x2 Quick-Resume Tiles (175pt + 12pt + 175pt = 362pt exact on iPhone 17 Pro 402pt!)
                    if !quickResumeTracks.isEmpty {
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
                            }
                        }
                        .padding(.horizontal, 20)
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
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(KlangTheme.accent)
                                    .padding(.vertical, 52)
                                Spacer()
                            }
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
                    HStack(spacing: 10) {
                        Button {
                            KlangHaptics.light()
                            onOpenEQ()
                        } label: {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(KlangTheme.surfaceLight))
                        }
                        .buttonStyle(.plain)

                        AccountAvatarButton(
                            isSignedIn: auth.isSignedIn,
                            isSyncing: library.isSyncingAccount,
                            onSignIn: { showLoginSheet = true },
                            onSync: {
                                Task {
                                    await library.syncAccountLibrary()
                                    await loadFeed(mood: selectedMood, force: true)
                                }
                            },
                            onSignOut: {
                                auth.signOut()
                                library.clearAccountCache()
                                Task { await loadFeed(mood: selectedMood, force: true) }
                            }
                        )
                    }
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                GoogleSignInSheet {
                    Task {
                        await loadFeed(mood: selectedMood, force: true)
                        await library.syncAccountLibrary()
                    }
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
        isLoading = true
        loadError = nil
        if mood != selectedMood { return }
        do {
            let tracks = try await InnertubeService.shared.fetchMoodFeed(mood, force: force)
            guard mood == selectedMood else { return }
            chartTracks = tracks
            let topIds = tracks.prefix(2).map(\.videoId)
            Task.detached(priority: .utility) {
                await StreamResolver.shared.prefetch(videoIds: Array(topIds))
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
