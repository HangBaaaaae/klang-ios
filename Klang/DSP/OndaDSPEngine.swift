import Foundation
import os

/// Thread-safe wrapper around Klang's pure C99 64-bit Studio DSP engine (`onda_dsp.c`).
/// Uses `os_unfair_lock` with `trylock` on the CoreAudio real-time thread so audio never blocks.
final class OndaDSPBridge {
    private var lock = os_unfair_lock_s()
    private var handle: UnsafeMutableRawPointer?
    private var sampleRate: Double = 44100.0
    private var lastBands: [Double] = Array(repeating: 0.0, count: 10)
    private var lastQs: [Double] = EQPreset.defaultQs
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
        bands: [Double],
        qs: [Double],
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

        lastBands = bands
        lastQs = qs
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
        var freqs = EQPreset.isoFreqs
        var gains = lastBands
        var qs = lastQs
        var kinds = EQPreset.defaultKinds
        let count = Int32(min(freqs.count, gains.count))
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
                            1 // 2.5ms Lookahead Limiter permanently ON for zero clipping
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

    /// Real-time audio thread callback (planar float32). Never blocks.
    func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frames: Int32) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard activeDSP, let h = handle else { return }
        _ = onda_eq_process_planar(h, left, right, frames, 1.0)
    }

    /// Real-time audio thread callback (interleaved float32). Never blocks.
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
    var bandsDB: [Double]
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

    @Published var enabled: Bool = true
    @Published var bypassCompare: Bool = false
    @Published var presetKey: String = "harman"
    @Published var bandsDB: [Double] = EQPreset.allPresets[1].bands
    @Published var qs: [Double] = EQPreset.allPresets[1].qs
    @Published var preampDB: Double = EQPreset.allPresets[1].preamp
    @Published var autoLoudness: Bool = true
    @Published var nightMode: Bool = false
    @Published var vocalBoost: Bool = false
    @Published var crossfeed: Bool = false
    @Published var stereoWidth: Double = 1.0
    @Published var lrBalance: Double = 0.0

    private let storageKey = "klang_dsp_state_v1"

    var activePresetLabel: String {
        if !enabled { return "EQ 끔" }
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
        bandsDB = preset.bands
        qs = preset.qs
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
        presetKey = "custom"
        // Auto-preamp headroom protection
        let maxBoost = bandsDB.max() ?? 0.0
        preampDB = maxBoost > 0 ? -min(maxBoost + 0.5, 12.0) : 0.0
        pushToBridge()
        saveState()
    }

    func resetAll() {
        if let flat = EQPreset.allPresets.first(where: { $0.key == "flat" }) {
            applyPreset(flat)
        }
        nightMode = false
        vocalBoost = false
        crossfeed = false
        stereoWidth = 1.0
        lrBalance = 0.0
        pushToBridge()
        saveState()
    }

    func pushToBridge() {
        bridge.configure(
            enabled: enabled,
            bypass: bypassCompare,
            bands: bandsDB,
            qs: qs,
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
            bandsDB: bandsDB,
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
        if st.bandsDB.count == 10 { bandsDB = st.bandsDB }
        if let p = EQPreset.allPresets.first(where: { $0.key == st.presetKey }) {
            qs = p.qs
        } else {
            qs = EQPreset.defaultQs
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
