import SwiftUI

/// Multi-source synced lyrics candidate picker (LRCLIB + Netease Cloud Music) with direct manual search.
struct LyricsPickerSheet: View {
    @ObservedObject var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    @State private var searchQuery: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Sheet Header
            HStack {
                Text("가사 선택")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(.white)
                Spacer()
                Button("완료") {
                    dismiss()
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(KlangTheme.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 14)

            // Direct Lyrics Search Bar
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KlangTheme.textSecondary)

                TextField("가수명 + 곡 제목으로 직접 검색", text: $searchQuery)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit {
                        KlangHaptics.light()
                        player.searchLyricsManually(query: searchQuery)
                    }

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(KlangTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }

                Button("검색") {
                    KlangHaptics.light()
                    player.searchLyricsManually(query: searchQuery)
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(KlangTheme.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(KlangTheme.surfaceLight)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(KlangTheme.hairline, lineWidth: 0.7)
                    )
            )
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            if player.isLoadingLyrics {
                Spacer()
                VStack(spacing: 10) {
                    ProgressView().tint(KlangTheme.accent)
                    Text("Apple Music · LRCLIB 가사 후보 검색 중...")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
                Spacer()
            } else if player.lyricCandidates.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundStyle(KlangTheme.textMuted)
                    Text("검색된 가사가 없습니다")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("영어/한글 제목이나 아티스트명으로 다시 검색해 보세요.")
                        .font(.system(size: 13))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 32)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(player.lyricCandidates) { candidate in
                            let isSelected = player.selectedLyrics?.id == candidate.id
                            Button {
                                KlangHaptics.medium()
                                player.selectLyricCandidate(candidate)
                                dismiss()
                            } label: {
                                candidateCard(candidate, isSelected: isSelected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KlangTheme.canvas.ignoresSafeArea())
        .onAppear {
            if searchQuery.isEmpty, let track = player.currentTrack {
                let cleanArtist = LyricsService.normalizeArtist(track.artist)
                let cleanTitle = LyricsService.normalizeTitle(track.title)
                searchQuery = "\(cleanArtist) \(cleanTitle)".trimmingCharacters(in: .whitespaces)
            }
        }
    }

    private func candidateCard(_ candidate: LyricCandidate, isSelected: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(candidate.isSynced ? "싱크" : "일반")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(candidate.isSynced ? .white : KlangTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(candidate.isSynced ? KlangTheme.accent : Color.white.opacity(0.12))
                        )

                    Text(candidate.source)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(candidate.source == "Apple Music" ? Color(red: 0.36, green: 0.86, blue: 0.58) : KlangTheme.textSecondary)

                    if !candidate.durationText.isEmpty {
                        Text("· \(candidate.durationText)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(KlangTheme.textMuted)
                            .monospacedDigit()
                    }
                }

                Text(candidate.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                if !candidate.artist.isEmpty {
                    Text(candidate.artist)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KlangTheme.textSecondary)
                        .lineLimit(1)
                }

                if !candidate.previewText.isEmpty {
                    Text("\"\(candidate.previewText)\"")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.50))
                        .lineLimit(1)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 6)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isSelected ? KlangTheme.accent : Color.white.opacity(0.22))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? KlangTheme.accent.opacity(0.11) : KlangTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            isSelected ? KlangTheme.accent.opacity(0.85) : KlangTheme.hairline,
                            lineWidth: isSelected ? 1.2 : 0.7
                        )
                )
        )
    }
}
