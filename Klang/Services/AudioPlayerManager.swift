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
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var errorMessage: String?
    @Published var lyrics: LyricsResult?
    @Published var isLoadingLyrics: Bool = false

    let dsp = OndaDSPEngine()
    private weak var library: LibraryStore?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var artworkImage: UIImage?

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
            // Auto-populate smart radio Up-Next tracks in background
            Task { [weak self] in
                let related = await InnertubeService.shared.fetchRadioQueue(seedVideoId: track.videoId)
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

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            activateAudioSession()
            player.play()
            isPlaying = true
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
        guard !queue.isEmpty else { return }
        if !userInitiated && repeatMode == .one {
            seek(to: 0)
            player.play()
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

    // MARK: - Core Streaming + C99 Studio DSP Tap

    private func startTrack(_ track: Track) {
        playTask?.cancel()
        lyricsTask?.cancel()

        currentTrack = track
        errorMessage = nil
        isLoading = true
        currentTime = 0
        duration = Double(track.durationSeconds)
        artworkImage = nil
        lyrics = nil
        library?.recordPlay(track)

        activateAudioSession()
        updateNowPlayingInfo()
        loadArtworkForLockScreen(track)
        loadLyricsForTrack(track)

        let bridge = dsp.bridge
        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await StreamResolver.shared.resolveAudioURL(videoId: track.videoId)
                guard !Task.isCancelled else { return }

                let asset = AVURLAsset(url: url)
                let item = AVPlayerItem(asset: asset)

                // Attach Klang's pure C99 64-bit Studio DSP via MTAudioProcessingTap
                if let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first {
                    AudioTapProcessor.attach(to: item, track: audioTrack, bridge: bridge)
                }

                guard !Task.isCancelled else { return }
                bridge.resetAll()
                self.player.replaceCurrentItem(with: item)
                self.player.play()
                self.isPlaying = true
                self.isLoading = false
                self.updateNowPlayingInfo()

                // Pre-resolve next track URL in background for fast gapless-like transition
                self.prefetchNextTrack()
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.isPlaying = false
                self.errorMessage = "스트림을 불러오지 못했습니다. 다시 시도해 주세요."
                await StreamResolver.shared.invalidate(videoId: track.videoId)
            }
        }
    }

    private func prefetchNextTrack() {
        let nextIdx = currentIndex + 1
        guard nextIdx >= 0 && nextIdx < queue.count else { return }
        let nextVid = queue[nextIdx].videoId
        Task.detached(priority: .utility) {
            _ = try? await StreamResolver.shared.resolveAudioURL(videoId: nextVid)
        }
    }

    private func loadLyricsForTrack(_ track: Track) {
        isLoadingLyrics = true
        lyricsTask = Task { [weak self] in
            let result = await LyricsService.shared.fetchLyrics(for: track)
            guard !Task.isCancelled else { return }
            self?.lyrics = result
            self?.isLoadingLyrics = false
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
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
                if let itemDur = self.player.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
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
                    self.player.play()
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
