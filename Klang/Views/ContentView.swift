import SwiftUI

/// Native-precision root container calibrated for iPhone 17 Pro (402×874 pt, 120Hz ProMotion).
/// Keeps all 3 tabs alive in memory (zero lost scroll or search state) and anchors a unified
/// Obsidian MiniPlayer + 3-Tab Dock cleanly inside the exact system safe area.
struct ContentView: View {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = AudioPlayerManager()

    @State private var selectedTab: Int = 0
    @State private var showNowPlaying: Bool = false
    @State private var showEQ: Bool = false

    var body: some View {
        ZStack {
            KlangTheme.canvas.ignoresSafeArea()

            // Keep all 3 tabs alive in ZStack so switching tabs never loses search/scroll state
            HomeView(player: player, library: library, onOpenEQ: { showEQ = true })
                .opacity(selectedTab == 0 ? 1 : 0)
                .allowsHitTesting(selectedTab == 0)

            SearchView(player: player, library: library)
                .opacity(selectedTab == 1 ? 1 : 0)
                .allowsHitTesting(selectedTab == 1)

            LibraryView(player: player, library: library)
                .opacity(selectedTab == 2 ? 1 : 0)
                .allowsHitTesting(selectedTab == 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

            HStack(spacing: 0) {
                tabButton(index: 0, title: "홈", activeIcon: "house.fill", inactiveIcon: "house")
                tabButton(index: 1, title: "검색", activeIcon: "magnifyingglass", inactiveIcon: "magnifyingglass")
                tabButton(index: 2, title: "보관함", activeIcon: "rectangle.stack.fill", inactiveIcon: "rectangle.stack")
            }
            .padding(.top, 7)
            .padding(.bottom, 2)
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

    private func tabButton(index: Int, title: String, activeIcon: String, inactiveIcon: String) -> some View {
        let active = selectedTab == index
        return Button {
            if selectedTab != index {
                KlangHaptics.selection()
                selectedTab = index
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: active ? activeIcon : inactiveIcon)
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
