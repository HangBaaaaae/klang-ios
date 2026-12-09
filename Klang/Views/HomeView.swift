import SwiftUI

struct HomeView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let onOpenEQ: () -> Void

    @ObservedObject private var auth = KeychainAuthStore.shared
    @State private var chartTracks: [Track] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var showLoginSheet: Bool = false

    private var quickResumeTracks: [Track] {
        if !library.recentTracks.isEmpty {
            return Array(library.recentTracks.prefix(4))
        }
        return Array(chartTracks.prefix(4))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Clean Greeting
                    Text(KlangTheme.timeGreeting)
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                    // 2x2 Compact Quick-Resume Glass Tiles (Spotify/Klang Calm Obsidian style)
                    if !quickResumeTracks.isEmpty {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(quickResumeTracks) { track in
                                let isActive = player.currentTrack?.videoId == track.videoId
                                Button {
                                    let sourceList = library.recentTracks.isEmpty ? chartTracks : library.recentTracks
                                    player.play(track: track, inList: sourceList)
                                } label: {
                                    HStack(spacing: 10) {
                                        ArtworkImage(url: track.highResArtworkURL, size: 48, cornerRadius: 8)
                                        Text(track.title)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(isActive ? KlangTheme.accent : .white)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 2)
                                    }
                                    .padding(6)
                                    .frame(height: 60)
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
                        .padding(.horizontal, 16)
                    }

                    // Popular Charts / Personalized Picks (Borderless Rhythm)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(auth.isSignedIn ? "맞춤 추천" : "인기 차트")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                            Spacer()
                            if !chartTracks.isEmpty {
                                Button {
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
                        .padding(.horizontal, 16)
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
                                    Task { await loadFeed(force: true) }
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
                                        showDivider: idx < chartTracks.count - 1,
                                        onTap: { player.play(track: track, inList: chartTracks) },
                                        onPlayNext: { player.playNext(track) },
                                        onAddToQueue: { player.appendToQueue(track) },
                                        onToggleLike: { library.toggleLike(track) }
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
                await loadFeed(force: true)
                if auth.isSignedIn {
                    await library.syncAccountLibrary()
                }
            }
            .task {
                await loadFeed(force: false)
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
                            .font(.system(size: 19, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AccountAvatarButton(
                        isSignedIn: auth.isSignedIn,
                        isSyncing: library.isSyncingAccount,
                        onSignIn: { showLoginSheet = true },
                        onSync: {
                            Task {
                                await library.syncAccountLibrary()
                                await loadFeed(force: true)
                            }
                        },
                        onSignOut: {
                            auth.signOut()
                            library.clearAccountCache()
                            Task { await loadFeed(force: true) }
                        }
                    )
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                GoogleSignInSheet {
                    Task {
                        await loadFeed(force: true)
                        await library.syncAccountLibrary()
                    }
                }
            }
        }
    }

    private func loadFeed(force: Bool) async {
        if !force && !chartTracks.isEmpty { return }
        isLoading = true
        loadError = nil
        do {
            chartTracks = try await InnertubeService.shared.fetchHomePicks()
        } catch {
            loadError = "차트를 불러오지 못했습니다. 아래로 당겨 새로고침해 주세요."
        }
        isLoading = false
    }
}
