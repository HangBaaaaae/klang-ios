import AVFoundation
import Combine
import Foundation
import MediaPlayer
import UIKit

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
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?

    // Lyrics Multi-Candidate Selection, Translation & Per-Track Sync Offset
    @Published var lyricCandidates: [LyricCandidate] = []
    @Published var selectedLyrics: LyricCandidate?
    @Published var isLoadingLyrics: Bool = false
    @Published var lyricsOffsetSeconds: Double = 0.0
    @Published var showLyricsTranslation: Bool = false
    @Published var translatedLines: [String] = []
    @Published var isTranslatingLyrics: Bool = false

    private let lyricsChoiceKeyPrefix = "klang_lyr_choice_"

    // Sleep Timer
    @Published var sleepSecondsRemaining: Int?
    @Published var sleepAtEndOfTrack: Bool = false

    let dsp = OndaDSPEngine()
    private weak var library: LibraryStore?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemStatusCancellable: AnyCancellable?
    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var translateTask: Task<Void, Never>?
    private var sleepTimer: Timer?
    private var artworkImage: UIImage?
    private var activeStream: ResolvedAudioStream?
    private var tapFallbackUsed: Bool = false

    private let lyricsOffsetKeyPrefix = "klang_lyr_offset_"

    var sleepTimerBadgeText: String? {
        if sleepAtEndOfTrack { return "이 곡 후 종료" }
        guard let sec = sleepSecondsRemaining, sec > 0 else { return nil }
        let m = sec / 60
        let s = sec % 60
        return String(format: "%d:%02d", m, s)
    }

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        configureRemoteCommands()
        observeTime()
        observeEndOfTrack()
        observeAudioInterruptions()
    }

    func attachLibrary(_ store: LibraryStore) {
        self.library = store
    }

    // MARK: - Playback API

    func play(track: Track, inList list: [Track]? = nil) {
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
            }
        }
        startTrack(track)
    }

    func playAt(index: Int) {
        guard index >= 0 && index < queue.count else { return }
        currentIndex = index
        startTrack(queue[index])
    }

    func playShuffled(_ list: [Track]) {
        guard !list.isEmpty else { return }
        let shuffled = list.shuffled()
        isShuffled = true
        queue = shuffled
        currentIndex = 0
        startTrack(shuffled[0])
    }

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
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
        if isPlaying {
            player.rate = clamped
        }
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        dsp.bridge.resetFiltersOnly()
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = clamped
                self?.updateNowPlayingInfo()
            }
        }
    }

    func nextTrack(userInitiated: Bool = true) {
        if !userInitiated && sleepAtEndOfTrack {
            sleepAtEndOfTrack = false
            player.pause()
            isPlaying = false
            updateNowPlayingInfo()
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
        } else if !userInitiated {
            isPlaying = false
            updateNowPlayingInfo()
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

    func appendToQueue(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
        } else if !queue.contains(where: { $0.videoId == track.videoId }) {
            queue.append(track)
        }
    }

    func playNext(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        queue.removeAll { $0.videoId == track.videoId && $0.videoId != currentTrack?.videoId }
        let insertIdx = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIdx)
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

    // MARK: - Lyrics Sync Offset & Korean Translation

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

    /// Returns the current active line & next line for the 2-line Cover Mode lyric preview.
    var liveLyricPreviewPair: (current: String, next: String)? {
        guard let lyr = selectedLyrics, lyr.isSynced else { return nil }
        let t = currentTime + lyricsOffsetSeconds
        var activeIdx: Int?
        for (idx, line) in lyr.syncedLines.enumerated() {
            if line.timeSeconds <= t + 0.15 {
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
        // Before first vocal line starts, show the opening line softly
        if let first = lyr.syncedLines.first {
            return ("", first.text)
        }
        return nil
    }

    // MARK: - Core Streaming (Offline-First) + C99 Studio DSP Tap

    private func startTrack(_ track: Track) {
        playTask?.cancel()
        lyricsTask?.cancel()
        translateTask?.cancel()

        currentTrack = track
        errorMessage = nil
        isLoading = true
        isPlayingOffline = false
        currentTime = 0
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

        let bridge = dsp.bridge
        let rate = playbackRate
        tapFallbackUsed = false
        activeStream = nil
        itemStatusCancellable?.cancel()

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
                await self.startItem(stream: resolved, rate: rate, attachTap: true, bridge: bridge, videoId: track.videoId)
                self.prefetchNextTrack()
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.isPlaying = false
                self.errorMessage = "스트림 추출 실패 (\(error.localizedDescription))"
                await StreamResolver.shared.invalidate(videoId: track.videoId)
            }
        }
    }

    private func startItem(stream: ResolvedAudioStream, rate: Float, attachTap: Bool, bridge: OndaDSPBridge, videoId: String) async {
        var opts: [String: Any] = [AVURLAssetPreferPreciseDurationAndTimingKey: false]
        if !stream.userAgent.isEmpty {
            opts[AVURLAssetHTTPUserAgentKey] = stream.userAgent
        }
        let asset = AVURLAsset(url: stream.url, options: opts)
        let item = AVPlayerItem(asset: asset)
        // Start playback ASAP with a lightweight 3s initial buffer instead of waiting for 15s+
        item.preferredForwardBufferDuration = 3.0

        // Prevent AVFoundation from misreporting YouTube fragmented M4A duration as 2x real length
        if let realDur = stream.durationSeconds, realDur > 1 {
            item.forwardPlaybackEndTime = CMTime(seconds: realDur, preferredTimescale: 600)
        }
        if abs(rate - 1.0) > 0.01 {
            item.audioTimePitchAlgorithm = .timeDomain
        }

        guard currentTrack?.videoId == videoId else { return }

        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, self.currentTrack?.videoId == videoId else { return }
                if status == .readyToPlay {
                    self.isLoading = false
                    self.errorMessage = nil
                    self.updateNowPlayingInfo()
                } else if status == .failed {
                    if attachTap && !self.tapFallbackUsed, let st = self.activeStream {
                        self.tapFallbackUsed = true
                        Task { @MainActor in
                            await self.startItem(stream: st, rate: self.playbackRate, attachTap: false, bridge: bridge, videoId: videoId)
                        }
                    } else {
                        self.isLoading = false
                        self.isPlaying = false
                        let detail = item.error?.localizedDescription ?? "알 수 없는 오류"
                        self.errorMessage = "재생 오류: \(detail)"
                        Task {
                            await StreamResolver.shared.invalidate(videoId: videoId, resetVisitorToken: true)
                        }
                    }
                }
            }

        // Start playback IMMEDIATELY without blocking on remote loadTracks!
        bridge.resetAll()
        player.replaceCurrentItem(with: item)
        player.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlayingInfo()

        // Attach Klang's 64-bit C99 Studio DSP asynchronously once the audio track header is parsed
        if attachTap {
            Task { [weak self] in
                guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else { return }
                guard let self, self.currentTrack?.videoId == videoId, self.player.currentItem === item else { return }
                AudioTapProcessor.attach(to: item, track: audioTrack, bridge: bridge)
            }
        }
    }

    private func prefetchNextTrack() {
        let nextIdx = currentIndex + 1
        guard nextIdx >= 0 && nextIdx < queue.count else { return }
        let nextVid = queue[nextIdx].videoId
        if OfflineDownloadManager.shared.localFileURL(for: nextVid) != nil { return }
        Task.detached(priority: .utility) {
            _ = try? await StreamResolver.shared.resolveAudio(videoId: nextVid)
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
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let img = UIImage(data: data) else { return }
            guard let self, self.currentTrack?.videoId == track.videoId else { return }
            self.artworkImage = img
            self.updateNowPlayingInfo()
        }
    }

    // MARK: - Observers

    private func observeTime() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                }
                if let realDur = self.activeStream?.durationSeconds, realDur > 1 {
                    self.duration = realDur
                } else if let itemDur = self.player.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
                    self.duration = itemDur
                }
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
            }
        }
    }
}
