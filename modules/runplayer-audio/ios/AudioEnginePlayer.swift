import AVFoundation
import MediaPlayer
import UIKit

protocol AudioEnginePlayerDelegate: AnyObject {
    func playerDidChangePosition(_ position: Double, duration: Double)
    func playerDidChangeState(isPlaying: Bool)
    func playerDidChangeTrack(index: Int, trackId: String, isCrossfade: Bool)
    func playerRemoteCommand(_ command: String)
}

struct QueuedTrack {
    let id: String
    let url: URL
    let title: String?
    let artist: String?
    let artworkUri: String?
}

private enum Slot { case a, b }

private enum PlayerRepeatMode: Int {
    case off = 0
    case track = 1
    case queue = 2
}

final class AudioEnginePlayer {
    weak var delegate: AudioEnginePlayerDelegate?

    private let engine = AVAudioEngine()
    private let nodeA = AVAudioPlayerNode()
    private let nodeB = AVAudioPlayerNode()

    private var fileA: AVAudioFile?
    private var fileB: AVAudioFile?
    private var activeSlot: Slot = .a
    private var scheduleGenA: UInt64 = 0
    private var scheduleGenB: UInt64 = 0

    private var currentNode: AVAudioPlayerNode { activeSlot == .a ? nodeA : nodeB }
    private var otherNode: AVAudioPlayerNode { activeSlot == .a ? nodeB : nodeA }
    private var currentFile: AVAudioFile? { activeSlot == .a ? fileA : fileB }

    private var queue: [QueuedTrack] = []
    private(set) var activeIndex: Int = -1

    private var _isPlaying = false
    private var repeatMode: PlayerRepeatMode = .queue
    private var resumeAfterInterruption = false
    private var pausedPosition: Double = 0
    private var seekOffset: Double = 0
    private var playAnchorHostTime: TimeInterval = 0

    private var positionTimer: Timer?
    private var crossfadeTimer: Timer?
    private var crossfadeOutgoingNode: AVAudioPlayerNode?
    private var pendingQueueReplacement: [QueuedTrack]?

    private var sessionInterruptObserver: NSObjectProtocol?
    private var sessionRouteObserver: NSObjectProtocol?
    private var engineConfigObserver: NSObjectProtocol?
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    private var remoteCommandSequence = 0
    private var remoteCommandDiagnostics: [[String: Any]] = []

    init() {
        setupEngine()
        setupAudioSession()
        setupRemoteCommands()
        observeNotifications()
    }

    func teardown() {
        stopPositionTimer()
        cancelCrossfade()
        if let obs = sessionInterruptObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = sessionRouteObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = engineConfigObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        for (command, target) in remoteCommandTargets {
            command.removeTarget(target)
        }
        remoteCommandTargets.removeAll()
        stopNode(nodeA)
        stopNode(nodeB)
        engine.stop()
    }

    // MARK: - Engine / session

    private func setupEngine() {
        engine.attach(nodeA)
        engine.attach(nodeB)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(nodeA, to: engine.mainMixerNode, format: format)
        engine.connect(nodeB, to: engine.mainMixerNode, format: format)
        engine.prepare()
    }

    private func tryStartEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
        } catch {
            NSLog("RunplayerAudio: engine start failed: \(error)")
        }
    }

    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
        } catch {
            NSLog("RunplayerAudio: audio session setup failed: \(error)")
        }
    }

    private func observeNotifications() {
        let nc = NotificationCenter.default
        sessionInterruptObserver = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        }
        sessionRouteObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleRouteChange(note)
        }
        engineConfigObserver = nc.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.tryStartEngine()
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }

        switch type {
        case .began:
            resumeAfterInterruption = _isPlaying
            if _isPlaying { pause(preserveInterruptionIntent: true) }
        case .ended:
            let shouldResume = resumeAfterInterruption
            resumeAfterInterruption = false
            if let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                let opts = AVAudioSession.InterruptionOptions(rawValue: optRaw)
                if shouldResume && opts.contains(.shouldResume) { play() }
            }
        @unknown default: break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
        else { return }
        if reason == .oldDeviceUnavailable {
            pause()
        }
    }

    // MARK: - Queue

    private func parseTracks(_ tracks: [[String: Any]]) -> [QueuedTrack] {
        tracks.compactMap { dict in
            guard let id = dict["id"] as? String,
                  let urlStr = dict["url"] as? String,
                  let url = URL(string: urlStr)
            else { return nil }
            return QueuedTrack(
                id: id,
                url: url,
                title: dict["title"] as? String,
                artist: dict["artist"] as? String,
                artworkUri: dict["artworkUri"] as? String
            )
        }
    }

    func setQueue(tracks: [[String: Any]], startIndex: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.setQueue(tracks: tracks, startIndex: startIndex)
            }
            return
        }
        // A pending crossfade owns both player nodes.  Stop it before replacing
        // the queue, otherwise its timer can later restore an old track.
        cancelCrossfade()
        let parsed = parseTracks(tracks)
        queue = parsed
        let idx = max(0, min(parsed.count - 1, startIndex))
        if parsed.isEmpty {
            activeIndex = -1
            fileA = nil; fileB = nil
            stopNode(nodeA); stopNode(nodeB)
            _isPlaying = false
            updateRemoteCommandAvailability()
            return
        }
        activeIndex = idx
        loadTrack(at: idx, into: activeSlot)
        pausedPosition = 0
        seekOffset = 0
        updateRemoteCommandAvailability()
        emitTrackChange()
    }

    func replaceQueueKeepingCurrent(tracks: [[String: Any]], startIndex: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.replaceQueueKeepingCurrent(tracks: tracks, startIndex: startIndex)
            }
            return
        }
        let parsed = parseTracks(tracks)
        guard activeIndex >= 0,
              activeIndex < queue.count,
              startIndex >= 0,
              startIndex < parsed.count,
              queue[activeIndex].id == parsed[startIndex].id,
              currentFile != nil
        else {
            setQueue(tracks: tracks, startIndex: startIndex)
            return
        }

        // During an active crossfade both audio nodes are live. Defer only the
        // logical queue swap until the handoff, without touching either node.
        if crossfadeTimer != nil {
            pendingQueueReplacement = parsed
            return
        }
        queue = parsed
        activeIndex = startIndex
    }

    private func applyPendingQueueReplacement(currentTrackId: String) {
        guard let replacement = pendingQueueReplacement else { return }
        pendingQueueReplacement = nil
        guard let index = replacement.firstIndex(where: { $0.id == currentTrackId }) else {
            return
        }
        queue = replacement
        activeIndex = index
    }

    @discardableResult
    private func loadTrack(at index: Int, into slot: Slot) -> AVAudioFile? {
        guard index >= 0 && index < queue.count else { return nil }
        let track = queue[index]
        do {
            let file = try AVAudioFile(forReading: track.url)
            if slot == .a { fileA = file } else { fileB = file }
            let node = slot == .a ? nodeA : nodeB
            stopNode(node)
            node.volume = 1.0
            scheduleWholeFile(file, on: node)
            return file
        } catch {
            NSLog("RunplayerAudio: load failed for \(track.url): \(error)")
            return nil
        }
    }

    private func bumpGeneration(for node: AVAudioPlayerNode) -> UInt64 {
        if node === nodeA {
            scheduleGenA &+= 1
            return scheduleGenA
        } else {
            scheduleGenB &+= 1
            return scheduleGenB
        }
    }

    private func isCurrentGeneration(_ gen: UInt64, on node: AVAudioPlayerNode) -> Bool {
        if node === nodeA { return gen == scheduleGenA }
        return gen == scheduleGenB
    }

    @discardableResult
    private func stopNode(_ node: AVAudioPlayerNode) -> AVAudioPlayerNode {
        _ = bumpGeneration(for: node)
        node.stop()
        return node
    }

    private func scheduleWholeFile(_ file: AVAudioFile, on node: AVAudioPlayerNode) {
        let gen = bumpGeneration(for: node)
        node.scheduleFile(file, at: nil) { [weak self, weak node] in
            DispatchQueue.main.async {
                guard let self = self, let node = node else { return }
                guard self.isCurrentGeneration(gen, on: node) else { return }
                self.handleScheduledPlaybackEnd(on: node)
            }
        }
    }

    private func handleScheduledPlaybackEnd(on node: AVAudioPlayerNode) {
        // The timer owns the handoff while the two tracks overlap.  Letting the
        // outgoing node's completion skip the queue would restart the incoming
        // track from zero (and could start another transition immediately).
        if let outgoing = crossfadeOutgoingNode, node === outgoing { return }
        guard node === currentNode else { return }
        guard _isPlaying else { return }
        switch repeatMode {
        case .track:
            skip(to: activeIndex)
        case .queue:
            skip(to: activeIndex + 1 < queue.count ? activeIndex + 1 : 0)
        case .off:
            if activeIndex + 1 < queue.count {
                skip(to: activeIndex + 1)
            } else {
                finishPlaybackAtEnd()
            }
        }
    }

    // MARK: - Transport

    func play() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.play() }
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            NSLog("RunplayerAudio: audio session activation failed: \(error)")
            return
        }
        tryStartEngine()
        if currentFile == nil, activeIndex >= 0 {
            loadTrack(at: activeIndex, into: activeSlot)
        }
        guard currentFile != nil else { return }
        if !currentNode.isPlaying {
            currentNode.play()
        }
        playAnchorHostTime = CACurrentMediaTime()
        seekOffset = pausedPosition
        _isPlaying = true
        updateRemoteCommandAvailability()
        delegate?.playerDidChangeState(isPlaying: true)
        startPositionTimer()
        pushNowPlaying()
    }

    func pause(preserveInterruptionIntent: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.pause(preserveInterruptionIntent: preserveInterruptionIntent)
            }
            return
        }
        if !preserveInterruptionIntent { resumeAfterInterruption = false }
        pausedPosition = currentPosition
        currentNode.pause()
        _isPlaying = false
        updateRemoteCommandAvailability()
        delegate?.playerDidChangeState(isPlaying: false)
        stopPositionTimer()
        pushNowPlaying()
    }

    func seek(to position: Double) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.seek(to: position) }
            return
        }
        guard let file = currentFile else { return }
        // Seeking is an explicit transport action: it supersedes a pending
        // transition to the next track.
        cancelCrossfade()
        let sampleRate = file.processingFormat.sampleRate
        let totalFrames = file.length
        let maxFrame = max(0, totalFrames - 1)
        let targetFrame = max(0, Int64(position * sampleRate))
        let startFrame = min(AVAudioFramePosition(targetFrame), maxFrame)
        // Guard against seeking so close to the end that we would schedule
        // zero or just a handful of frames (which triggers immediate completion
        // and cascading auto-advance).
        let minFrames: AVAudioFramePosition = AVAudioFramePosition(sampleRate * 0.25)
        let clampedStart = min(startFrame, max(0, totalFrames - minFrames))
        let frames = AVAudioFrameCount(max(0, totalFrames - clampedStart))
        guard frames > 0 else { return }

        let node = currentNode
        stopNode(node)
        let gen = bumpGeneration(for: node)
        node.scheduleSegment(
            file,
            startingFrame: clampedStart,
            frameCount: frames,
            at: nil
        ) { [weak self, weak node] in
            DispatchQueue.main.async {
                guard let self = self, let node = node else { return }
                guard self.isCurrentGeneration(gen, on: node) else { return }
                self.handleScheduledPlaybackEnd(on: node)
            }
        }

        pausedPosition = Double(clampedStart) / sampleRate
        if _isPlaying {
            node.play()
            playAnchorHostTime = CACurrentMediaTime()
            seekOffset = pausedPosition
        }
        pushNowPlaying()
    }

    func skipToNext() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.skipToNext() }
            return
        }
        guard !queue.isEmpty else { return }
        if activeIndex + 1 < queue.count {
            skip(to: activeIndex + 1)
        } else if repeatMode == .off {
            finishPlaybackAtEnd()
        } else {
            skip(to: 0)
        }
    }

    func skipToPrevious() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.skipToPrevious() }
            return
        }
        guard !queue.isEmpty else { return }
        if currentPosition > 3.0 {
            seek(to: 0)
            return
        }
        if activeIndex > 0 {
            skip(to: activeIndex - 1)
        } else if repeatMode != .off {
            skip(to: queue.count - 1)
        }
    }

    func setRepeatMode(_ rawValue: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setRepeatMode(rawValue) }
            return
        }
        repeatMode = PlayerRepeatMode(rawValue: rawValue) ?? .off
        if repeatMode == .track || (repeatMode == .off && activeIndex == queue.count - 1) {
            cancelCrossfade()
        }
    }

    private func finishPlaybackAtEnd() {
        cancelCrossfade()
        currentNode.pause()
        pausedPosition = currentDuration
        seekOffset = pausedPosition
        _isPlaying = false
        updateRemoteCommandAvailability()
        delegate?.playerDidChangeState(isPlaying: false)
        stopPositionTimer()
        pushNowPlaying()
    }

    func removeTracks(at indices: [Int]) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.removeTracks(at: indices) }
            return
        }
        let drop = Set(indices)
        var newQueue: [QueuedTrack] = []
        var newActiveIndex: Int = activeIndex
        for (i, track) in queue.enumerated() {
            if drop.contains(i) {
                if i < activeIndex {
                    newActiveIndex -= 1
                } else if i == activeIndex {
                    newActiveIndex = min(newActiveIndex, queue.count - drop.count - 1)
                }
            } else {
                newQueue.append(track)
            }
        }
        queue = newQueue
        activeIndex = max(-1, min(newActiveIndex, newQueue.count - 1))
    }

    func skip(to index: Int) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.skip(to: index) }
            return
        }
        guard index >= 0 && index < queue.count else { return }
        cancelCrossfade()
        activeIndex = index
        // Reset volume on both nodes
        stopNode(nodeA); stopNode(nodeB)
        nodeA.volume = 1.0; nodeB.volume = 1.0
        loadTrack(at: index, into: activeSlot)
        pausedPosition = 0
        seekOffset = 0
        emitTrackChange()
        if _isPlaying {
            play()
        } else {
            pushNowPlaying()
        }
    }

    func setVolume(_ volume: Float) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.setVolume(volume) }
            return
        }
        let v = max(0, min(1, volume))
        currentNode.volume = v
    }

    // MARK: - Crossfade

    func startCrossfade(durationSec: Double) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.startCrossfade(durationSec: durationSec)
            }
            return
        }
        guard _isPlaying, durationSec > 0, !queue.isEmpty, activeIndex >= 0 else { return }
        if repeatMode == .track { return }
        if repeatMode == .off && activeIndex == queue.count - 1 { return }
        // JS progress arrives in intervals, so by the time this call reaches
        // native code there can be less time remaining than the selected fade.
        // Finish slightly before the outgoing file ends to keep its completion
        // handler from restarting the incoming track.
        let remaining = currentDuration - currentPosition
        let transitionDuration = min(durationSec, remaining - 0.1)
        guard transitionDuration > 0 else { return }
        let nextIndex = activeIndex + 1 < queue.count ? activeIndex + 1 : 0
        if nextIndex == activeIndex { return }

        let otherSlot: Slot = activeSlot == .a ? .b : .a
        guard let nextFile = loadTrack(at: nextIndex, into: otherSlot) else { return }

        let nextNode = otherNode
        nextNode.volume = 0
        nextNode.play()

        crossfadeTimer?.invalidate()
        let startHost = CACurrentMediaTime()
        let currentStartVolume: Float = currentNode.volume
        let nodeRef = currentNode
        let nextRef = nextNode
        let nextIndexCaptured = nextIndex
        let nextFileCaptured = nextFile
        crossfadeOutgoingNode = nodeRef

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let elapsed = CACurrentMediaTime() - startHost
            let t = min(1, elapsed / transitionDuration)
            let outVol = currentStartVolume * Float(1 - t)
            let inVol = Float(t)
            nodeRef.volume = outVol
            nextRef.volume = inVol
            if t >= 1 {
                let incomingDuration = Double(nextFileCaptured.length) / nextFileCaptured.processingFormat.sampleRate
                let incomingPosition = min(max(0, elapsed), incomingDuration)
                timer.invalidate()
                self.crossfadeTimer = nil
                // Swap: next becomes current
                self.stopNode(nodeRef)
                self.crossfadeOutgoingNode = nil
                nodeRef.volume = 1.0
                self.activeSlot = otherSlot
                self.activeIndex = nextIndexCaptured
                self.applyPendingQueueReplacement(
                    currentTrackId: self.queue[nextIndexCaptured].id
                )
                // The next node has been playing for the entire transition.
                // Set anchors so currentPosition continues from there.
                self.pausedPosition = incomingPosition
                self.seekOffset = incomingPosition
                self.playAnchorHostTime = CACurrentMediaTime()
                self.emitTrackChange(isCrossfade: true)
                self.pushNowPlaying()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        crossfadeTimer = timer
    }

    func cancelCrossfade() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.cancelCrossfade() }
            return
        }
        let currentTrackId = activeIndex >= 0 && activeIndex < queue.count
            ? queue[activeIndex].id
            : nil
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfadeOutgoingNode = nil
        stopNode(otherNode)
        otherNode.volume = 1.0
        currentNode.volume = 1.0
        if let currentTrackId = currentTrackId {
            applyPendingQueueReplacement(currentTrackId: currentTrackId)
        } else {
            pendingQueueReplacement = nil
        }
    }

    // MARK: - Position

    var currentPosition: Double {
        if !_isPlaying { return pausedPosition }
        let elapsed = CACurrentMediaTime() - playAnchorHostTime
        return seekOffset + max(0, elapsed)
    }

    var currentDuration: Double {
        guard let file = currentFile else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    var isPlaying: Bool { _isPlaying }

    private func startPositionTimer() {
        positionTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.delegate?.playerDidChangePosition(self.currentPosition, duration: self.currentDuration)
        }
        RunLoop.main.add(timer, forMode: .common)
        positionTimer = timer
    }

    private func stopPositionTimer() {
        positionTimer?.invalidate()
        positionTimer = nil
    }

    // MARK: - Now Playing

    func setNowPlayingMetadata(
        title: String,
        artist: String,
        artworkUri: String?,
        durationSec: Double
    ) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyArtist] = artist
        info[MPMediaItemPropertyPlaybackDuration] = durationSec
        if let uri = artworkUri, !uri.isEmpty {
            let path = uri.hasPrefix("file://") ? String(uri.dropFirst(7)) : uri
            if let image = UIImage(contentsOfFile: path) {
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                info[MPMediaItemPropertyArtwork] = artwork
            }
        } else {
            info[MPMediaItemPropertyArtwork] = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func pushNowPlaying() {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyPlaybackRate] = _isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentPosition
        info[MPMediaItemPropertyPlaybackDuration] = currentDuration
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func emitTrackChange(isCrossfade: Bool = false) {
        guard activeIndex >= 0 && activeIndex < queue.count else { return }
        delegate?.playerDidChangeTrack(
            index: activeIndex,
            trackId: queue[activeIndex].id,
            isCrossfade: isCrossfade
        )
    }

    // MARK: - Remote commands

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        let playTarget = center.playCommand.addTarget { [weak self] _ in
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "play") {
                self.play()
                self.delegate?.playerRemoteCommand("play")
            }
            return .success
        }
        remoteCommandTargets.append((center.playCommand, playTarget))

        let pauseTarget = center.pauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "pause") {
                // Some EarPods send a second pause command for the centre
                // button even though Now Playing already reports rate zero.
                // In that state this is the user's toggle-to-resume click.
                if self._isPlaying {
                    self.pause()
                    self.delegate?.playerRemoteCommand("pause")
                } else {
                    self.play()
                    self.delegate?.playerRemoteCommand("play")
                }
            }
            return .success
        }
        remoteCommandTargets.append((center.pauseCommand, pauseTarget))

        let toggleTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "toggle") {
                if self._isPlaying {
                    self.pause()
                    self.delegate?.playerRemoteCommand("pause")
                } else {
                    self.play()
                    self.delegate?.playerRemoteCommand("play")
                }
            }
            return .success
        }
        remoteCommandTargets.append((center.togglePlayPauseCommand, toggleTarget))

        let nextTarget = center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "next") {
                self.skipToNext()
                self.delegate?.playerRemoteCommand("next")
            }
            return .success
        }
        remoteCommandTargets.append((center.nextTrackCommand, nextTarget))

        let previousTarget = center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "previous") {
                self.skipToPrevious()
                self.delegate?.playerRemoteCommand("prev")
            }
            return .success
        }
        remoteCommandTargets.append((center.previousTrackCommand, previousTarget))

        let positionTarget = center.changePlaybackPositionCommand.addTarget { [weak self] evt in
            guard let event = evt as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            guard let self = self else { return .noSuchContent }
            self.performRemoteCommand(named: "seek") {
                self.seek(to: event.positionTime)
            }
            return .success
        }
        remoteCommandTargets.append((center.changePlaybackPositionCommand, positionTarget))
        updateRemoteCommandAvailability()
    }

    private func updateRemoteCommandAvailability() {
        let center = MPRemoteCommandCenter.shared()
        let hasTrack = activeIndex >= 0 && activeIndex < queue.count
        center.playCommand.isEnabled = hasTrack && !_isPlaying
        center.pauseCommand.isEnabled = hasTrack && _isPlaying
        center.togglePlayPauseCommand.isEnabled = hasTrack
        center.nextTrackCommand.isEnabled = hasTrack
        center.previousTrackCommand.isEnabled = hasTrack
        center.changePlaybackPositionCommand.isEnabled = hasTrack
    }

    private func performRemoteCommand(
        named command: String,
        _ action: @escaping () -> Void
    ) {
        let run = {
            let wasPlaying = self._isPlaying
            action()
            self.remoteCommandSequence += 1
            let rate = MPNowPlayingInfoCenter.default().nowPlayingInfo?[
                MPNowPlayingInfoPropertyPlaybackRate
            ] as? NSNumber
            self.remoteCommandDiagnostics.append([
                "sequence": self.remoteCommandSequence,
                "command": command,
                "wasPlaying": wasPlaying,
                "isPlaying": self._isPlaying,
                "nodeIsPlaying": self.currentNode.isPlaying,
                "engineIsRunning": self.engine.isRunning,
                "nowPlayingRate": rate?.doubleValue ?? -1,
            ])
            if self.remoteCommandDiagnostics.count > 12 {
                self.remoteCommandDiagnostics.removeFirst(
                    self.remoteCommandDiagnostics.count - 12
                )
            }
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.sync(execute: run) }
    }

    func getRemoteCommandDiagnostics() -> [[String: Any]] {
        if Thread.isMainThread { return remoteCommandDiagnostics }
        return DispatchQueue.main.sync { remoteCommandDiagnostics }
    }

    func clearRemoteCommandDiagnostics() {
        let clear = {
            self.remoteCommandDiagnostics.removeAll()
            self.remoteCommandSequence = 0
        }
        if Thread.isMainThread { clear() } else { DispatchQueue.main.sync(execute: clear) }
    }
}
