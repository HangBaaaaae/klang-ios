import SwiftUI

/// Native-precision root container calibrated for iPhone 17 Pro (402×874 pt, 120Hz ProMotion).
/// Keeps all 3 tabs alive in memory (zero lost scroll or search state), supports native tab re-tap
/// to scroll-to-top / pop-to-root, hosts floating dark-glass Toast notifications, and anchors
/// the unified Obsidian MiniPlayer + 3-Tab Dock cleanly inside the exact system safe area.
struct ContentView: View {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = AudioPlayerManager()
    @ObservedObject private var net = NetworkMonitor.shared

    @State private var selectedTab: Int = 0
    @State private var homeReselectTrigger: Int = 0
    @State private var searchFocusTrigger: Int = 0
    @State private var libraryReselectTrigger: Int = 0
    @State private var showNowPlaying: Bool = false
    @State private var showSettings: Bool = false

    var body: some View {
        ZStack {
            KlangTheme.canvas.ignoresSafeArea()

            HomeView(
                player: player,
                library: library,
                reselectTrigger: homeReselectTrigger,
                onOpenSettings: { showSettings = true }
            )
            .opacity(selectedTab == 0 ? 1 : 0)
            .allowsHitTesting(selectedTab == 0)

            SearchView(player: player, library: library, focusTrigger: searchFocusTrigger)
                .opacity(selectedTab == 1 ? 1 : 0)
                .allowsHitTesting(selectedTab == 1)

            LibraryView(
                player: player,
                library: library,
                reselectTrigger: libraryReselectTrigger,
                onOpenSettings: { showSettings = true }
            )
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
        .sheet(isPresented: $showSettings) {
            SettingsSheet(player: player, library: library)
                .presentationDetents([.fraction(0.78), .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 8) {
            ToastOverlayView()

            if !net.isConnected {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 11, weight: .bold))
                    Text("오프라인 상태 · 저장된 곡만 재생 가능")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(red: 0.72, green: 0.24, blue: 0.28).opacity(0.92))
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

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
            KlangHaptics.selection()
            if selectedTab == index {
                if index == 0 { homeReselectTrigger += 1 }
                if index == 1 { searchFocusTrigger += 1 }
                if index == 2 { libraryReselectTrigger += 1 }
            } else {
                selectedTab = index
                if index == 1 { searchFocusTrigger += 1 }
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
