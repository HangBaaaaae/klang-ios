import SwiftUI
import UIKit

/// Instagram-Story style Dark-Glass Lyric Share Card Designer.
/// Lets users pick 1-4 lines, choose a visual theme, render crisp @3x PNG via ImageRenderer,
/// and share immediately via native iOS ShareLink (Instagram Story, KakaoTalk, Save Image, AirDrop).
struct LyricShareSheet: View {
    let track: Track
    let lines: [String]
    let initialActiveIndex: Int?

    @Environment(\.dismiss) private var dismiss

    enum CardStyle: String, CaseIterable, Identifiable {
        case albumBlur = "앨범 블러"
        case obsidian = "옵시디언"
        case coral = "코랄 나이트"
        case ivory = "라이트 카드"
        var id: String { rawValue }
    }

    @State private var selectedIndices: Set<Int> = []
    @State private var style: CardStyle = .albumBlur
    @State private var coverUIImage: UIImage?
    @State private var renderedImage: UIImage?

    private var selectedTexts: [String] {
        selectedIndices.sorted().compactMap { idx in
            (idx >= 0 && idx < lines.count) ? lines[idx] : nil
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                // Live Card Preview
                lyricCardView
                    .padding(.horizontal, 24)
                    .padding(.top, 6)

                // Style Picker Pills
                HStack(spacing: 8) {
                    ForEach(CardStyle.allCases) { item in
                        let active = style == item
                        Button {
                            KlangHaptics.selection()
                            style = item
                            renderCardImage()
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(active ? .white : KlangTheme.textSecondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(active ? KlangTheme.accent : KlangTheme.surfaceLight)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Line Selector (Max 4 lines)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("공유할 가사 선택 (최대 4줄)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(KlangTheme.textMuted)
                        Spacer()
                        Text("\(selectedIndices.count)/4")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(KlangTheme.accent)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 20)

                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { idx, text in
                                let picked = selectedIndices.contains(idx)
                                Button {
                                    KlangHaptics.selection()
                                    if picked {
                                        if selectedIndices.count > 1 {
                                            selectedIndices.remove(idx)
                                        }
                                    } else if selectedIndices.count < 4 {
                                        selectedIndices.insert(idx)
                                    }
                                    renderCardImage()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(picked ? KlangTheme.accent : Color.white.opacity(0.25))
                                        Text(text)
                                            .font(.system(size: 14, weight: picked ? .bold : .medium))
                                            .foregroundStyle(picked ? .white : KlangTheme.textSecondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(picked ? KlangTheme.accent.opacity(0.14) : KlangTheme.surface)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                    }
                }

                // Share CTA Button (Native iOS ShareLink with @3x rendered Image!)
                if let uiImg = renderedImage {
                    let shareImg = Image(uiImage: uiImg)
                    ShareLink(
                        item: shareImg,
                        preview: SharePreview("\(track.title) - \(track.artist)", image: shareImg)
                    ) {
                        Label("가사 카드 공유 · 저장", systemImage: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Capsule().fill(KlangTheme.accent))
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("가사 카드 공유")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("닫기") { dismiss() }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
            .onAppear {
                if selectedIndices.isEmpty, !lines.isEmpty {
                    let base = min(max(0, initialActiveIndex ?? 0), lines.count - 1)
                    selectedIndices.insert(base)
                    if base + 1 < lines.count { selectedIndices.insert(base + 1) }
                }
                loadCoverAndRender()
            }
        }
    }

    private var lyricCardView: some View {
        let isLight = (style == .ivory)
        let primaryTextColor: Color = isLight ? Color(red: 0.08, green: 0.09, blue: 0.12) : .white
        let secondaryTextColor: Color = isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.65)
        let bgColors: [Color] = {
            switch style {
            case .albumBlur:
                return [Color(red: 0.12, green: 0.13, blue: 0.18), Color(red: 0.05, green: 0.06, blue: 0.09)]
            case .obsidian:
                return [Color(red: 0.10, green: 0.12, blue: 0.18), Color(red: 0.04, green: 0.05, blue: 0.08)]
            case .coral:
                return [Color(red: 0.36, green: 0.10, blue: 0.18), Color(red: 0.09, green: 0.05, blue: 0.10)]
            case .ivory:
                return [Color(red: 0.97, green: 0.96, blue: 0.94), Color(red: 0.92, green: 0.91, blue: 0.89)]
            }
        }()

        return VStack(alignment: .leading, spacing: 18) {
            // Album + Track Header
            HStack(spacing: 11) {
                if let img = coverUIImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(KlangTheme.surfaceLight)
                        .frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundStyle(primaryTextColor)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(secondaryTextColor)
                        .lineLimit(1)
                }
                Spacer()
            }

            // Selected Lyrics Body
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(selectedTexts.enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundStyle(primaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)

            // Subtle Klang Signature Footer
            HStack(spacing: 5) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(KlangTheme.accent)
                Text("Klang")
                    .font(.system(size: 11.5, weight: .heavy))
                    .foregroundStyle(secondaryTextColor)
                Spacer()
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                if style == .albumBlur, let img = coverUIImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 36)
                        .opacity(0.55)
                    LinearGradient(
                        colors: [Color.black.opacity(0.32), Color.black.opacity(0.68)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.16), lineWidth: 1)
            )
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    private func loadCoverAndRender() {
        if let url = track.highResArtworkURL {
            if let cached = ArtworkMemoryCache.shared.image(for: url) {
                coverUIImage = cached
                renderCardImage()
                return
            }
            Task {
                if let (data, _) = try? await URLSession.shared.data(from: url),
                   let img = UIImage(data: data) {
                    ArtworkMemoryCache.shared.set(img, for: url)
                    coverUIImage = img
                    renderCardImage()
                }
            }
        }
        renderCardImage()
    }

    private func renderCardImage() {
        let cardToRender = lyricCardView
            .frame(width: 340)
            .padding(16)
            .background(KlangTheme.canvas)
        let renderer = ImageRenderer(content: cardToRender)
        renderer.scale = 3.0
        renderedImage = renderer.uiImage
    }
}
