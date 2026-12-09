import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

private struct PersistedPlaybackSession: Codable {
    let queue: [Track]
    let currentIndex: Int
    let currentTime: Double
    let isShuffled: Bool
    let repeatMode: RepeatMode
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    @Published var currentTrack: Track?
    @Published var queue: [Track] = []
    @Published var currentIndex: Int = -1
    @Published var isPlaying: Bool = false
    @Published var isLoading: Bool = false
    @Published var isPlayingOffline: Bool = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isShuffled: Bool = false {
        didSet { saveSession() }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { saveSession() }
    }
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?

    // User Preferences
    @Published var autoplayEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "klang_autoplay_enabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "klang_autoplay_enabled")
    }() {
        didSet { UserDefaults.standard.set(autoplayEnabled, forKey: "klang_autoplay_enabled") }
    }

    @Published var lyricFontScale: Double = {
        let v = UserDefaults.standard.double(forKey: "klang_lyric_font_scale")
        return v > 0.5 ? v : 1.0
    }() {
        didSet { UserDefaults.standard.set(lyricFontScale, forKey: "klang_lyric_font_scale") }
    }

    // Lyrics Multi-Candidate Selection, Translation & Per-Track Sync Offset
    @Published var lyricCandidates: [LyricCandidate] = []
    @Published var selectedLyrics: LyricCandidate?
    @Published var isLoadingLyrics: Bool = false
    @Published var lyricsOffsetSeconds: Double = 0.0
    @Published var showLyricsTranslation: Bool = false
    @Published var translatedLines: [String] = []
    @Published var isTranslatingLyrics: Bool = false

    // Sleep Timer
    @Published var sleepSecondsRemaining: Int?
    @Published var sleepAtEndOfTrack: Bool = false

    let dsp = OndaDSPEngine()
    private weak var library: LibraryStore?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatusCancellable: AnyCancellable?
    private var timeControlCancellable: AnyCancellable?
    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var prefetchItemTask: Task<Void, Never>?
    private var sleepTimer: Timer?
    private var artworkImage: UIImage?
    private var activeStream: ResolvedAudioStream?
    private var tapFallbackUsed: Bool = false
    private var streamRecoveryUsed: Bool = false
    private var pendingRestoredStart: Bool = false
    private var lastSessionSaveTime: Date = .distantPast

    /// Pre-built AVPlayerItem for the upcoming track so Next/auto-advance starts in <50ms!
    private var preparedNext: (videoId: String, stream: ResolvedAudioStream, item: AVPlayerItem)?

    private let lyricsChoiceKeyPrefix = "klang_lyr_choice_"
    private let lyricsOffsetKeyPrefix = "klang_lyr_offset_"
    private let sessionFileURL: URL

    var sleepTimerBadgeText: String? {
        if sleepAtEndOfTrack { return "이 곡 후 종료" }
        guard let sec = sleepSecondsRemaining, sec > 0 else { return nil }
        let m = sec / 60
        let s = sec % 60
        return String(format: "%d:%02d", m, s)
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.sessionFileURL = docs.appendingPathComponent("klang_player_session_v1.json")

        // Instant playback start (avoid 1-2s conservative AVFoundation stalling wait!)
        player.automaticallyWaitsToMinimizeStalling = false
        configureAudioSession()
        configureRemoteCommands()
        observeTime()
        observeTimeControlStatus()
        observeEndOfTrack()
        observeAudioInterruptions()
        restoreSession()
    }

    func attachLibrary(_ store: LibraryStore) {
        self.library = store
    }

    // MARK: - Playback API

    func play(track: Track, inList list: [Track]? = nil) {
        pendingRestoredStart = false
        if let list, !list.isEmpty {
            queue = list
            if let idx = list.firstIndex(where: { $0.videoId == track.videoId }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
        } else {
            queue = [track]
            currentIndex = 0
            Task { [weak self] in
                let related = await InnertubeService.shared.fetchRadioQueue(seedVideoId: track.videoId, seedArtist: track.artist)
                guard let self, self.currentTrack?.videoId == track.videoId, !related.isEmpty else { return }
                let existing = Set(self.queue.map(\.videoId))
                self.queue.append(contentsOf: related.filter { !existing.contains($0.videoId) })
                self.saveSession()
                self.prefetchUpcoming()
            }
        }
        startTrack(track)
    }

    func playAt(index: Int) {
        guard index >= 0 && index < queue.count else { return }
        pendingRestoredStart = false
        currentIndex = index
        startTrack(queue[index])
    }

    func playShuffled(_ list: [Track]) {
        guard !list.isEmpty else { return }
        pendingRestoredStart = false
        let shuffled = list.shuffled()
        isShuffled = true
        queue = shuffled
        currentIndex = 0
        startTrack(shuffled[0])
    }

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        // If restored from previous app session, resolve and start from saved position on first play tap!
        if pendingRestoredStart || player.currentItem == nil {
            let resumeSec = currentTime
            pendingRestoredStart = false
            startTrack(track, seekToAfterStart: resumeSec > 1.5 ? resumeSec : nil)
            return
        }
        if isPlaying {
            player.pause()
            isPlaying = false
            saveSession(force: true)
        } else {
            activateAudioSession()
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
        updateNowPlayingInfo()
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = max(0.5, min(2.0, rate))
        playbackRate = clamped
        player.currentItem?.audioTimePitchAlgorithm = abs(clamped - 1.0) > 0.01 ? .timeDomain : .spectral
        if isPlaying {
            player.rate = clamped
        }
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        if pendingRestoredStart {
            currentTime = clamped
            saveSession(force: true)
            return
        }
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        dsp.bridge.resetFiltersOnly()
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = clamped
                self?.updateNowPlayingInfo()
                self?.saveSession()
            }
        }
    }

    func nextTrack(userInitiated: Bool = true) {
        if !userInitiated && sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            player.pause()
            isPlaying = false
            updateNowPlayingInfo()
            saveSession(force: true)
            return
        }
        guard !queue.isEmpty else { return }
        if !userInitiated && repeatMode == .one {
            seek(to: 0)
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
            return
        }
        if isShuffled && queue.count > 1 {
            var nextIdx = Int.random(in: 0..<queue.count)
            if nextIdx == currentIndex {
                nextIdx = (currentIndex + 1) % queue.count
            }
            playAt(index: nextIdx)
            return
        }
        let nextIdx = currentIndex + 1
        if nextIdx < queue.count {
            playAt(index: nextIdx)
        } else if repeatMode == .all {
            playAt(index: 0)
        } else if !userInitiated && autoplayEnabled, let seed = currentTrack {
            // Seamless Autoplay: fetch related songs when reaching the end of the queue!
            isLoading = true
            Task { [weak self] in
                guard let self else { return }
                let related = await InnertubeService.shared.fetchRadioQueue(seedVideoId: seed.videoId, seedArtist: seed.artist)
                let existing = Set(self.queue.map(\.videoId))
                let fresh = related.filter { !existing.contains($0.videoId) }
                if !fresh.isEmpty {
                    let startIdx = self.queue.count
                    self.queue.append(contentsOf: fresh)
                    self.playAt(index: startIdx)
                    ToastManager.shared.show("비슷한 곡을 자동으로 이어서 재생합니다", icon: "infinity")
                } else {
                    self.isLoading = false
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                }
            }
        } else if !userInitiated {
            isPlaying = false
            updateNowPlayingInfo()
            saveSession(force: true)
        }
    }

    func previousTrack() {
        if currentTime > 3.5 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        let prevIdx = currentIndex - 1
        if prevIdx >= 0 {
            playAt(index: prevIdx)
        } else if repeatMode == .all {
            playAt(index: queue.count - 1)
        } else {
            seek(to: 0)
        }
    }

    // MARK: - Queue Editing (Bug-Free Index Management!)

    func appendToQueue(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
        } else if !queue.contains(where: { $0.videoId == track.videoId }) {
            queue.append(track)
            saveSession(force: true)
            prefetchUpcoming()
        }
    }

    func playNext(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        let curId = currentTrack?.videoId
        if track.videoId == curId { return }
        queue.removeAll { $0.videoId == track.videoId }
        // CRITICAL FIX: Recalculate currentIndex after removing an item that may have been BEFORE currentIndex!
        if let curId, let refreshedIdx = queue.firstIndex(where: { $0.videoId == curId }) {
            currentIndex = refreshedIdx
        }
        let insertIdx = min(max(0, currentIndex + 1), queue.count)
        queue.insert(track, at: insertIdx)
        preparedNext = nil
        saveSession(force: true)
        prefetchUpcoming()
    }

    func removeFromQueue(at index: Int) {
        guard index >= 0 && index < queue.count else { return }
        if index == currentIndex {
            queue.remove(at: index)
            if queue.isEmpty {
                player.pause()
                player.replaceCurrentItem(with: nil)
                currentTrack = nil
                currentIndex = -1
                isPlaying = false
                updateNowPlayingInfo()
            } else {
                let nextIdx = min(index, queue.count - 1)
                playAt(index: nextIdx)
            }
        } else {
            queue.remove(at: index)
            if index < currentIndex {
                currentIndex -= 1
            }
        }
        preparedNext = nil
        saveSession(force: true)
        prefetchUpcoming()
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let curId = currentTrack?.videoId
        queue.move(fromOffsets: source, toOffset: destination)
        if let curId, let refreshedIdx = queue.firstIndex(where: { $0.videoId == curId }) {
            currentIndex = refreshedIdx
        }
        preparedNext = nil
        saveSession(force: true)
        prefetchUpcoming()
    }

    func clearUpcomingQueue() {
        guard let cur = currentTrack else {
            queue.removeAll()
            currentIndex = -1
            saveSession(force: true)
            return
        }
        queue = [cur]
        currentIndex = 0
        preparedNext = nil
        saveSession(force: true)
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int) {
        cancelSleepTimer()
        guard minutes > 0 else { return }
        sleepSecondsRemaining = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let rem = self.sleepSecondsRemaining else { return }
                if rem <= 1 {
                    self.cancelSleepTimer()
                    self.player.pause()
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                    self.saveSession(force: true)
                } else {
                    self.sleepSecondsRemaining = rem - 1
                }
            }
        }
    }

    func setSleepAtEndOfTrack() {
        cancelSleepTimer()
        sleepAtEndOfTrack = true
    }

    func cancelSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepSecondsRemaining = nil
        sleepAtEndOfTrack = false
    }

    // MARK: - Lyrics Sync Offset, Candidate Picker & Korean Translation

    func adjustLyricsOffset(by delta: Double) {
        guard let vid = currentTrack?.videoId else { return }
        let next = ((lyricsOffsetSeconds + delta) * 10.0).rounded() / 10.0
        lyricsOffsetSeconds = max(-5.0, min(5.0, next))
        UserDefaults.standard.set(lyricsOffsetSeconds, forKey: lyricsOffsetKeyPrefix + vid)
    }

    func resetLyricsOffset() {
        guard let vid = currentTrack?.videoId else { return }
        lyricsOffsetSeconds = 0.0
        UserDefaults.standard.removeObject(forKey: lyricsOffsetKeyPrefix + vid)
    }

    func selectLyricCandidate(_ candidate: LyricCandidate) {
        selectedLyrics = candidate
        translatedLines = []
        if let vid = currentTrack?.videoId {
            UserDefaults.standard.set(candidate.id, forKey: lyricsChoiceKeyPrefix + vid)
        }
        runTranslationIfNeeded()
    }

    func searchLyricsManually(query: String) {
        guard let track = currentTrack else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isLoadingLyrics = true
        lyricsTask?.cancel()
        lyricsTask = Task { [weak self] in
            let list = await LyricsService.shared.fetchCandidates(for: track, customQuery: trimmed)
            guard !Task.isCancelled else { return }
            self?.lyricCandidates = list
            if let first = list.first {
                self?.selectedLyrics = first
                self?.translatedLines = []
                self?.runTranslationIfNeeded()
            }
            self?.isLoadingLyrics = false
        }
    }

    func toggleLyricsTranslation() {
        showLyricsTranslation.toggle()
        if showLyricsTranslation {
            runTranslationIfNeeded()
        }
    }

    private func runTranslationIfNeeded() {
        guard showLyricsTranslation,
              let lyr = selectedLyrics,
              lyr.isSynced,
              lyr.needsKoreanTranslation else { return }

        translateTask?.cancel()
        isTranslatingLyrics = true
        let lines = lyr.syncedLines.map(\.text)
        let cid = lyr.id
        translateTask = Task { [weak self] in
            let tr = await LyricsService.shared.translateLinesToKorean(candidateId: cid, lines: lines)
            guard !Task.isCancelled else { return }
            self?.translatedLines = tr
            self?.isTranslatingLyrics = false
        }
    }

    var liveLyricPreviewPair: (current: String, next: String)? {
        guard let lyr = selectedLyrics, lyr.isSynced else { return nil }
        let t = currentTime + lyricsOffsetSeconds
        var activeIdx: Int?
        for (idx, line) in lyr.syncedLines.enumerated() {
            if line.timeSeconds <= t + 0.12 {
                activeIdx = idx
            } else {
                break
            }
        }
        if let idx = activeIdx {
            let cur = lyr.syncedLines[idx].text
            let nxt = (idx + 1 < lyr.syncedLines.count) ? lyr.syncedLines[idx + 1].text : ""
            return (cur, nxt)
        }
        if let first = lyr.syncedLines.first {
            return ("", first.text)
        }
        return nil
    }

    // MARK: - Core Streaming (Instant Pre-Warmed Item + Offline-First + Expired Stream Auto-Recovery)

    private func startTrack(_ track: Track, seekToAfterStart: Double? = nil) {
        playTask?.cancel()
        lyricsTask?.cancel()
        translateTask?.cancel()
        prefetchItemTask?.cancel()

        currentTrack = track
        errorMessage = nil
        isLoading = true
        isPlayingOffline = false
        currentTime = seekToAfterStart ?? 0
        duration = Double(track.durationSeconds)
        artworkImage = nil
        lyricCandidates = []
        selectedLyrics = nil
        translatedLines = []
        isTranslatingLyrics = false
        lyricsOffsetSeconds = UserDefaults.standard.double(forKey: lyricsOffsetKeyPrefix + track.videoId)
        library?.recordPlay(track)

        activateAudioSession()
        updateNowPlayingInfo()
        loadArtworkForLockScreen(track)
        loadLyricsForTrack(track)
        saveSession(force: true)

        let bridge = dsp.bridge
        let rate = playbackRate
        let useDSP = dsp.isProcessingActive
        tapFallbackUsed = false
        streamRecoveryUsed = false
        activeStream = nil
        itemStatusCancellable?.cancel()

        // FAST PATH 1: If we already pre-warmed the exact AVPlayerItem for this next track -> <50ms INSTANT!
        if seekToAfterStart == nil,
           let pre = preparedNext,
           pre.videoId == track.videoId {
            preparedNext = nil
            activeStream = pre.stream
            if let realDur = pre.stream.durationSeconds, realDur > 1 {
                duration = realDur
            }
            isPlayingOffline = pre.stream.url.isFileURL
            activatePreparedItem(pre.item, stream: pre.stream, rate: rate, attachTap: useDSP, bridge: bridge, videoId: track.videoId, seekTo: nil)
            prefetchUpcoming()
            return
        }
        preparedNext = nil

        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved: ResolvedAudioStream
                if let local = OfflineDownloadManager.shared.localFileURL(for: track.videoId) {
                    resolved = ResolvedAudioStream(
                        url: local,
                        userAgent: "",
                        durationSeconds: track.durationSeconds > 0 ? Double(track.durationSeconds) : nil,
                        contentLength: nil
                    )
                    self.isPlayingOffline = true
                } else {
                    resolved = try await StreamResolver.shared.resolveAudio(videoId: track.videoId)
                    self.isPlayingOffline = false
                }
                guard !Task.isCancelled else { return }
                self.activeStream = resolved
                if let realDur = resolved.durationSeconds, realDur > 1 {
                    self.duration = realDur
                }
                let item = self.makePlayerItem(stream: resolved, rate: rate)
                self.activatePreparedItem(item, stream: resolved, rate: rate, attachTap: useDSP, bridge: bridge, videoId: track.videoId, seekTo: seekToAfterStart)
                self.prefetchUpcoming()
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.isPlaying = false
                self.errorMessage = "스트림 추출 실패 (\(error.localizedDescription))"
                await StreamResolver.shared.invalidate(videoId: track.videoId)
            }
        }
    }

    private func makePlayerItem(stream: ResolvedAudioStream, rate: Float) -> AVPlayerItem {
        var opts: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: false]
        if !stream.userAgent.isEmpty {
            opts[AVURLAssetHTTPUserAgentKey] = stream.userAgent
        }
        let asset = AVURLAsset(url: stream.url, options: opts)
        let item = AVPlayerItem(asset: asset)
        // Ultra-fast 1.5s initial buffer for crisp start latency
        item.preferredForwardBufferDuration = 1.5
        if let realDur = stream.durationSeconds, realDur > 1 {
            item.forwardPlaybackEndTime = CMTime(seconds: realDur, preferredTimescale: 600)
        }
        item.audioTimePitchAlgorithm = abs(rate - 1.0) > 0.01 ? .timeDomain : .spectral
        return item
    }

    private func activatePreparedItem(
        _ item: AVPlayerItem,
        stream: ResolvedAudioStream,
        rate: Float,
        attachTap: Bool,
        bridge: OndaDSPBridge,
        videoId: String,
        seekTo: Double?
    ) {
        guard currentTrack?.videoId == videoId else { return }

        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, self.currentTrack?.videoId == videoId else { return }
                if status == .readyToPlay {
                    self.isLoading = false
                    self.errorMessage = nil
                    if let target = seekTo, target > 1.0 {
                        let cm = CMTime(seconds: target, preferredTimescale: 600)
                        self.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    self.updateNowPlayingInfo()
                } else if status == .failed {
                    if attachTap && !self.tapFallbackUsed, let st = self.activeStream {
                        self.tapFallbackUsed = true
                        let fallbackItem = self.makePlayerItem(stream: st, rate: self.playbackRate)
                        self.activatePreparedItem(fallbackItem, stream: st, rate: self.playbackRate, attachTap: false, bridge: bridge, videoId: videoId, seekTo: self.currentTime)
                    } else if !self.isPlayingOffline && !self.streamRecoveryUsed {
                        // Automatic expired-URL recovery (e.g. after long background pause!)
                        self.streamRecoveryUsed = true
                        let resumeSec = self.currentTime
                        self.isLoading = true
                        Task { [weak self] in
                            guard let self else { return }
                            await StreamResolver.shared.invalidate(videoId: videoId, resetVisitorToken: true)
                            guard let fresh = try? await StreamResolver.shared.resolveAudio(videoId: videoId),
                                  self.currentTrack?.videoId == videoId else {
                                self.isLoading = false
                                self.isPlaying = false
                                let detail = item.error?.localizedDescription ?? "알 수 없는 오류"
                                self.errorMessage = "재생 오류: \(detail)"
                                return
                            }
                            self.activeStream = fresh
                            let retryItem = self.makePlayerItem(stream: fresh, rate: self.playbackRate)
                            self.activatePreparedItem(retryItem, stream: fresh, rate: self.playbackRate, attachTap: self.dsp.isProcessingActive, bridge: bridge, videoId: videoId, seekTo: resumeSec > 1.0 ? resumeSec : nil)
                        }
                    } else {
                        self.isLoading = false
                        self.isPlaying = false
                        let detail = item.error?.localizedDescription ?? "알 수 없는 오류"
                        self.errorMessage = "재생 오류: \(detail)"
                    }
                }
            }

        if attachTap {
            bridge.resetAll()
        }
        player.replaceCurrentItem(with: item)
        player.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlayingInfo()

        // ONLY attach CoreAudio MTAudioProcessingTap when user actually enabled DSP/EQ!
        // Saves CPU, battery, and eliminates extra header range-request latency!
        if attachTap {
            let asset = item.asset
            Task { [weak self] in
                guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else { return }
                guard let self, self.currentTrack?.videoId == videoId, self.player.currentItem === item else { return }
                AudioTapProcessor.attach(to: item, track: audioTrack, bridge: bridge)
            }
        }
    }

    /// Dual prefetch (+1 and +2) AND pre-warm the +1 AVPlayerItem for <50ms instant track transitions!
    private func prefetchUpcoming() {
        prefetchItemTask?.cancel()
        let nextIdx1 = currentIndex + 1
        guard nextIdx1 >= 0 && nextIdx1 < queue.count else { return }
        let nextTrack1 = queue[nextIdx1]

        // Also prefetch +2 stream URL in background
        if currentIndex + 2 < queue.count {
            let vid2 = queue[currentIndex + 2].videoId
            if OfflineDownloadManager.shared.localFileURL(for: vid2) == nil {
                Task.detached(priority: .utility) {
                    _ = try? await StreamResolver.shared.resolveAudio(videoId: vid2)
                }
            }
        }

        let rate = playbackRate
        prefetchItemTask = Task { [weak self] in
            guard let self else { return }
            let resolved: ResolvedAudioStream?
            if let local = OfflineDownloadManager.shared.localFileURL(for: nextTrack1.videoId) {
                resolved = ResolvedAudioStream(
                    url: local,
                    userAgent: "",
                    durationSeconds: nextTrack1.durationSeconds > 0 ? Double(nextTrack1.durationSeconds) : nil,
                    contentLength: nil
                )
            } else {
                resolved = try? await StreamResolver.shared.resolveAudio(videoId: nextTrack1.videoId)
            }
            guard !Task.isCancelled, let stream = resolved else { return }
            let preItem = self.makePlayerItem(stream: stream, rate: rate)
            self.preparedNext = (videoId: nextTrack1.videoId, stream: stream, item: preItem)
        }
    }

    private func loadLyricsForTrack(_ track: Track) {
        isLoadingLyrics = true
        let savedChoiceId = UserDefaults.standard.string(forKey: lyricsChoiceKeyPrefix + track.videoId)
        lyricsTask = Task { [weak self] in
            let list = await LyricsService.shared.fetchCandidates(for: track)
            guard !Task.isCancelled else { return }
            self?.lyricCandidates = list
            if let savedChoiceId, let matched = list.first(where: { $0.id == savedChoiceId }) {
                self?.selectedLyrics = matched
            } else {
                self?.selectedLyrics = list.first
            }
            self?.isLoadingLyrics = false
            self?.runTranslationIfNeeded()
        }
    }

    // MARK: - Session Persistence (Restores Last Track & Queue on Relaunch!)

    private func saveSession(force: Bool = false) {
        let now = Date()
        if !force && now.timeIntervalSince(lastSessionSaveTime) < 4.0 { return }
        lastSessionSaveTime = now
        guard !queue.isEmpty, currentIndex >= 0, currentIndex < queue.count else {
            try? FileManager.default.removeItem(at: sessionFileURL)
            return
        }
        let cappedQueue = Array(queue.prefix(120))
        let safeIdx = min(currentIndex, cappedQueue.count - 1)
        let session = PersistedPlaybackSession(
            queue: cappedQueue,
            currentIndex: safeIdx,
            currentTime: currentTime,
            isShuffled: isShuffled,
            repeatMode: repeatMode
        )
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: sessionFileURL, options: .atomic)
        }
    }

    private func restoreSession() {
        guard let data = try? Data(contentsOf: sessionFileURL),
              let session = try? JSONDecoder().decode(PersistedPlaybackSession.self, from: data),
              !session.queue.isEmpty,
              session.currentIndex >= 0,
              session.currentIndex < session.queue.count else { return }
        queue = session.queue
        currentIndex = session.currentIndex
        currentTrack = session.queue[session.currentIndex]
        currentTime = session.currentTime
        duration = Double(session.queue[session.currentIndex].durationSeconds)
        isShuffled = session.isShuffled
        repeatMode = session.repeatMode
        pendingRestoredStart = true
        if let track = currentTrack {
            loadLyricsForTrack(track)
            // Warm up stream URL in background so tapping Play is instant!
            Task.detached(priority: .utility) {
                await StreamResolver.shared.prefetch(videoIds: [track.videoId], limit: 1)
            }
        }
    }

    // MARK: - iOS Background Audio, Lock Screen & AirPods Controls

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func configureRemoteCommands() {
        let cmd = MPRemoteCommandCenter.shared()

        cmd.playCommand.isEnabled = true
        cmd.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }

        cmd.pauseCommand.isEnabled = true
        cmd.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }

        cmd.togglePlayPauseCommand.isEnabled = true
        cmd.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        cmd.nextTrackCommand.isEnabled = true
        cmd.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack(userInitiated: true) }
            return .success
        }

        cmd.previousTrackCommand.isEnabled = true
        cmd.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }

        cmd.changePlaybackPositionCommand.isEnabled = true
        cmd.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = posEvent.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album.isEmpty ? "Klang" : track.album,
            MPMediaItemPropertyPlaybackDuration: max(duration, Double(track.durationSeconds)),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
        ]
        if let img = artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtworkForLockScreen(_ track: Track) {
        guard let url = track.highResArtworkURL else { return }
        // Instant 0ms cache hit if already loaded on screen!
        if let cached = ArtworkMemoryCache.shared.image(for: url) {
            self.artworkImage = cached
            self.updateNowPlayingInfo()
            return
        }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let img = UIImage(data: data) else { return }
            ArtworkMemoryCache.shared.set(img, for: url)
            guard let self, self.currentTrack?.videoId == track.videoId else { return }
            self.artworkImage = img
            self.updateNowPlayingInfo()
        }
    }

    // MARK: - Observers

    private func observeTime() {
        // 0.10s cadence for razor-sharp K-POP / rap synced lyrics at 120Hz ProMotion!
        let interval = CMTime(seconds: 0.10, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.pendingRestoredStart else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                }
                if let realDur = self.activeStream?.durationSeconds, realDur > 1 {
                    self.duration = realDur
                } else if let itemDur = self.player.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
                    self.duration = itemDur
                }
                self.saveSession(force: false)
            }
        }
    }

    private func observeTimeControlStatus() {
        timeControlCancellable = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, !self.pendingRestoredStart else { return }
                switch status {
                case .playing:
                    self.isPlaying = true
                    self.isLoading = false
                    self.updateNowPlayingInfo()
                case .waitingToPlayAtSpecifiedRate:
                    if self.player.currentItem != nil {
                        self.isLoading = true
                    }
                case .paused:
                    if self.player.currentItem?.status == .readyToPlay {
                        self.isPlaying = false
                        self.isLoading = false
                        self.updateNowPlayingInfo()
                    }
                @unknown default:
                    break
                }
            }
    }

    private func observeEndOfTrack() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in
                guard let self,
                      let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem else { return }
                self.nextTrack(userInitiated: false)
            }
        }
    }

    private func observeAudioInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == .began {
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                    self.saveSession(force: true)
                } else if type == .ended,
                          let optVal = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                          AVAudioSession.InterruptionOptions(rawValue: optVal).contains(.shouldResume) {
                    self.activateAudioSession()
                    self.player.playImmediately(atRate: self.playbackRate)
                    self.isPlaying = true
                    self.updateNowPlayingInfo()
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: reasonVal) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in
                self?.player.pause()
                self?.isPlaying = false
                self?.updateNowPlayingInfo()
                self?.saveSession(force: true)
            }
        }
    }
}
