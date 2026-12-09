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
                VStack(alignment: .leading, spacing: 18) {
                    // Header Card: Master Toggle
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("사운드 · 이퀄라이저")
                                .font(.system(size: 18, weight: .heavy))
                                .foregroundStyle(.white)
                            Text("64-bit Studio DSP · 2.5ms Lookahead 리미터 상시 보호")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(KlangTheme.textSecondary)
                        }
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
                    .padding(14)
                    .background(cardBg)

                    // Quick Actions: A/B Compare + Reset
                    HStack(spacing: 10) {
                        Button {
                            dsp.bypassCompare.toggle()
                            dsp.pushToBridge()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: dsp.bypassCompare ? "ear.trianglebadge.exclamationmark" : "waveform")
                                Text(dsp.bypassCompare ? "원본 듣는 중 (비교)" : "원본 비교 (A/B)")
                            }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(dsp.bypassCompare ? .black : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(dsp.bypassCompare ? Color(red: 0.96, green: 0.72, blue: 0.44) : KlangTheme.surfaceLight)
                            )
                        }
                        .buttonStyle(.plain)

                        Button {
                            dsp.resetAll()
                        } label: {
                            Text("초기화")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(KlangTheme.textSecondary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(KlangTheme.surfaceLight)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    // 4 Studio DSP Modes
                    VStack(alignment: .leading, spacing: 8) {
                        Text("스튜디오 DSP 모드")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            dspToggleChip("음량 평준화", isOn: $dsp.autoLoudness)
                            dspToggleChip("심야 모드", isOn: $dsp.nightMode)
                            dspToggleChip("보컬 선명", isOn: $dsp.vocalBoost)
                            dspToggleChip("헤드폰 공간", isOn: $dsp.crossfeed)
                        }
                    }

                    // 10 Audiophile Presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("오디오파일 프리셋")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textSecondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 8)], spacing: 8) {
                            ForEach(EQPreset.allPresets) { preset in
                                let active = dsp.presetKey == preset.key && dsp.enabled
                                Button {
                                    dsp.applyPreset(preset)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(active ? .black : KlangTheme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(active ? Color.white : KlangTheme.surfaceLight)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Parametric Sliders (10 ISO bands or up to 12 AutoEq bands)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("\(dsp.bandsDB.count)-밴드 파라메트릭 EQ")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(KlangTheme.textSecondary)
                            Spacer()
                            Text(String(format: "PRE %+.1f dB", dsp.preampDB))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(KlangTheme.textMuted)
                                .monospacedDigit()
                        }

                        VStack(spacing: 10) {
                            ForEach(0..<dsp.bandsDB.count, id: \.self) { idx in
                                HStack(spacing: 10) {
                                    Text(dsp.freqLabel(at: idx))
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(KlangTheme.textSecondary)
                                        .frame(width: 40, alignment: .leading)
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
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(KlangTheme.textPrimary)
                                        .frame(width: 42, alignment: .trailing)
                                        .monospacedDigit()
                                }
                            }
                        }
                        .padding(14)
                        .background(cardBg)
                    }

                    // Collapsible Advanced Controls + AutoEq / PC Profile Share
                    DisclosureGroup(isExpanded: $showAdvanced) {
                        VStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Button {
                                    showAutoEqSheet = true
                                } label: {
                                    Label("AutoEq / PC 가져오기", systemImage: "square.and.arrow.down")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(KlangTheme.surfaceLight)
                                        )
                                }
                                .buttonStyle(.plain)

                                Button {
                                    UIPasteboard.general.string = dsp.exportAPOProfile()
                                    copyFeedback = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                        copyFeedback = false
                                    }
                                } label: {
                                    Label(copyFeedback ? "복사됨!" : "PC용 EQ 복사", systemImage: copyFeedback ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(copyFeedback ? KlangTheme.accent : .white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(KlangTheme.surfaceLight)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            HStack {
                                Text("공간 폭 \(Int(round(dsp.stereoWidth * 100)))%")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(KlangTheme.textSecondary)
                                    .frame(width: 92, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { dsp.stereoWidth },
                                        set: { v in
                                            dsp.stereoWidth = v
                                            dsp.pushToBridge()
                                            dsp.saveState()
                                        }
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
                                    .frame(width: 92, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { dsp.lrBalance },
                                        set: { v in
                                            dsp.lrBalance = v
                                            dsp.pushToBridge()
                                            dsp.saveState()
                                        }
                                    ),
                                    in: -1.0...1.0,
                                    step: 0.05
                                )
                                .tint(KlangTheme.accent)
                            }
                        }
                        .padding(.top, 10)
                    } label: {
                        Text("고급 옵션 (AutoEq · PC 공유 · 공간 폭 · 밸런스)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(KlangTheme.textPrimary)
                    }
                    .padding(14)
                    .background(cardBg)
                    .tint(KlangTheme.textSecondary)
                }
                .padding(16)
            }
            .background(KlangTheme.canvas.ignoresSafeArea())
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
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(KlangTheme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(KlangTheme.hairline, lineWidth: 1)
            )
    }

    private func dspToggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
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
                        .fill(isOn.wrappedValue ? KlangTheme.accent.opacity(0.24) : KlangTheme.surfaceLight)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(isOn.wrappedValue ? KlangTheme.accent.opacity(0.65) : KlangTheme.hairline, lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private func balanceText(_ val: Double) -> String {
        let pct = Int(round(val * 100))
        if abs(pct) < 3 { return "밸런스 C" }
        return pct < 0 ? "밸런스 L \(abs(pct))%" : "밸런스 R \(pct)%"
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
                Text("autoeq.app 또는 PC용 Klang에서 복사한 Equalizer APO ParametricEQ 텍스트를 붙여넣으면 이어폰·헤드폰 전용 64비트 정밀 필터가 그대로 적용됩니다.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(KlangTheme.textSecondary)

                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(KlangTheme.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(KlangTheme.hairline, lineWidth: 1)
                            )
                    )
                    .frame(minHeight: 200)

                if !statusMsg.isEmpty {
                    Text(statusMsg)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isError ? Color(red: 1.0, green: 0.45, blue: 0.52) : Color(red: 0.55, green: 0.90, blue: 0.66))
                }

                HStack(spacing: 10) {
                    Button {
                        if let clip = UIPasteboard.general.string {
                            text = clip
                        }
                    } label: {
                        Label("클립보드 붙여넣기", systemImage: "doc.on.clipboard")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KlangTheme.surfaceLight)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        let res = dsp.importAutoEqProfile(text)
                        isError = !res.ok
                        statusMsg = res.message
                        if res.ok {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                dismiss()
                            }
                        }
                    } label: {
                        Text("적용하기")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(KlangTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .padding(16)
            .background(KlangTheme.canvas.ignoresSafeArea())
            .navigationTitle("AutoEq / PC EQ 가져오기")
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
