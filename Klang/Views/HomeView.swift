import SwiftUI

struct HomeView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let onOpenEQ: () -> Void

    @State private var chartTracks: [Track] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header Hero
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(KlangTheme.timeGreeting)
                                .font(.system(size: 24, weight: .heavy))
                                .foregroundStyle(KlangTheme.textPrimary)
                            Text("Klang Studio DSP · 64-bit Sound Engine")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(KlangTheme.textSecondary)
                        }
                        Spacer()
                        Button(action: onOpenEQ) {
                            HStack(spacing: 5) {
                                Image(systemName: "slider.vertical.3")
                                    .font(.system(size: 12, weight: .bold))
                                Text(player.dsp.activePresetLabel)
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(player.dsp.enabled ? KlangTheme.accent : KlangTheme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(player.dsp.enabled ? KlangTheme.accent.opacity(0.16) : KlangTheme.surfaceLight)
                                    .overlay(
                                        Capsule().stroke(
                                            player.dsp.enabled ? KlangTheme.accent.opacity(0.45) : KlangTheme.hairline,
                                            lineWidth: 1
                                        )
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    // Recently Played Horizontal Shelf
                    if !library.recentTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("최근 감상한 곡")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(KlangTheme.textPrimary)
                                .padding(.horizontal, 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(library.recentTracks.prefix(12)) { track in
                                        Button {
                                            player.play(track: track, inList: library.recentTracks)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                ArtworkImage(url: track.highResArtworkURL, size: 124, cornerRadius: 12)
                                                Text(track.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(KlangTheme.textPrimary)
                                                    .lineLimit(1)
                                                Text(track.artist)
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundStyle(KlangTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 124)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    // Korea Top Charts / Quick Picks
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("인기 차트 · 추천 선곡")
                                .font(.system(size: 18, weight: .bold))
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
                                ProgressView("차트를 불러오는 중...")
                                    .tint(KlangTheme.accent)
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .padding(.vertical, 44)
                                Spacer()
                            }
                        } else if let err = loadError, chartTracks.isEmpty {
                            VStack(spacing: 10) {
                                Text(err)
                                    .font(.system(size: 13))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                Button("다시 불러오기") {
                                    Task { await loadCharts(force: true) }
                                }
                                .buttonStyle(.bordered)
                                .tint(KlangTheme.accent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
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
                await loadCharts(force: true)
            }
            .task {
                await loadCharts(force: false)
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
            }
        }
    }

    private func loadCharts(force: Bool) async {
        if !force && !chartTracks.isEmpty { return }
        isLoading = true
        loadError = nil
        do {
            let tracks = try await InnertubeService.shared.fetchKoreaCharts()
            chartTracks = tracks
        } catch {
            loadError = "네트워크 연결을 확인해 주세요."
        }
        isLoading = false
    }
}
