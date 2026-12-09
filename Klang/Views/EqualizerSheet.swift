import SwiftUI
import UIKit

/// Klang Studio EQ Half-Sheet (70% Dark Glass Sheet matching Mockup #2 Right)
/// Features interactive draggable glowing coral frequency response curve, preset strip,
/// 1-row 3 DSP modes, and collapsible 10-band / AutoEq drawer.
struct EqualizerSheet: View {
    @ObservedObject var dsp: OndaDSPEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showDetails: Bool = false
    @State private var showAutoEqSheet: Bool = false
    @State private var copyFeedback: Bool = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // 1-Line Compact Header: Title + A/B Compare + Coral Master Toggle
                HStack(spacing: 10) {
                    Text("사운드 · EQ")
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundStyle(.white)

                    Spacer()

                    Button {
                        dsp.bypassCompare.toggle()
                        dsp.pushToBridge()
                    } label: {
                        Text(dsp.bypassCompare ? "원본 듣는 중" : "원본 비교")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(dsp.bypassCompare ? .black : KlangTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    dsp.bypassCompare
                                        ? Color(red: 0.96, green: 0.72, blue: 0.44)
                                        : KlangTheme.surfaceLight
                                )
                            )
                    }
                    .buttonStyle(.plain)

                    Toggle("", isOn: Binding(
                        get: { dsp.enabled },
                        set: { val in
                            dsp.enabled = val
                            dsp.pushToBridge()
                            dsp.saveState()
                        }
                    ))
                    .labelsHidden()
                    .tint(KlangTheme.accent)
                }
                .padding(.top, 18)

                // Horizontal Scrollable Preset Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EQPreset.allPresets) { preset in
                            let active = dsp.presetKey == preset.key && dsp.enabled
                            Button {
                                KlangHaptics.selection()
                                dsp.applyPreset(preset)
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(active ? .black : KlangTheme.textSecondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(active ? Color.white : KlangTheme.surfaceLight)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Interactive Glowing Coral Frequency Curve Graph (Drag directly with finger!)
                EQCurveGraphView(
                    bands: dsp.bandsDB,
                    enabled: dsp.enabled && !dsp.bypassCompare,
                    onBandChange: { idx, val in
                        dsp.setBand(idx, value: val)
                    }
                )
                .frame(height: 196)

                // 1-Row 3 Studio DSP Mode Chips
                HStack(spacing: 8) {
                    dspModeChip("심야 모드", isOn: $dsp.nightMode)
                    dspModeChip("보컬 선명", isOn: $dsp.vocalBoost)
                    dspModeChip("헤드폰 공간", isOn: $dsp.crossfeed)
                }

                // Collapsed Footer Trigger -> Smoothly expands 10-band sliders + Advanced tools
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Spacer()
                        Text(showDetails ? "세부 10밴드 · 고급 옵션 접기 ▴" : "세부 10밴드 · 고급 옵션 ▾")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)

                if showDetails {
                    VStack(spacing: 14) {
                        // 10-Band Precision Sliders
                        VStack(spacing: 6) {
                            HStack {
                                Text("프리앰프 \(String(format: "%+.1f dB", dsp.preampDB))")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(KlangTheme.textMuted)
                                    .monospacedDigit()
                                Spacer()
                                Button("초기화") { dsp.resetAll() }
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(KlangTheme.accent)
                                    .buttonStyle(.plain)
                            }
                            .padding(.bottom, 4)

                            ForEach(0..<dsp.bandsDB.count, id: \.self) { idx in
                                HStack(spacing: 8) {
                                    Text(dsp.freqLabel(at: idx))
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                        .frame(width: 34, alignment: .leading)
                                        .monospacedDigit()

                                    Slider(
                                        value: Binding(
                                            get: { idx < dsp.bandsDB.count ? dsp.bandsDB[idx] : 0 },
                                            set: { dsp.setBand(idx, value: $0) }
                                        ),
                                        in: -12...12,
                                        step: 0.5
                                    )
                                    .tint(dsp.enabled ? KlangTheme.accent : KlangTheme.textMuted)

                                    Text(String(format: "%+.1f", idx < dsp.bandsDB.count ? dsp.bandsDB[idx] : 0))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(KlangTheme.textPrimary)
                                        .frame(width: 38, alignment: .trailing)
                                        .monospacedDigit()
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KlangTheme.surface))

                        // Auto Loudness + AutoEq / PC Share + Width / Balance
                        VStack(spacing: 12) {
                            Toggle("음량 평준화 (자동 라우드니스)", isOn: Binding(
                                get: { dsp.autoLoudness },
                                set: { v in dsp.autoLoudness = v; dsp.pushToBridge(); dsp.saveState() }
                            ))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .tint(KlangTheme.accent)

                            HStack(spacing: 8) {
                                Button { showAutoEqSheet = true } label: {
                                    Text("AutoEq 가져오기")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(KlangTheme.surfaceLight))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    UIPasteboard.general.string = dsp.exportAPOProfile()
                                    copyFeedback = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copyFeedback = false }
                                } label: {
                                    Text(copyFeedback ? "복사됨" : "PC용 EQ 복사")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(copyFeedback ? KlangTheme.accent : .white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(KlangTheme.surfaceLight))
                                }
                                .buttonStyle(.plain)
                            }

                            HStack {
                                Text("공간 폭 \(Int(round(dsp.stereoWidth * 100)))%")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .frame(width: 84, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { dsp.stereoWidth },
                                        set: { v in dsp.stereoWidth = v; dsp.pushToBridge(); dsp.saveState() }
                                    ),
                                    in: 0.0...1.5,
                                    step: 0.05
                                )
                                .tint(KlangTheme.accent)
                            }

                            HStack {
                                Text(balanceText(dsp.lrBalance))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .frame(width: 84, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { dsp.lrBalance },
                                        set: { v in dsp.lrBalance = v; dsp.pushToBridge(); dsp.saveState() }
                                    ),
                                    in: -1.0...1.0,
                                    step: 0.05
                                )
                                .tint(KlangTheme.accent)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KlangTheme.surface))
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 18)
        }
        .background(KlangTheme.canvas.ignoresSafeArea())
        .sheet(isPresented: $showAutoEqSheet) {
            AutoEqImportSheet(dsp: dsp)
        }
    }

    private func dspModeChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            KlangHaptics.light()
            isOn.wrappedValue.toggle()
            dsp.pushToBridge()
            dsp.saveState()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? .white : KlangTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isOn.wrappedValue ? KlangTheme.accent.opacity(0.22) : KlangTheme.surfaceLight)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(isOn.wrappedValue ? KlangTheme.accent.opacity(0.75) : KlangTheme.hairline, lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private func balanceText(_ val: Double) -> String {
        let pct = Int(round(val * 100))
        if abs(pct) < 3 { return "밸런스 C" }
        return pct < 0 ? "L \(abs(pct))%" : "R \(pct)%"
    }
}

/// Interactive Glowing Coral Frequency Response Curve (drag anywhere on the graph to sculpt EQ!)
private struct EQCurveGraphView: View {
    let bands: [Double]
    let enabled: Bool
    let onBandChange: (Int, Double) -> Void

    @State private var activeIndex: Int?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let padX: CGFloat = 18
            let padY: CGFloat = 18
            let usableW = max(1, w - padX * 2)
            let usableH = max(1, h - padY * 2)
            let count = max(2, bands.count)

            let pts: [CGPoint] = (0..<count).map { i in
                let x = padX + (CGFloat(i) / CGFloat(count - 1)) * usableW
                let db = i < bands.count ? bands[i] : 0.0
                let norm = (12.0 - max(-12.0, min(12.0, db))) / 24.0
                let y = padY + CGFloat(norm) * usableH
                return CGPoint(x: x, y: y)
            }

            let strokeColor = enabled ? KlangTheme.accent : Color.white.opacity(0.35)

            ZStack {
                // Recessed Obsidian Studio Card + Subtle Grid
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.055, green: 0.065, blue: 0.095))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(KlangTheme.hairline, lineWidth: 1)
                    )

                Canvas { ctx, size in
                    // Horizontal grid lines (+12, +6, 0, -6, -12)
                    for step in 0...4 {
                        let gy = padY + (CGFloat(step) / 4.0) * usableH
                        var line = Path()
                        line.move(to: CGPoint(x: 10, y: gy))
                        line.addLine(to: CGPoint(x: size.width - 10, y: gy))
                        ctx.stroke(
                            line,
                            with: .color(Color.white.opacity(step == 2 ? 0.14 : 0.05)),
                            lineWidth: step == 2 ? 1.0 : 0.6
                        )
                    }
                    // Vertical frequency grid lines
                    for pt in pts {
                        var vline = Path()
                        vline.move(to: CGPoint(x: pt.x, y: 10))
                        vline.addLine(to: CGPoint(x: pt.x, y: size.height - 10))
                        ctx.stroke(vline, with: .color(Color.white.opacity(0.05)), lineWidth: 0.6)
                    }

                    // Smooth Catmull-Rom spline path
                    let curve = smoothPath(points: pts)

                    // Glowing area fill beneath curve to center 0 dB line
                    var fillPath = curve
                    let zeroY = padY + usableH * 0.5
                    if let last = pts.last, let first = pts.first {
                        fillPath.addLine(to: CGPoint(x: last.x, y: zeroY))
                        fillPath.addLine(to: CGPoint(x: first.x, y: zeroY))
                        fillPath.closeSubpath()
                    }
                    ctx.fill(
                        fillPath,
                        with: .linearGradient(
                            Gradient(colors: [strokeColor.opacity(0.36), strokeColor.opacity(0.03)]),
                            startPoint: CGPoint(x: size.width / 2, y: padY),
                            endPoint: CGPoint(x: size.width / 2, y: size.height - padY)
                        )
                    )

                    // Outer soft coral glow + crisp core stroke
                    ctx.stroke(curve, with: .color(strokeColor.opacity(0.35)), lineWidth: 6)
                    ctx.stroke(curve, with: .color(strokeColor), lineWidth: 2.2)

                    // Control nodes
                    for (idx, pt) in pts.enumerated() {
                        let isHot = activeIndex == idx
                        let r: CGFloat = isHot ? 6.5 : 4.2
                        if isHot {
                            let halo = CGRect(x: pt.x - 12, y: pt.y - 12, width: 24, height: 24)
                            ctx.fill(Path(ellipseIn: halo), with: .color(strokeColor.opacity(0.32)))
                        }
                        let dot = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                        ctx.fill(Path(ellipseIn: dot), with: .color(isHot ? .white : strokeColor))
                        ctx.stroke(Path(ellipseIn: dot), with: .color(.white.opacity(0.85)), lineWidth: 1.2)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let relX = max(0, min(1, (val.location.x - padX) / usableW))
                        let nearest = Int(round(relX * CGFloat(count - 1)))
                        let idx = max(0, min(count - 1, nearest))
                        activeIndex = idx
                        let relY = max(0, min(1, (val.location.y - padY) / usableH))
                        let db = 12.0 - Double(relY) * 24.0
                        onBandChange(idx, db)
                    }
                    .onEnded { _ in
                        activeIndex = nil
                    }
            )
        }
    }

    private func smoothPath(points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count >= 2 else { return path }
        path.move(to: points[0])
        for i in 0..<(points.count - 1) {
            let p0 = i > 0 ? points[i - 1] : points[i]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = (i + 2 < points.count) ? points[i + 2] : p2

            let cp1 = CGPoint(
                x: p1.x + (p2.x - p0.x) / 6.0,
                y: p1.y + (p2.y - p0.y) / 6.0
            )
            let cp2 = CGPoint(
                x: p2.x - (p3.x - p1.x) / 6.0,
                y: p2.y - (p3.y - p1.y) / 6.0
            )
            path.addCurve(to: p2, control1: cp1, control2: cp2)
        }
        return path
    }
}

private struct AutoEqImportSheet: View {
    @ObservedObject var dsp: OndaDSPEngine
    @Environment(\.dismiss) private var dismiss

    @State private var text: String = ""
    @State private var statusMsg: String = ""
    @State private var isError: Bool = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Equalizer APO / AutoEq 텍스트를 붙여넣으면 즉시 적용됩니다.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)

                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(KlangTheme.surface))
                    .frame(minHeight: 180)

                if !statusMsg.isEmpty {
                    Text(statusMsg)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isError ? Color(red: 1.0, green: 0.45, blue: 0.52) : Color(red: 0.55, green: 0.90, blue: 0.66))
                }

                HStack(spacing: 10) {
                    Button {
                        if let clip = UIPasteboard.general.string { text = clip }
                    } label: {
                        Text("붙여넣기")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 11).fill(KlangTheme.surfaceLight))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let res = dsp.importAutoEqProfile(text)
                        isError = !res.ok
                        statusMsg = res.message
                        if res.ok {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { dismiss() }
                        }
                    } label: {
                        Text("적용")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 11).fill(KlangTheme.accent))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .padding(16)
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("AutoEq 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                        .foregroundStyle(KlangTheme.textSecondary)
                }
            }
        }
    }
}
