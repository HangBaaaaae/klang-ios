import SwiftUI

struct SearchView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore

    @State private var query: String = ""
    @State private var suggestions: [String] = []
    @State private var results: [Track] = []
    @State private var isSearching: Bool = false
    @State private var errorMsg: String?
    @State private var suggestTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)

                    TextField("곡, 아티스트, 앨범 검색", text: $query)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onSubmit {
                            Task { await runSearch(query) }
                        }
                        .onChange(of: query) { newVal in
                            suggestTask?.cancel()
                            let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                suggestions = []
                                return
                            }
                            suggestTask = Task {
                                try? await Task.sleep(nanoseconds: 250_000_000)
                                guard !Task.isCancelled else { return }
                                let s = await InnertubeService.shared.searchSuggestions(query: trimmed)
                                guard !Task.isCancelled else { return }
                                suggestions = s
                            }
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            suggestions = []
                            results = []
                            errorMsg = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(KlangTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(KlangTheme.surfaceLight)
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !suggestions.isEmpty && results.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(suggestions, id: \.self) { item in
                                    Button {
                                        query = item
                                        Task { await runSearch(item) }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "magnifyingglass")
                                                .font(.system(size: 13))
                                                .foregroundStyle(KlangTheme.textMuted)
                                            Text(item)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(KlangTheme.textPrimary)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 12)
                                    }
                                    .buttonStyle(.plain)
                                    Divider().background(KlangTheme.hairline).padding(.leading, 42)
                                }
                            }
                        }

                        if isSearching {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .tint(KlangTheme.accent)
                                    .padding(.top, 60)
                                Spacer()
                            }
                        } else if let err = errorMsg {
                            Text(err)
                                .font(.system(size: 14))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        } else if !results.isEmpty {
                            LazyVStack(spacing: 2) {
                                ForEach(results) { track in
                                    TrackRow(
                                        track: track,
                                        isCurrent: player.currentTrack?.videoId == track.videoId,
                                        isPlaying: player.isPlaying,
                                        isLiked: library.isLiked(track),
                                        onTap: { player.play(track: track, inList: results) },
                                        onPlayNext: { player.playNext(track) },
                                        onAddToQueue: { player.appendToQueue(track) },
                                        onToggleLike: { library.toggleLike(track) }
                                    )
                                }
                            }
                        } else if query.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 30))
                                    .foregroundStyle(KlangTheme.textMuted)
                                Text("듣고 싶은 곡이나 아티스트를 검색하세요")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(KlangTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 90)
                        }

                        Spacer(minLength: 96)
                    }
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("검색")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func runSearch(_ term: String) async {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        errorMsg = nil
        suggestions = []
        do {
            let found = try await InnertubeService.shared.searchSongs(query: trimmed)
            results = found
            if found.isEmpty {
                errorMsg = "검색 결과가 없습니다."
            }
        } catch {
            errorMsg = "검색 중 오류가 발생했습니다."
        }
        isSearching = false
    }
}
