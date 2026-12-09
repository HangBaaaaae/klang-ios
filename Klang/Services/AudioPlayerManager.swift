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

    /// Crossfade duration in seconds (0 = off / gapless, 3 = 3s, 5 = 5s)
    @Published var crossfadeSeconds: Double = {
        UserDefaults.standard.double(forKey: "klang_crossfade_seconds")
    }() {
        didSet { UserDefaults.standard.set(crossfadeSeconds, forKey: "klang_crossfade_seconds") }
    }

    // Lyrics Multi-Candidate Selection, Translation, SponsorBlock MV Intro Offset & Manual Sync Offset
    @Published var lyricCandidates: [LyricCandidate] = []
    @Published var selectedLyrics: LyricCandidate?
    @Published var isLoadingLyrics: Bool = false
    @Published var lyricsOffsetSeconds: Double = 0.0
    @Published var autoIntroOffsetSeconds: Double = 0.0
    @Published var showLyricsTranslation: Bool = false
    @Published var translatedLines: [String] = []
    @Published var isTranslatingLyrics: Bool = false

    // Sleep Timer
    @Published var sleepSecondsRemaining: Int?
    @Published var sleepAtEndOfTrack: Bool = false

    let dsp = OndaDSPEngine()
    private weak var library: LibraryStore?

    // Dual-Deck AVPlayer for true 0ms Gapless & Equal-Power Crossfade!
    private var activePlayer = AVPlayer()
    private var standbyPlayer = AVPlayer()
    private var timeObserver: Any?
    private weak var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var itemStatusCancellable: AnyCancellable?
    private var timeControlCancellable: AnyCancellable?

    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var prefetchItemTask: Task<Void, Never>?
    private var crossfadeTask: Task<Void, Never>?
    private var isCrossfading: Bool = false

    private var sleepTimer: Timer?
    private var artworkImage: UIImage?
    private var activeStream: ResolvedAudioStream?
    private var tapFallbackUsed: Bool = false
    private var streamRecoveryUsed: Bool = false
    private var pendingRestoredStart: Bool = false
    private var lastSessionSaveTime: Date = .distantPast

    /// Pre-built AVPlayerItem for the upcoming track so Next/Crossfade starts in <50ms!
    private var preparedNext: (videoId: String, stream: ResolvedAudioStream, item: AVPlayerItem)?

    private let lyricsChoiceKeyPrefix = "klang_lyr_choice_"
    private let lyricsOffsetKeyPrefix = "klang_lyr_offset_"
    private let sessionFileURL: URL

    /// Effective timestamp for synced & syllable karaoke lyrics (combines manual offset + SponsorBlock MV intro alignment).
    var effectiveLyricTime: Double {
        max(0, currentTime + lyricsOffsetSeconds - autoIntroOffsetSeconds)
    }

    /// The next track that will play in sequence (used for Cover Mode subtle "Next Up" hint).
    var upcomingTrack: Track? {
        guard !queue.isEmpty, currentIndex >= 0 else { return nil }
        let nextIdx = currentIndex + 1
        if nextIdx < queue.count { return queue[nextIdx] }
        if repeatMode == .all { return queue.first }
        return nil
    }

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

        activePlayer.automaticallyWaitsToMinimizeStalling = false
        standbyPlayer.automaticallyWaitsToMinimizeStalling = false

        configureAudioSession()
        configureRemoteCommands()
        attachObserversToActivePlayer()
        observeEndOfTrack()
        observeAudioInterruptions()
        restoreSession()

        NetworkMonitor.shared.registerReconnectHandler { [weak self] in
            self?.recoverAfterNetworkReconnect()
        }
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

    /// Starts an infinite radio station seeded from the selected track!
    func startRadio(from track: Track) {
        pendingRestoredStart = false
        isShuffled = false
        queue = [track]
        currentIndex = 0
        startTrack(track)
        Task { [weak self] in
            let related = await InnertubeService.shared.fetchRadioQueue(seedVideoId: track.videoId, seedArtist: track.artist)
            guard let self, self.currentTrack?.videoId == track.videoId, !related.isEmpty else { return }
            let existing = Set(self.queue.map(\.videoId))
            let fresh = related.filter { !existing.contains($0.videoId) }
            if !fresh.isEmpty {
                self.queue.append(contentsOf: fresh)
                self.saveSession(force: true)
                self.prefetchUpcoming()
            }
        }
    }

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        if pendingRestoredStart || activePlayer.currentItem == nil {
            let resumeSec = currentTime
            pendingRestoredStart = false
            startTrack(track, seekToAfterStart: resumeSec > 1.5 ? resumeSec : nil)
            return
        }
        if isPlaying {
            cancelCrossfade()
            activePlayer.pause()
            isPlaying = false
            saveSession(force: true)
        } else {
            activateAudioSession()
            if activePlayer.volume < 0.05 { activePlayer.volume = 1.0 }
            activePlayer.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
        updateNowPlayingInfo()
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = max(0.5, min(2.0, rate))
        playbackRate = clamped
        activePlayer.currentItem?.audioTimePitchAlgorithm = abs(clamped - 1.0) > 0.01 ? .timeDomain : .spectral
        if isPlaying {
            activePlayer.rate = clamped
        }
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        cancelCrossfade()
        if pendingRestoredStart {
            currentTime = clamped
            saveSession(force: true)
            return
        }
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        dsp.bridge.resetFiltersOnly()
        activePlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = clamped
                self?.updateNowPlayingInfo()
                self?.saveSession()
            }
        }
    }

    private func computeNextIndex(userInitiated: Bool) -> Int? {
        guard !queue.isEmpty else { return nil }
        if isShuffled && queue.count > 1 {
            var nextIdx = Int.random(in: 0..<queue.count)
            if nextIdx == currentIndex {
                nextIdx = (currentIndex + 1) % queue.count
            }
            return nextIdx
        }
        let nextIdx = currentIndex + 1
        if nextIdx < queue.count {
            return nextIdx
        } else if repeatMode == .all {
            return 0
        }
        return nil
    }

    func nextTrack(userInitiated: Bool = true) {
        cancelCrossfade()
        if !userInitiated && sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            activePlayer.pause()
            isPlaying = false
            updateNowPlayingInfo()
            saveSession(force: true)
            return
        }
        guard !queue.isEmpty else { return }
        if !userInitiated && repeatMode == .one {
            seek(to: 0)
            activePlayer.playImmediately(atRate: playbackRate)
            isPlaying = true
            return
        }
        if let targetIdx = computeNextIndex(userInitiated: userInitiated) {
            playAt(index: targetIdx)
        } else if !userInitiated && autoplayEnabled, let seed = currentTrack {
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
        cancelCrossfade()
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

    // MARK: - Queue Editing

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
                cancelCrossfade()
                activePlayer.pause()
                activePlayer.replaceCurrentItem(with: nil)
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

    // MARK: - Sleep Timer with Smooth 15-Second Volume Fadeout

    func setSleepTimer(minutes: Int) {
        cancelSleepTimer()
        guard minutes > 0 else { return }
        sleepSecondsRemaining = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let rem = self.sleepSecondsRemaining else { return }
                if rem <= 1 {
                    self.cancelSleepTimer()
                    self.activePlayer.pause()
                    self.activePlayer.volume = 1.0
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                    self.saveSession(force: true)
                } else {
                    let nextRem = rem - 1
                    self.sleepSecondsRemaining = nextRem
                    // Smooth 15-second linear fadeout before sleep pause!
                    if nextRem <= 15 && !self.isCrossfading {
                        self.activePlayer.volume = max(0.02, Float(nextRem) / 15.0)
                    }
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
        if !isCrossfading {
            activePlayer.volume = 1.0
        }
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
            Task.detached(priority: .utility) {
                await LyricsService.shared.persistSelectedCandidate(candidate, for: vid)
            }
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
        let t = effectiveLyricTime
        var activeIdx: Int?
        for (idx, line) in lyr.syncedLines.enumerated() {
            if line.timeSeconds <= t + 0.10 {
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

    // MARK: - Dual-Deck Equal-Power Crossfade Engine

    private func checkCrossfadeTrigger(currentSec: Double) {
        guard crossfadeSeconds >= 1.5,
              !isCrossfading,
              isPlaying,
              !sleepAtEndOfTrack,
              repeatMode != .one,
              duration > crossfadeSeconds + 6.0,
              duration - currentSec <= crossfadeSeconds else { return }

        guard let nextIdx = computeNextIndex(userInitiated: false),
              nextIdx != currentIndex,
              nextIdx >= 0 && nextIdx < queue.count else { return }

        let nextTrack = queue[nextIdx]
        guard let pre = preparedNext, pre.videoId == nextTrack.videoId else { return }

        // Start Equal-Power Crossfade on Standby Deck!
        isCrossfading = true
        preparedNext = nil

        let outgoing = activePlayer
        let incoming = standbyPlayer
        activePlayer = incoming
        standbyPlayer = outgoing

        // Swap metadata & UI to incoming track immediately
        currentIndex = nextIdx
        currentTrack = nextTrack
        activeStream = pre.stream
        currentTime = 0
        duration = pre.stream.durationSeconds ?? Double(nextTrack.durationSeconds)
        isPlayingOffline = pre.stream.url.isFileURL
        errorMessage = nil
        artworkImage = nil
        lyricCandidates = []
        selectedLyrics = nil
        translatedLines = []
        autoIntroOffsetSeconds = 0
        lyricsOffsetSeconds = UserDefaults.standard.double(forKey: lyricsOffsetKeyPrefix + nextTrack.videoId)
        library?.recordPlay(nextTrack)

        incoming.volume = 0.0
        incoming.replaceCurrentItem(with: pre.item)
        attachObserversToActivePlayer()
        activatePreparedItemObservers(pre.item, stream: pre.stream, attachTap: dsp.isProcessingActive, bridge: dsp.bridge, videoId: nextTrack.videoId, seekTo: nil)
        incoming.playImmediately(atRate: playbackRate)

        updateNowPlayingInfo()
        loadArtworkForLockScreen(nextTrack)
        loadLyricsForTrack(nextTrack)
        saveSession(force: true)
        prefetchUpcoming()
        if !pre.stream.url.isFileURL {
            AudioCacheManager.shared.cacheInBackground(videoId: nextTrack.videoId, stream: pre.stream)
        }

        let fadeDur = crossfadeSeconds
        crossfadeTask?.cancel()
        crossfadeTask = Task { [weak self] in
            let steps = max(12, Int(fadeDur * 25.0))
            let stepNs = UInt64((fadeDur / Double(steps)) * 1_000_000_000)
            for s in 1...steps {
                try? await Task.sleep(nanoseconds: stepNs)
                guard !Task.isCancelled, let self else { return }
                let p = Double(s) / Double(steps)
                // Equal-power curve: sin/cos maintains constant perceived loudness with zero mid-dip!
                incoming.volume = Float(sin(p * .pi / 2.0))
                outgoing.volume = Float(cos(p * .pi / 2.0))
            }
            guard !Task.isCancelled, let self else { return }
            outgoing.pause()
            outgoing.replaceCurrentItem(with: nil)
            outgoing.volume = 1.0
            incoming.volume = 1.0
            self.isCrossfading = false
        }
    }

    private func cancelCrossfade() {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        if isCrossfading {
            standbyPlayer.pause()
            standbyPlayer.replaceCurrentItem(with: nil)
            standbyPlayer.volume = 1.0
            activePlayer.volume = 1.0
            isCrossfading = false
        }
    }

    // MARK: - Core Streaming (Offline -> 250MB LRU Cache -> Pre-Warmed Item -> Seoul CDN Stream)

    private func startTrack(_ track: Track, seekToAfterStart: Double? = nil) {
        cancelCrossfade()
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
        autoIntroOffsetSeconds = 0.0
        lyricsOffsetSeconds = UserDefaults.standard.double(forKey: lyricsOffsetKeyPrefix + track.videoId)
        library?.recordPlay(track)

        activateAudioSession()
        activePlayer.volume = 1.0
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

        // FAST PATH 1: Pre-warmed AVPlayerItem for next track -> <50ms INSTANT!
        if seekToAfterStart == nil,
           let pre = preparedNext,
           pre.videoId == track.videoId {
            preparedNext = nil
            activeStream = pre.stream
            if let realDur = pre.stream.durationSeconds, realDur > 1 {
                duration = realDur
            }
            isPlayingOffline = pre.stream.url.isFileURL
            playItemOnActiveDeck(pre.item, stream: pre.stream, rate: rate, attachTap: useDSP, bridge: bridge, videoId: track.videoId, seekTo: nil)
            prefetchUpcoming()
            if !pre.stream.url.isFileURL {
                AudioCacheManager.shared.cacheInBackground(videoId: track.videoId, stream: pre.stream)
            }
            return
        }
        preparedNext = nil

        // FAST PATH 2: Offline Saved OR 250MB Automatic LRU Audio Cache -> 0ms LOCAL PLAYBACK!
        if let localURL = OfflineDownloadManager.shared.localFileURL(for: track.videoId)
            ?? AudioCacheManager.shared.cachedFileURL(for: track.videoId) {
            let localStream = ResolvedAudioStream(
                url: localURL,
                userAgent: "",
                durationSeconds: track.durationSeconds > 0 ? Double(track.durationSeconds) : nil,
                contentLength: nil
            )
            isPlayingOffline = OfflineDownloadManager.shared.localFileURL(for: track.videoId) != nil
            activeStream = localStream
            let item = makePlayerItem(stream: localStream, rate: rate)
            playItemOnActiveDeck(item, stream: localStream, rate: rate, attachTap: useDSP, bridge: bridge, videoId: track.videoId, seekTo: seekToAfterStart)
            prefetchUpcoming()
            return
        }

        // STREAM PATH: Resolve via dedicated KR Seoul CDN session & cache in background for 0ms replays!
        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = try await StreamResolver.shared.resolveAudio(videoId: track.videoId)
                guard !Task.isCancelled else { return }
                self.isPlayingOffline = false
                self.activeStream = resolved
                if let realDur = resolved.durationSeconds, realDur > 1 {
                    self.duration = realDur
                }
                let item = self.makePlayerItem(stream: resolved, rate: rate)
                self.playItemOnActiveDeck(item, stream: resolved, rate: rate, attachTap: useDSP, bridge: bridge, videoId: track.videoId, seekTo: seekToAfterStart)
                self.prefetchUpcoming()
                AudioCacheManager.shared.cacheInBackground(videoId: track.videoId, stream: resolved)
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.isPlaying = false
                if !NetworkMonitor.shared.isConnected {
                    self.errorMessage = "오프라인 상태입니다. 저장된 곡만 재생할 수 있습니다."
                } else {
                    self.errorMessage = "스트림 추출 실패 (\(error.localizedDescription))"
                }
                await StreamResolver.shared.invalidate(videoId: track.videoId)
            }
        }
    }

    private func recoverAfterNetworkReconnect() {
        guard let track = currentTrack, errorMessage != nil, !isPlaying else { return }
        let resumeSec = currentTime
        startTrack(track, seekToAfterStart: resumeSec > 1.5 ? resumeSec : nil)
    }

    private func makePlayerItem(stream: ResolvedAudioStream, rate: Float) -> AVPlayerItem {
        var opts: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: false]
        if !stream.userAgent.isEmpty {
            opts[AVURLAssetHTTPUserAgentKey] = stream.userAgent
        }
        let asset = AVURLAsset(url: stream.url, options: opts)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 1.5
        if let realDur = stream.durationSeconds, realDur > 1 {
            item.forwardPlaybackEndTime = CMTime(seconds: realDur, preferredTimescale: 600)
        }
        item.audioTimePitchAlgorithm = abs(rate - 1.0) > 0.01 ? .timeDomain : .spectral
        return item
    }

    private func playItemOnActiveDeck(
        _ item: AVPlayerItem,
        stream: ResolvedAudioStream,
        rate: Float,
        attachTap: Bool,
        bridge: OndaDSPBridge,
        videoId: String,
        seekTo: Double?
    ) {
        guard currentTrack?.videoId == videoId else { return }
        activatePreparedItemObservers(item, stream: stream, attachTap: attachTap, bridge: bridge, videoId: videoId, seekTo: seekTo)
        if attachTap {
            bridge.resetAll()
        }
        activePlayer.replaceCurrentItem(with: item)
        activePlayer.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlayingInfo()
    }

    private func activatePreparedItemObservers(
        _ item: AVPlayerItem,
        stream: ResolvedAudioStream,
        attachTap: Bool,
        bridge: OndaDSPBridge,
        videoId: String,
        seekTo: Double?
    ) {
        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, self.currentTrack?.videoId == videoId else { return }
                if status == .readyToPlay {
                    self.isLoading = false
                    self.errorMessage = nil
                    if let target = seekTo, target > 1.0 {
                        let cm = CMTime(seconds: target, preferredTimescale: 600)
                        self.activePlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    self.updateNowPlayingInfo()
                } else if status == .failed {
                    if attachTap && !self.tapFallbackUsed, let st = self.activeStream {
                        self.tapFallbackUsed = true
                        let fallbackItem = self.makePlayerItem(stream: st, rate: self.playbackRate)
                        self.playItemOnActiveDeck(fallbackItem, stream: st, rate: self.playbackRate, attachTap: false, bridge: bridge, videoId: videoId, seekTo: self.currentTime)
                    } else if !stream.url.isFileURL && !self.streamRecoveryUsed {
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
                            self.playItemOnActiveDeck(retryItem, stream: fresh, rate: self.playbackRate, attachTap: self.dsp.isProcessingActive, bridge: bridge, videoId: videoId, seekTo: resumeSec > 1.0 ? resumeSec : nil)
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
            let asset = item.asset
            Task { [weak self] in
                guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else { return }
                guard let self, self.currentTrack?.videoId == videoId, self.activePlayer.currentItem === item else { return }
                AudioTapProcessor.attach(to: item, track: audioTrack, bridge: bridge)
            }
        }
    }

    /// Dual prefetch (+1 and +2) AND pre-warm the +1 AVPlayerItem for <50ms instant/crossfade transitions!
    private func prefetchUpcoming() {
        prefetchItemTask?.cancel()
        let nextIdx1 = currentIndex + 1
        guard nextIdx1 >= 0 && nextIdx1 < queue.count else { return }
        let nextTrack1 = queue[nextIdx1]

        if currentIndex + 2 < queue.count {
            let vid2 = queue[currentIndex + 2].videoId
            if OfflineDownloadManager.shared.localFileURL(for: vid2) == nil
                && AudioCacheManager.shared.cachedFileURL(for: vid2) == nil {
                Task.detached(priority: .utility) {
                    _ = try? await StreamResolver.shared.resolveAudio(videoId: vid2)
                }
            }
        }

        let rate = playbackRate
        prefetchItemTask = Task { [weak self] in
            guard let self else { return }
            let resolved: ResolvedAudioStream?
            if let local = OfflineDownloadManager.shared.localFileURL(for: nextTrack1.videoId)
                ?? AudioCacheManager.shared.cachedFileURL(for: nextTrack1.videoId) {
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
            async let listTask = LyricsService.shared.fetchCandidates(for: track)
            async let introTask = LyricsService.shared.fetchSponsorBlockIntroOffset(videoId: track.videoId)
            let (list, introOffset) = await (listTask, introTask)
            guard !Task.isCancelled else { return }
            self?.autoIntroOffsetSeconds = introOffset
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

    // MARK: - Session Persistence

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
            if OfflineDownloadManager.shared.localFileURL(for: track.videoId) == nil
                && AudioCacheManager.shared.cachedFileURL(for: track.videoId) == nil {
                Task.detached(priority: .utility) {
                    await StreamResolver.shared.prefetch(videoIds: [track.videoId], limit: 1)
                }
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

    // MARK: - Observers (Dynamic Active-Deck Attachment)

    private func attachObserversToActivePlayer() {
        if let oldObs = timeObserver, let oldPlayer = observedPlayer {
            oldPlayer.removeTimeObserver(oldObs)
        }
        timeObserver = nil
        timeControlCancellable?.cancel()

        let target = activePlayer
        observedPlayer = target

        // 0.06s cadence for silky-smooth Apple Music syllable karaoke fill at 120Hz ProMotion!
        let interval = CMTime(seconds: 0.06, preferredTimescale: 600)
        timeObserver = target.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.activePlayer === target, !self.pendingRestoredStart else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                    self.checkCrossfadeTrigger(currentSec: sec)
                }
                if let realDur = self.activeStream?.durationSeconds, realDur > 1 {
                    self.duration = realDur
                } else if let itemDur = target.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
                    self.duration = itemDur
                }
                self.saveSession(force: false)
            }
        }

        timeControlCancellable = target.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, self.activePlayer === target, !self.pendingRestoredStart else { return }
                switch status {
                case .playing:
                    self.isPlaying = true
                    self.isLoading = false
                    self.updateNowPlayingInfo()
                case .waitingToPlayAtSpecifiedRate:
                    if target.currentItem != nil {
                        self.isLoading = true
                    }
                case .paused:
                    if target.currentItem?.status == .readyToPlay {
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
                      item === self.activePlayer.currentItem else { return }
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
                    self.cancelCrossfade()
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                    self.saveSession(force: true)
                } else if type == .ended,
                          let optVal = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                          AVAudioSession.InterruptionOptions(rawValue: optVal).contains(.shouldResume) {
                    self.activateAudioSession()
                    self.activePlayer.playImmediately(atRate: self.playbackRate)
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
                self?.cancelCrossfade()
                self?.activePlayer.pause()
                self?.isPlaying = false
                self?.updateNowPlayingInfo()
                self?.saveSession(force: true)
            }
        }
    }
}
