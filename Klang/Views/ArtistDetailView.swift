import SwiftUI

/// Rich Artist Page (Hero blurred backdrop, Top Songs, Horizontal Albums/Singles shelf -> AlbumDetailView).
struct ArtistDetailView: View {
    let artistName: String
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    var showsCloseButton: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var pageData: ArtistPageData?
    @State private var isLoading: Bool = true
    @State private var actionTrack: Track?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if isLoading && pageData == nil {
                    VStack(spacing: 18) {
                        Circle()
                            .fill(KlangTheme.surfaceLight)
                            .frame(width: 152, height: 152)
                            .padding(.top, 24)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(KlangTheme.surfaceLight)
                            .frame(width: 140, height: 20)
                        TrackRowSkeletonList(count: 6)
                            .padding(.top, 10)
                    }
                    .frame(maxWidth: .infinity)
                } else if let data = pageData {
                    // Hero Artist Header
                    VStack(spacing: 14) {
                        ArtworkImage(url: data.artworkURL, size: 152, cornerRadius: 76)
                            .shadow(color: .black.opacity(0.55), radius: 22, y: 10)

                        VStack(spacing: 4) {
                            Text(data.name)
                                .font(.system(size: 24, weight: .heavy))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            Text(data.subtitle)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(KlangTheme.textSecondary)
                        }
                        .padding(.horizontal, 24)

                        if !data.topSongs.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    KlangHaptics.medium()
                                    player.isShuffled = false
                                    player.play(track: data.topSongs[0], inList: data.topSongs)
                                } label: {
                                    Label("인기곡 재생", systemImage: "play.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                        .background(Capsule().fill(KlangTheme.accent))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    KlangHaptics.light()
                                    player.playShuffled(data.topSongs)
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
                            .padding(.top, 4)
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                    .background {
                        GeometryReader { geo in
                            ZStack {
                                if let artURL = data.artworkURL {
                                    ArtworkImage(url: artURL, size: max(geo.size.width, geo.size.height), cornerRadius: 0)
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .blur(radius: 56)
                                        .opacity(0.32)
                                        .clipped()
                                }
                                LinearGradient(
                                    colors: [KlangTheme.canvas.opacity(0.15), KlangTheme.canvas.opacity(0.86), KlangTheme.canvas],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        }
                    }

                    // Albums & Singles Shelf
                    if !data.albums.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("앨범 · 싱글")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 12) {
                                    ForEach(data.albums) { album in
                                        NavigationLink {
                                            AlbumDetailView(album: album, artistName: data.name, player: player, library: library)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                ArtworkImage(url: album.artworkURL, size: 132, cornerRadius: 14)
                                                Text(album.title)
                                                    .font(.system(size: 13.5, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                if !album.year.isEmpty {
                                                    Text(album.year)
                                                        .font(.system(size: 11.5, weight: .medium))
                                                        .foregroundStyle(KlangTheme.textSecondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .frame(width: 132, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                    }

                    // Top Songs Section
                    if !data.topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("인기곡")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.bottom, 2)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(data.topSongs.enumerated()), id: \.element.videoId) { idx, track in
                                    TrackRow(
                                        track: track,
                                        isCurrent: player.currentTrack?.videoId == track.videoId,
                                        isPlaying: player.isPlaying,
                                        isLiked: library.isLiked(track),
                                        playlists: library.playlists,
                                        showDivider: idx < data.topSongs.count - 1,
                                        onTap: { player.play(track: track, inList: data.topSongs) },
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
                }
                Spacer(minLength: 24)
            }
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .navigationTitle(pageData?.name ?? artistName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("닫기") { dismiss() }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(KlangTheme.accent)
                }
            }
        }
        .task {
            isLoading = true
            let loaded = await InnertubeService.shared.fetchArtistPage(artistName: artistName)
            pageData = loaded
            isLoading = false
            let topIds = Array(loaded.topSongs.prefix(3).map(\.videoId))
            if !topIds.isEmpty {
                Task.detached(priority: .utility) {
                    await StreamResolver.shared.prefetch(videoIds: topIds, limit: 3)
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

struct AlbumDetailView: View {
    let album: AlbumSummary
    let artistName: String
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    @ObservedObject private var offline = OfflineDownloadManager.shared

    @State private var tracks: [Track] = []
    @State private var isLoading: Bool = true
    @State private var actionTrack: Track?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 14) {
                    ArtworkImage(url: album.artworkURL, size: 180, cornerRadius: 18)
                        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)

                    VStack(spacing: 4) {
                        Text(album.title)
                            .font(.system(size: 21, weight: .heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(album.year.isEmpty ? artistName : "\(artistName) · \(album.year)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
                    }
                    .padding(.horizontal, 24)

                    if !tracks.isEmpty {
                        HStack(spacing: 10) {
                            Button {
                                KlangHaptics.medium()
                                player.isShuffled = false
                                player.play(track: tracks[0], inList: tracks)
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
                                player.playShuffled(tracks)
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

                            Button {
                                KlangHaptics.light()
                                let added = offline.downloadAll(tracks)
                                if added > 0 {
                                    ToastManager.shared.show("\(added)곡 오프라인 저장을 시작합니다", icon: "arrow.down.circle.fill")
                                } else {
                                    ToastManager.shared.show("이미 모든 곡이 저장되어 있습니다", icon: "checkmark.circle.fill")
                                }
                            } label: {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(
                                        Circle()
                                            .fill(KlangTheme.surfaceLight)
                                            .overlay(Circle().stroke(KlangTheme.hairline, lineWidth: 0.8))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 4)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity)

                if isLoading {
                    ProgressView()
                        .tint(KlangTheme.accent)
                        .padding(.top, 50)
                } else if tracks.isEmpty {
                    Text("앨범 수록곡을 불러오지 못했습니다.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .padding(.top, 50)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.videoId) { idx, track in
                            TrackRow(
                                track: track,
                                isCurrent: player.currentTrack?.videoId == track.videoId,
                                isPlaying: player.isPlaying,
                                isLiked: library.isLiked(track),
                                rank: idx + 1,
                                playlists: library.playlists,
                                showDivider: idx < tracks.count - 1,
                                onTap: { player.play(track: track, inList: tracks) },
                                onPlayNext: { player.playNext(track) },
                                onAddToQueue: { player.appendToQueue(track) },
                                onToggleLike: { library.toggleLike(track) },
                                onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                                onMore: { actionTrack = track }
                            )
                        }
                    }
                }

                Spacer(minLength: 24)
            }
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            tracks = (try? await InnertubeService.shared.fetchAlbumTracks(
                browseId: album.browseId,
                fallbackArtist: artistName,
                fallbackAlbum: album.title,
                fallbackThumbnail: album.thumbnailURL
            )) ?? []
            isLoading = false
        }
        .sheet(item: $actionTrack) { track in
            TrackActionSheet(track: track, player: player, library: library)
                .presentationDetents([.fraction(0.56), .medium])
                .presentationDragIndicator(.visible)
        }
    }
}
