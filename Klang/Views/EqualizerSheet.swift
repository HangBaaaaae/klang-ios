import SwiftUI
import UIKit

struct EqualizerSheet: View {
    @ObservedObject var dsp: OndaDSPEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showAdvanced: Bool = false
    @State private var showAutoEqSheet: Bool = false
    @State private var copyFeedback: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Compact Top Bar: Master Toggle + A/B + Reset
                    HStack(spacing: 8) {
                        Button {
                            dsp.bypassCompare.toggle()
                            dsp.pushToBridge()
                        } label: {
                            Text(dsp.bypassCompare ? "원본 듣는 중" : "원본 비교")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(dsp.bypassCompare ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule().fill(dsp.bypassCompare ? Color(red: 0.96, green: 0.72, blue: 0.44) : KlangTheme.surfaceLight)
                                )
                        }
                        .buttonStyle(.plain)

                        Button("초기화") { dsp.resetAll() }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KlangTheme.textSecondary)
                            .buttonStyle(.plain)

                        Spacer()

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

                    // 1-Row 3 DSP Modes (matching PC Klang!)
                    HStack(spacing: 8) {
                        dspToggleChip("심야 모드", isOn: $dsp.nightMode)
                        dspToggleChip("보컬 선명", isOn: $dsp.vocalBoost)
                        dspToggleChip("헤드폰 공간", isOn: $dsp.crossfeed)
                    }

                    // 10 Presets (compact 2-row horizontal grid)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 6)], spacing: 6) {
                        ForEach(EQPreset.allPresets) { preset in
                            let active = dsp.presetKey == preset.key && dsp.enabled
                            Button {
                                dsp.applyPreset(preset)
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(active ? .black : KlangTheme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(active ? Color.white : KlangTheme.surfaceLight)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Compact Band Sliders
                    VStack(spacing: 6) {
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
                    .padding(12)
                    .background(cardBg)

                    // Collapsible Advanced Drawer (hidden by default)
                    DisclosureGroup(isExpanded: $showAdvanced) {
                        VStack(spacing: 10) {
                            Toggle("음량 평준화 (자동 라우드니스)", isOn: Binding(
                                get: { dsp.autoLoudness },
                                set: { v in
                                    dsp.autoLoudness = v
                                    dsp.pushToBridge()
                                    dsp.saveState()
                                }
                            ))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KlangTheme.textPrimary)
                            .tint(KlangTheme.accent)

                            HStack(spacing: 8) {
                                Button {
                                    showAutoEqSheet = true
                                } label: {
                                    Text("AutoEq 가져오기")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 9).fill(KlangTheme.surfaceLight))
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
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 9).fill(KlangTheme.surfaceLight))
                                }
                                .buttonStyle(.plain)
                            }

                            HStack {
                                Text("공간 폭 \(Int(round(dsp.stereoWidth * 100)))%")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .frame(width: 82, alignment: .leading)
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
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .frame(width: 82, alignment: .leading)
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
                        .padding(.top, 8)
                    } label: {
                        Text("고급 옵션")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)
                    }
                    .padding(12)
                    .background(cardBg)
                    .tint(KlangTheme.textSecondary)
                }
                .padding(16)
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("사운드 · EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(KlangTheme.accent)
                }
            }
            .sheet(isPresented: $showAutoEqSheet) {
                AutoEqImportSheet(dsp: dsp)
            }
        }
    }

    private var cardBg: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(KlangTheme.surface)
    }

    private func dspToggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            dsp.pushToBridge()
            dsp.saveState()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? .white : KlangTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isOn.wrappedValue ? KlangTheme.accent.opacity(0.24) : KlangTheme.surfaceLight)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(isOn.wrappedValue ? KlangTheme.accent.opacity(0.6) : KlangTheme.hairline, lineWidth: 1)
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
