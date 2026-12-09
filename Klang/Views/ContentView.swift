import SwiftUI

/// Root container engineered specifically for iPhone 17 Pro (402×874 pt, Dynamic Island + Home Indicator)
/// and iOS 26: uses a unified `safeAreaInset(edge: .bottom)` dock so MiniPlayer + 3-Tab Bar
/// NEVER overlap, collide with Liquid Glass TabBars, or waste vertical space.
struct ContentView: View {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = AudioPlayerManager()

    @State private var selectedTab: Int = 0
    @State private var showNowPlaying: Bool = false
    @State private var showEQ: Bool = false

    var body: some View {
        ZStack {
            KlangTheme.canvas.ignoresSafeArea()

            Group {
                switch selectedTab {
                case 0:
                    HomeView(player: player, library: library, onOpenEQ: { showEQ = true })
                case 1:
                    SearchView(player: player, library: library)
                default:
                    LibraryView(player: player, library: library)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomDock
        }
        .preferredColorScheme(.dark)
        .onAppear {
            player.attachLibrary(library)
        }
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView(player: player, library: library)
        }
        .sheet(isPresented: $showEQ) {
            EqualizerSheet(dsp: player.dsp)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 8) {
            if player.currentTrack != nil {
                MiniPlayerBar(player: player) {
                    showNowPlaying = true
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Sleek Obsidian 3-Tab Bar (automatically respects iPhone 17 Pro 34pt Home Indicator)
            HStack(spacing: 0) {
                tabButton(index: 0, title: "홈", icon: "house.fill")
                tabButton(index: 1, title: "검색", icon: "magnifyingglass")
                tabButton(index: 2, title: "보관함", icon: "music.note.list")
            }
            .padding(.top, 8)
            .padding(.bottom, 4)
            .background(
                Rectangle()
                    .fill(KlangTheme.canvas.opacity(0.96))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 0.5)
                    }
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .padding(.top, player.currentTrack != nil ? 4 : 0)
    }

    private func tabButton(index: Int, title: String, icon: String) -> some View {
        let active = selectedTab == index
        return Button {
            selectedTab = index
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: active ? .bold : .medium))
                Text(title)
                    .font(.system(size: 10, weight: active ? .bold : .medium))
            }
            .foregroundStyle(active ? KlangTheme.accent : KlangTheme.textMuted)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
