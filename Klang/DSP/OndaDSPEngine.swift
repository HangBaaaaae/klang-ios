import Foundation
import os

/// Thread-safe wrapper around Klang's pure C99 64-bit Studio DSP engine (`onda_dsp.c`).
/// Uses `os_unfair_lock` with `trylock` on the CoreAudio real-time thread so audio never blocks.
final class OndaDSPBridge {
    private var lock = os_unfair_lock_s()
    private var handle: UnsafeMutableRawPointer?
    private var sampleRate: Double = 44100.0
    private var lastFreqs: [Double] = EQPreset.isoFreqs
    private var lastBands: [Double] = Array(repeating: 0.0, count: 10)
    private var lastQs: [Double] = EQPreset.defaultQs
    private var lastKinds: [Int32] = EQPreset.defaultKinds
    private var lastPreamp: Double = 0.0
    private var activeDSP: Bool = true
    private var bypassCompare: Bool = false

    init() {
        handle = onda_eq_create()
    }

    deinit {
        os_unfair_lock_lock(&lock)
        if let h = handle {
            onda_eq_destroy(h)
            handle = nil
        }
        os_unfair_lock_unlock(&lock)
    }

    func updateSampleRate(_ sr: Double) {
        guard sr > 8000 else { return }
        os_unfair_lock_lock(&lock)
        if abs(sr - sampleRate) > 1.0 {
            sampleRate = sr
            reconfigureLocked()
        }
        os_unfair_lock_unlock(&lock)
    }

    func configure(
        enabled: Bool,
        bypass: Bool,
        freqs: [Double],
        bands: [Double],
        qs: [Double],
        kinds: [Int32],
        preamp: Double,
        autoLoudness: Bool,
        nightMode: Bool,
        vocalBoost: Bool,
        crossfeed: Bool,
        stereoWidth: Double,
        lrBalance: Double
    ) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard let h = handle else { return }

        lastFreqs = freqs
        lastBands = bands
        lastQs = qs
        lastKinds = kinds
        lastPreamp = preamp
        bypassCompare = bypass

        let hasAnyDSP = enabled || autoLoudness || nightMode || vocalBoost || crossfeed
            || abs(stereoWidth - 1.0) > 0.01 || abs(lrBalance) > 0.01
        activeDSP = hasAnyDSP && !bypass

        reconfigureLocked()
        onda_eq_set_modes(
            h,
            enabled ? 1 : 0,
            autoLoudness ? 1 : 0,
            nightMode ? 1 : 0,
            vocalBoost ? 1 : 0,
            crossfeed ? 1 : 0
        )
        onda_eq_set_spatial(h, stereoWidth, lrBalance)
    }

    private func reconfigureLocked() {
        guard let h = handle else { return }
        var freqs = lastFreqs
        var gains = lastBands
        var qs = lastQs
        var kinds = lastKinds
        let count = Int32(min(min(freqs.count, gains.count), min(qs.count, kinds.count)))
        freqs.withUnsafeBufferPointer { fp in
            gains.withUnsafeBufferPointer { gp in
                qs.withUnsafeBufferPointer { qp in
                    kinds.withUnsafeBufferPointer { kp in
                        onda_eq_configure_parametric(
                            h,
                            sampleRate,
                            lastPreamp,
                            fp.baseAddress,
                            gp.baseAddress,
                            qp.baseAddress,
                            kp.baseAddress,
                            count,
                            1 // 2.5ms Lookahead Limiter permanently ON
                        )
                    }
                }
            }
        }
    }

    func resetFiltersOnly() {
        os_unfair_lock_lock(&lock)
        if let h = handle {
            onda_eq_reset_filters_only(h)
        }
        os_unfair_lock_unlock(&lock)
    }

    func resetAll() {
        os_unfair_lock_lock(&lock)
        if let h = handle {
            onda_eq_reset(h)
        }
        os_unfair_lock_unlock(&lock)
    }

    func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frames: Int32) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard activeDSP, let h = handle else { return }
        _ = onda_eq_process_planar(h, left, right, frames, 1.0)
    }

    func processInterleaved(data: UnsafeMutablePointer<Float>, frames: Int32, channels: Int32) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard activeDSP, let h = handle else { return }
        _ = onda_eq_process(h, data, frames, channels, 1.0)
    }
}

private struct PersistedDSPState: Codable {
    var enabled: Bool
    var presetKey: String
    var freqs: [Double]?
    var bandsDB: [Double]
    var qs: [Double]?
    var kinds: [Int32]?
    var preampDB: Double
    var autoLoudness: Bool
    var nightMode: Bool
    var vocalBoost: Bool
    var crossfeed: Bool
    var stereoWidth: Double
    var lrBalance: Double
}

@MainActor
final class OndaDSPEngine: ObservableObject {
    let bridge = OndaDSPBridge()

    @Published var enabled: Bool = false
    @Published var bypassCompare: Bool = false
    @Published var presetKey: String = "flat"
    @Published var freqs: [Double] = EQPreset.isoFreqs
    @Published var bandsDB: [Double] = EQPreset.allPresets[0].bands
    @Published var qs: [Double] = EQPreset.allPresets[0].qs
    @Published var kinds: [Int32] = EQPreset.defaultKinds
    @Published var preampDB: Double = EQPreset.allPresets[0].preamp
    @Published var autoLoudness: Bool = false
    @Published var nightMode: Bool = false
    @Published var vocalBoost: Bool = false
    @Published var crossfeed: Bool = false
    @Published var stereoWidth: Double = 1.0
    @Published var lrBalance: Double = 0.0

    private let storageKey = "klang_dsp_state_v2"
    private var debouncedSaveTask: Task<Void, Never>?

    /// True only when at least one DSP stage is actually enabled (skips MTAudioProcessingTap when false!).
    var isProcessingActive: Bool {
        enabled || autoLoudness || nightMode || vocalBoost || crossfeed
            || abs(stereoWidth - 1.0) > 0.01 || abs(lrBalance) > 0.01
    }

    var activePresetLabel: String {
        if !enabled { return "EQ 끔" }
        if presetKey == "autoeq" { return "AutoEq" }
        if let p = EQPreset.allPresets.first(where: { $0.key == presetKey }) {
            return p.label
        }
        return "커스텀"
    }

    init() {
        loadState()
        pushToBridge()
    }

    func applyPreset(_ preset: EQPreset) {
        presetKey = preset.key
        freqs = EQPreset.isoFreqs
        bandsDB = preset.bands
        qs = preset.qs
        kinds = EQPreset.defaultKinds
        preampDB = preset.preamp
        stereoWidth = preset.stereoWidth
        enabled = true
        bypassCompare = false
        pushToBridge()
        saveState()
    }

    func setBand(_ index: Int, value: Double) {
        guard index >= 0 && index < bandsDB.count else { return }
        let clamped = max(-12.0, min(12.0, (value * 2.0).rounded() / 2.0))
        bandsDB[index] = clamped
        if presetKey != "autoeq" {
            presetKey = "custom"
        }
        let maxBoost = bandsDB.max() ?? 0.0
        preampDB = maxBoost > 0 ? -min(maxBoost + 0.5, 12.0) : 0.0
        pushToBridge()
        scheduleSaveState()
    }

    func scheduleSaveState() {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.saveState()
        }
    }

    func resetAll() {
        if let flat = EQPreset.allPresets.first(where: { $0.key == "flat" }) {
            applyPreset(flat)
        }
        enabled = false
        autoLoudness = false
        nightMode = false
        vocalBoost = false
        crossfeed = false
        stereoWidth = 1.0
        lrBalance = 0.0
        pushToBridge()
        saveState()
    }

    // MARK: - Equalizer APO / AutoEq Import & Export (100% compatible with PC Klang)

    func importAutoEqProfile(_ rawText: String) -> (ok: Bool, message: String) {
        var parsedPreamp: Double?
        var newFreqs: [Double] = []
        var newGains: [Double] = []
        var newQs: [Double] = []
        var newKinds: [Int32] = []

        let preampRx = try? NSRegularExpression(pattern: #"Preamp:\s*([+-]?\d+(?:\.\d+)?)\s*dB"#, options: [.caseInsensitive])
        let filterRx = try? NSRegularExpression(
            pattern: #"Filter\s+\d+:\s*ON\s+(PK|LSC|HSC|LS|HS|LP|HP|LPQ|HPQ)\s+Fc\s+(\d+(?:\.\d+)?)\s*Hz\s+Gain\s+([+-]?\d+(?:\.\d+)?)\s*dB(?:\s+Q\s+(\d+(?:\.\d+)?))?"#,
            options: [.caseInsensitive]
        )

        for rawLine in rawText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)

            if let m = preampRx?.firstMatch(in: line, range: range), m.range(at: 1).location != NSNotFound {
                parsedPreamp = Double(ns.substring(with: m.range(at: 1)))
                continue
            }

            if let m = filterRx?.firstMatch(in: line, range: range), newFreqs.count < 12 {
                let typeStr = ns.substring(with: m.range(at: 1)).uppercased()
                guard let fc = Double(ns.substring(with: m.range(at: 2))),
                      let gain = Double(ns.substring(with: m.range(at: 3))) else { continue }
                let qVal: Double
                if m.range(at: 4).location != NSNotFound, let parsedQ = Double(ns.substring(with: m.range(at: 4))) {
                    qVal = max(0.1, min(18.0, parsedQ))
                } else {
                    qVal = (typeStr.hasPrefix("LS") || typeStr.hasPrefix("HS")) ? 0.7071 : 1.414
                }

                let kind: Int32
                switch typeStr {
                case "LSC", "LS": kind = 1
                case "HSC", "HS": kind = 2
                case "LP", "LPQ": kind = 3
                case "HP", "HPQ": kind = 4
                default: kind = 0
                }

                newFreqs.append(max(20.0, min(20000.0, fc)))
                newGains.append(max(-15.0, min(15.0, gain)))
                newQs.append(qVal)
                newKinds.append(kind)
            }
        }

        guard !newFreqs.isEmpty else {
            return (false, "유효한 Equalizer APO / AutoEq 필터 줄을 찾지 못했습니다.")
        }

        freqs = newFreqs
        bandsDB = newGains
        qs = newQs
        kinds = newKinds
        if let p = parsedPreamp {
            preampDB = max(-15.0, min(6.0, p))
        } else {
            let maxBoost = newGains.max() ?? 0.0
            preampDB = maxBoost > 0 ? -min(maxBoost + 0.5, 12.0) : 0.0
        }
        presetKey = "autoeq"
        enabled = true
        bypassCompare = false
        pushToBridge()
        saveState()
        return (true, "AutoEq 프로파일 \(newFreqs.count)개 필터 적용 완료!")
    }

    func exportAPOProfile() -> String {
        var lines: [String] = []
        lines.append(String(format: "Preamp: %.1f dB", preampDB))
        let count = min(min(freqs.count, bandsDB.count), min(qs.count, kinds.count))
        for i in 0..<count {
            let typeStr: String
            switch kinds[i] {
            case 1: typeStr = "LSC"
            case 2: typeStr = "HSC"
            case 3: typeStr = "LPQ"
            case 4: typeStr = "HPQ"
            default: typeStr = "PK"
            }
            lines.append(String(
                format: "Filter %d: ON %@ Fc %.0f Hz Gain %.1f dB Q %.2f",
                i + 1, typeStr, freqs[i], bandsDB[i], qs[i]
            ))
        }
        return lines.joined(separator: "\n")
    }

    func freqLabel(at index: Int) -> String {
        guard index < freqs.count else { return "" }
        let hz = freqs[index]
        if hz >= 1000 {
            let k = hz / 1000.0
            return abs(k - k.rounded()) < 0.05 ? "\(Int(k.rounded()))K" : String(format: "%.1fK", k)
        }
        return "\(Int(hz.rounded()))"
    }

    func pushToBridge() {
        bridge.configure(
            enabled: enabled,
            bypass: bypassCompare,
            freqs: freqs,
            bands: bandsDB,
            qs: qs,
            kinds: kinds,
            preamp: preampDB,
            autoLoudness: autoLoudness,
            nightMode: nightMode,
            vocalBoost: vocalBoost,
            crossfeed: crossfeed,
            stereoWidth: stereoWidth,
            lrBalance: lrBalance
        )
    }

    func saveState() {
        let st = PersistedDSPState(
            enabled: enabled,
            presetKey: presetKey,
            freqs: freqs,
            bandsDB: bandsDB,
            qs: qs,
            kinds: kinds,
            preampDB: preampDB,
            autoLoudness: autoLoudness,
            nightMode: nightMode,
            vocalBoost: vocalBoost,
            crossfeed: crossfeed,
            stereoWidth: stereoWidth,
            lrBalance: lrBalance
        )
        if let data = try? JSONEncoder().encode(st) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func loadState() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let st = try? JSONDecoder().decode(PersistedDSPState.self, from: data) else {
            return
        }
        enabled = st.enabled
        presetKey = st.presetKey
        if !st.bandsDB.isEmpty {
            bandsDB = st.bandsDB
            freqs = (st.freqs?.count == st.bandsDB.count) ? st.freqs! : EQPreset.isoFreqs
            qs = (st.qs?.count == st.bandsDB.count) ? st.qs! : EQPreset.defaultQs
            kinds = (st.kinds?.count == st.bandsDB.count) ? st.kinds! : EQPreset.defaultKinds
        }
        preampDB = st.preampDB
        autoLoudness = st.autoLoudness
        nightMode = st.nightMode
        vocalBoost = st.vocalBoost
        crossfeed = st.crossfeed
        stereoWidth = st.stereoWidth
        lrBalance = st.lrBalance
    }
}
