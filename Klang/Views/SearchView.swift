import SwiftUI

struct SearchView: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var library: LibraryStore
    let focusTrigger: Int

    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var filterMode: SearchFilterMode = .official
    @State private var suggestions: [String] = []
    @State private var results: [Track] = []
    @State private var recentQueries: [String] = UserDefaults.standard.stringArray(forKey: "klang_recent_queries") ?? []
    @State private var isSearching: Bool = false
    @State private var errorMsg: String?
    @State private var suggestTask: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?
    @State private var actionTrack: Track?

    private let quickDiscoveryTags = ["아이유", "에스파", "데이식스", "로제", "지드래곤", "아일릿", "QWER", "뉴진스"]

    private var topMatchedArtist: (name: String, artworkURL: URL?)? {
        guard !results.isEmpty else { return nil }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        // Find the dominant artist across the top 5 results
        var counts: [String: Int] = [:]
        var thumbMap: [String: URL?] = [:]
        for t in results.prefix(6) {
            let a = t.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !a.isEmpty, a != "YouTube Music" else { continue }
            counts[a, default: 0] += 1
            if thumbMap[a] == nil { thumbMap[a] = t.highResArtworkURL }
        }
        if let best = counts.max(by: { $0.value < $1.value }) {
            let matchesQuery = best.key.lowercased().contains(q) || q.contains(best.key.lowercased())
            if best.value >= 2 || matchesQuery {
                return (best.key, thumbMap[best.key] ?? nil)
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("검색")
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                // Sleek Frosted Glass Search Bar + Cancel button when focused
                HStack(spacing: 10) {
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)

                        TextField("곡, 아티스트, 앨범 검색", text: $query)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .focused($isSearchFocused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onSubmit {
                                triggerSearch(query)
                            }
                            .onChange(of: query) { newVal in
                                suggestTask?.cancel()
                                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                if trimmed.isEmpty {
                                    suggestions = []
                                    return
                                }
                                suggestTask = Task {
                                    try? await Task.sleep(nanoseconds: 200_000_000)
                                    guard !Task.isCancelled else { return }
                                    let s = await InnertubeService.shared.searchSuggestions(query: trimmed)
                                    guard !Task.isCancelled else { return }
                                    suggestions = s
                                }
                            }

                        if !query.isEmpty {
                            Button {
                                searchTask?.cancel()
                                query = ""
                                suggestions = []
                                results = []
                                errorMsg = nil
                                isSearching = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(KlangTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(KlangTheme.surfaceLight)
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(KlangTheme.hairline, lineWidth: 0.7)
                            )
                    )

                    if isSearchFocused {
                        Button("취소") {
                            isSearchFocused = false
                            suggestions = []
                            dismissKeyboard()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .buttonStyle(.plain)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: isSearchFocused)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)

                // Official KR Audio / All / Live·Cover Filter Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SearchFilterMode.allCases) { mode in
                            let active = filterMode == mode
                            Button {
                                guard filterMode != mode else { return }
                                KlangHaptics.selection()
                                filterMode = mode
                                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    triggerSearch(query)
                                }
                            } label: {
                                Text(mode.rawValue)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(active ? .white : KlangTheme.textSecondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule()
                                            .fill(active ? KlangTheme.accent : KlangTheme.surface)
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
                .padding(.bottom, 10)

                // Recent Search Pills with Individual Delete (×) & Clear All
                if !recentQueries.isEmpty && results.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("최근 검색어")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(KlangTheme.textMuted)
                            Spacer()
                            Button("전체 삭제") {
                                KlangHaptics.light()
                                recentQueries.removeAll()
                                UserDefaults.standard.removeObject(forKey: "klang_recent_queries")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 20)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recentQueries, id: \.self) { term in
                                    HStack(spacing: 5) {
                                        Button {
                                            query = term
                                            triggerSearch(term)
                                        } label: {
                                            Text(term)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(KlangTheme.textPrimary)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            KlangHaptics.selection()
                                            removeRecentQuery(term)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(KlangTheme.textMuted)
                                                .frame(width: 16, height: 16)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.leading, 13)
                                    .padding(.trailing, 8)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule()
                                            .fill(KlangTheme.surface)
                                            .overlay(Capsule().stroke(KlangTheme.hairline, lineWidth: 0.8))
                                    )
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, 8)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // Show live autocomplete whenever focused & typing (even when editing an existing query!)
                        if !suggestions.isEmpty && (results.isEmpty || isSearchFocused) {
                            ForEach(suggestions, id: \.self) { item in
                                Button {
                                    query = item
                                    triggerSearch(item)
                                } label: {
                                    HStack(spacing: 11) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 13))
                                            .foregroundStyle(KlangTheme.textMuted)
                                        Text(item)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(KlangTheme.textPrimary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 13)
                                }
                                .buttonStyle(.plain)
                                Rectangle()
                                    .fill(Color.white.opacity(0.06))
                                    .frame(height: 0.5)
                                    .padding(.leading, 44)
                                    .padding(.trailing, 16)
                            }
                        } else if isSearching {
                            TrackRowSkeletonList(count: 7)
                                .padding(.top, 6)
                        } else if let err = errorMsg {
                            Text(err)
                                .font(.system(size: 14))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        } else if !results.isEmpty {
                            // Top Artist Quick-Jump Card!
                            if let artist = topMatchedArtist {
                                NavigationLink {
                                    ArtistDetailView(artistName: artist.name, player: player, library: library)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkImage(url: artist.artworkURL, size: 46, cornerRadius: 23)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist.name)
                                                .font(.system(size: 15, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text("아티스트 페이지 · 인기곡 및 앨범 보기")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(KlangTheme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(KlangTheme.textMuted)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(KlangTheme.surface)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(KlangTheme.hairline, lineWidth: 0.8)
                                            )
                                    )
                                    .padding(.horizontal, 20)
                                    .padding(.top, 2)
                                    .padding(.bottom, 10)
                                }
                                .buttonStyle(.plain)
                            }

                            LazyVStack(spacing: 0) {
                                ForEach(Array(results.enumerated()), id: \.element.videoId) { idx, track in
                                    TrackRow(
                                        track: track,
                                        isCurrent: player.currentTrack?.videoId == track.videoId,
                                        isPlaying: player.isPlaying,
                                        isLiked: library.isLiked(track),
                                        playlists: library.playlists,
                                        showDivider: idx < results.count - 1,
                                        onTap: {
                                            dismissKeyboard()
                                            player.play(track: track, inList: results)
                                        },
                                        onPlayNext: { player.playNext(track) },
                                        onAddToQueue: { player.appendToQueue(track) },
                                        onToggleLike: { library.toggleLike(track) },
                                        onAddToPlaylist: { pid in library.addTrack(track, toPlaylist: pid) },
                                        onMore: {
                                            dismissKeyboard()
                                            actionTrack = track
                                        }
                                    )
                                }
                            }
                        } else if query.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("인기 검색 키워드")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 18)

                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 82), spacing: 8)],
                                    alignment: .leading,
                                    spacing: 8
                                ) {
                                    ForEach(quickDiscoveryTags, id: \.self) { tag in
                                        Button {
                                            KlangHaptics.selection()
                                            query = tag
                                            triggerSearch(tag)
                                        } label: {
                                            Text(tag)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 10)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                        .fill(KlangTheme.surface)
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                                .stroke(KlangTheme.hairline, lineWidth: 0.7)
                                                        )
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 20)

                                Text("기본 '공식 음원' 필터가 일본판·커버·MR을 자동 제외합니다")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(KlangTheme.textMuted)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 6)
                            }
                        }

                        Spacer(minLength: 16)
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: focusTrigger) { _ in
                if results.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        isSearchFocused = true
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

    private func triggerSearch(_ term: String) {
        searchTask?.cancel()
        dismissKeyboard()
        searchTask = Task {
            await runSearch(term)
        }
    }

    private func runSearch(_ term: String) async {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        saveRecentQuery(trimmed)
        isSearching = true
        errorMsg = nil
        suggestions = []
        let activeMode = filterMode
        do {
            let found = try await InnertubeService.shared.searchSongs(query: trimmed, mode: activeMode)
            guard !Task.isCancelled, activeMode == filterMode else { return }
            results = found
            if found.isEmpty {
                errorMsg = "검색 결과가 없습니다."
            } else {
                // Prefetch top 3 search results immediately so tapping #1-#3 starts with 0ms resolve!
                let topIds = Array(found.prefix(3).map(\.videoId))
                Task.detached(priority: .utility) {
                    await StreamResolver.shared.prefetch(videoIds: topIds, limit: 3)
                }
            }
        } catch {
            if !Task.isCancelled {
                errorMsg = "검색 중 오류가 발생했습니다."
            }
        }
        if !Task.isCancelled {
            isSearching = false
        }
    }

    private func saveRecentQuery(_ q: String) {
        recentQueries.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        recentQueries.insert(q, at: 0)
        if recentQueries.count > 8 {
            recentQueries = Array(recentQueries.prefix(8))
        }
        UserDefaults.standard.set(recentQueries, forKey: "klang_recent_queries")
    }

    private func removeRecentQuery(_ q: String) {
        recentQueries.removeAll { $0 == q }
        UserDefaults.standard.set(recentQueries, forKey: "klang_recent_queries")
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
