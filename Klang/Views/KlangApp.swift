import SwiftUI
import UIKit

@main
struct KlangApp: App {
    init() {
        // Generous URLCache so album artwork renders instantly at 120Hz ProMotion without flashing
        URLCache.shared = URLCache(
            memoryCapacity: 60 * 1024 * 1024,
            diskCapacity: 250 * 1024 * 1024
        )

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 0.98)
        navAppearance.shadowColor = .clear
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance

        // Pre-warm YouTube visitorData session token immediately in background
        Task.detached(priority: .utility) {
            await StreamResolver.shared.warmUp()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
