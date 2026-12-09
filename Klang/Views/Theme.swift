import SwiftUI
import UIKit

enum KlangTheme {
    static let canvas = Color(red: 0.043, green: 0.051, blue: 0.071)       // #0B0D12
    static let surface = Color(red: 0.082, green: 0.098, blue: 0.137)      // #151923
    static let surfaceLight = Color(red: 0.118, green: 0.137, blue: 0.188) // #1E2330
    static let accent = Color(red: 1.0, green: 0.302, blue: 0.427)         // #FF4D6D
    static let textPrimary = Color(red: 0.96, green: 0.97, blue: 0.99)
    static let textSecondary = Color(red: 0.92, green: 0.94, blue: 0.98).opacity(0.60)
    static let textMuted = Color(red: 0.92, green: 0.94, blue: 0.98).opacity(0.38)
    static let hairline = Color.white.opacity(0.09)

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    static var timeGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "상쾌한 아침의 선곡"
        case 11..<14: return "점심 시간의 여유"
        case 14..<18: return "오후의 집중 시간"
        case 18..<22: return "저녁의 감성 무드"
        default: return "깊은 밤의 플레이리스트"
        }
    }
}

enum KlangHaptics {
    static func light() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    static func selection() {
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }
}
