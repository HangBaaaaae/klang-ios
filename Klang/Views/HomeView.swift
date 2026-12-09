import SwiftUI

struct HomeView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let onOpenEQ: () -> Void

    @ObservedObject private var auth = KeychainAuthStore.shared
    @State private var chartTracks: [Track] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(KlangTheme.timeGreeting)
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(KlangTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    // Recently Played Horizontal Shelf
                    if !library.recentTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("최근 감상")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(KlangTheme.textPrimary)
                                .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(library.recentTracks.prefix(12)) { track in
                                        Button {
                                            player.play(track: track, inList: library.recentTracks)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 5) {
                                                ArtworkImage(url: track.highResArtworkURL, size: 120, cornerRadius: 12)
                                                Text(track.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(KlangTheme.textPrimary)
                                                    .lineLimit(1)
                                                Text(track.artist)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(KlangTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 120)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    // Korea Top 100 / Personalized Picks
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(auth.isSignedIn ? "맞춤 추천" : "인기 차트")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(KlangTheme.textPrimary)
                            Spacer()
                            if !chartTracks.isEmpty {
                                Button {
                                    player.play(track: chartTracks[0], inList: chartTracks)
                                } label: {
                                    Text("모두 재생")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(KlangTheme.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(KlangTheme.surfaceLight))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)

                        if isLoading && chartTracks.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(KlangTheme.accent)
                                    .padding(.vertical, 48)
                                Spacer()
                            }
                        } else if let err = loadError, chartTracks.isEmpty {
                            VStack(spacing: 10) {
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
                            .padding(.vertical, 40)
                        } else {
                            LazyVStack(spacing: 2) {
                                ForEach(chartTracks) { track in
                                    TrackRow(
                                        track: track,
                                        isCurrent: player.currentTrack?.videoId == track.videoId,
                                        isPlaying: player.isPlaying,
                                        isLiked: library.isLiked(track),
                                        onTap: { player.play(track: track, inList: chartTracks) },
                                        onPlayNext: { player.playNext(track) },
                                        onAddToQueue: { player.appendToQueue(track) },
                                        onToggleLike: { library.toggleLike(track) }
                                    )
                                }
                            }
                        }
                    }

                    Spacer(minLength: 96)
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
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(KlangTheme.accent)
                        Text("Klang")
                            .font(.system(size: 19, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenEQ) {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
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
