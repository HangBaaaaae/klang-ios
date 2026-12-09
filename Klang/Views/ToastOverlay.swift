import SwiftUI

/// Lightweight app-wide floating dark-glass toast notification manager.
@MainActor
final class ToastManager: ObservableObject {
    static let shared = ToastManager()

    struct ToastItem: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let icon: String
    }

    @Published private(set) var current: ToastItem?
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(_ message: String, icon: String = "checkmark.circle.fill", duration: Double = 2.0) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            current = ToastItem(message: message, icon: icon)
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self?.current = nil
            }
        }
    }
}

struct ToastOverlayView: View {
    @ObservedObject private var toast = ToastManager.shared

    var body: some View {
        if let item = toast.current {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(KlangTheme.accent)
                Text(item.message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(KlangTheme.surface.opacity(0.88)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
            )
            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
            .padding(.horizontal, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(false)
        }
    }
}
