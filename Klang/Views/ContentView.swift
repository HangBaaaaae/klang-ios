import SwiftUI

struct ContentView: View {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = AudioPlayerManager()

    @State private var selectedTab: Int = 0
    @State private var showNowPlaying: Bool = false
    @State private var showEQ: Bool = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                HomeView(player: player, library: library, onOpenEQ: { showEQ = true })
                    .tabItem {
                        Label("홈", systemImage: "house.fill")
                    }
                    .tag(0)

                SearchView(player: player, library: library)
                    .tabItem {
                        Label("검색", systemImage: "magnifyingglass")
                    }
                    .tag(1)

                LibraryView(player: player, library: library)
                    .tabItem {
                        Label("보관함", systemImage: "music.note.list")
                    }
                    .tag(2)
            }
            .tint(KlangTheme.accent)

            // Klang Signature Floating Mini-Player Dock above Tab Bar
            if player.currentTrack != nil {
                MiniPlayerBar(player: player) {
                    showNowPlaying = true
                }
                .padding(.bottom, 56)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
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
}
