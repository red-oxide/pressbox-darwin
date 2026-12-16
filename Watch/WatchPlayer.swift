// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import AVFoundation
import MediaPlayer
import Observation

/// Plays the episodes saved on the watch, through Bluetooth headphones or
/// speakers (watchOS plays long-form audio only through those, and asks to
/// pick them if none is connected). Where it stops, and what it finishes, go
/// to the phone, which saves them on the server.
@MainActor
@Observable
final class WatchPlayer {
  /// The episode playing (or paused); `nil` when stopped.
  private(set) var episode: WatchEpisode?
  /// Seconds into the episode.
  private(set) var position: Double = 0
  private(set) var duration: Double?
  private(set) var isPlaying = false
  private(set) var rate: Float {
    didSet { UserDefaults.standard.set(rate, forKey: "rate") }
  }
  var errorMessage: String?

  /// The position is saved after it moves this many seconds while playing.
  static let saveEvery = 15
  /// Stopping this close to the end (seconds) counts as finishing.
  static let nearEnd: Double = 30

  @ObservationIgnored private let link: PhoneLink
  @ObservationIgnored private let player = AVPlayer()
  @ObservationIgnored private var timeObserver: Any?
  @ObservationIgnored private var endObserver: NSObjectProtocol?
  @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
  @ObservationIgnored private var saved = 0

  /// How far the skip buttons jump: as set on the phone.
  var skipForward: Double { link.remote.skipForward }
  var skipBack: Double { link.remote.skipBack }

  init(link: PhoneLink) {
    self.link = link
    let stored = UserDefaults.standard.object(forKey: "rate") as? Float
    rate = stored.flatMap { playbackRates.contains($0) ? $0 : nil } ?? 1
    setUpRemoteCommands()
    observeInterruptions()
  }

  var chapter: WatchChapter? { episode?.chapter(at: position) }

  func isCurrent(_ episode: WatchEpisode) -> Bool { self.episode?.id == episode.id }

  // MARK: Playing

  /// Plays an episode from where it was left; or, if it is the one loaded,
  /// pauses or resumes it.
  func play(_ episode: WatchEpisode) async {
    if isCurrent(episode) {
      togglePause()
      return
    }
    guard let url = link.url(for: episode) else {
      errorMessage = "That episode isn't on your watch any more."
      return
    }
    await stop()
    guard await activateSession() else { return }

    var start = episode.position
    // Played to the end before: from the top.
    if let d = episode.duration, start >= d - Self.nearEnd { start = 0 }
    self.episode = episode
    position = start
    duration = episode.duration
    saved = Int(start)
    errorMessage = nil

    let item = AVPlayerItem(url: url)
    // Keep the pitch when playing faster.
    item.audioTimePitchAlgorithm = .timeDomain
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        await self.finish(advance: true)
      }
    }
    player.replaceCurrentItem(with: item)
    if start > 0 {
      _ = await player.seek(to: CMTime(seconds: start, preferredTimescale: 1))
    }
    player.defaultRate = rate
    player.play()
    isPlaying = true
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated { self?.tick(time) }
    }
    updateNowPlaying()
  }

  /// Long-form audio: activating the session routes it to headphones, asking
  /// the wearer to pick some if none is connected. False if they didn't.
  private func activateSession() async -> Bool {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
      let activated: Bool = try await withCheckedThrowingContinuation { continuation in
        session.activate(options: []) { activated, error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume(returning: activated)
          }
        }
      }
      if !activated {
        errorMessage = "Connect Bluetooth headphones to listen on your watch."
      }
      return activated
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }

  func togglePause() {
    if isPlaying { pause() } else { resume() }
  }

  func pause() {
    guard episode != nil else { return }
    player.pause()
    isPlaying = false
    updateNowPlaying()
    save()
  }

  func resume() {
    guard episode != nil else { return }
    player.play()
    player.rate = rate
    isPlaying = true
    updateNowPlaying()
  }

  func seek(to seconds: Double) {
    guard episode != nil else { return }
    let to = max(0, duration.map { min(seconds, $0) } ?? seconds)
    position = to
    player.seek(to: CMTime(seconds: to, preferredTimescale: 600))
    updateNowPlaying()
  }

  func skip(forward: Bool) { seek(to: position + (forward ? skipForward : -skipBack)) }

  func jumpChapter(next: Bool) {
    if let to = episode?.chapterJump(from: position, next: next) { seek(to: to) }
  }

  /// Steps through the speeds.
  func nextRate() {
    rate = speed(after: rate)
    player.defaultRate = rate
    if isPlaying { player.rate = rate }
    updateNowPlaying()
  }

  /// Stops playing, saving the position (or, near the end, finishing).
  func stop() async {
    guard episode != nil else { return }
    if let d = duration, position >= d - Self.nearEnd {
      await finish(advance: false)
      return
    }
    save()
    teardown()
  }

  /// Played to the end: the phone marks it read and takes it out of Up
  /// Next, and its file goes. With `advance`, the next one here plays.
  private func finish(advance: Bool) async {
    guard let episode else { return }
    link.report(.finished(episode.id))
    let next = advance ? link.library.first { $0.id != episode.id } : nil
    teardown(deactivate: next == nil)
    link.remove(episode.id)
    if let next { await play(next) }
  }

  private func teardown(deactivate: Bool = true) {
    player.pause()
    if let timeObserver { player.removeTimeObserver(timeObserver) }
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    timeObserver = nil
    endObserver = nil
    player.replaceCurrentItem(with: nil)
    episode = nil
    isPlaying = false
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped
    if deactivate {
      try? AVAudioSession.sharedInstance().setActive(
        false, options: .notifyOthersOnDeactivation)
    }
  }

  private func tick(_ time: CMTime) {
    guard episode != nil, time.isNumeric else { return }
    position = time.seconds
    if let d = player.currentItem?.duration, d.isNumeric, d.seconds > 0 {
      duration = d.seconds
    }
    isPlaying = player.timeControlStatus != .paused
    if abs(Int(position) - saved) >= Self.saveEvery { save() }
    updateNowPlaying()
  }

  private func save() {
    guard let episode else { return }
    let at = Int(max(0, position))
    guard at != saved else { return }
    saved = at
    link.report(.position(episode.id, at))
  }

  /// A call or another app's audio pauses the episode; it resumes after if
  /// watchOS says so.
  private func observeInterruptions() {
    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { [weak self] note in
      let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
        .map(AVAudioSession.InterruptionOptions.init(rawValue:))
      let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
        .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
      MainActor.assumeIsolated {
        guard let self, self.episode != nil else { return }
        switch type {
        case .began:
          self.isPlaying = false
          self.save()
        case .ended where options?.contains(.shouldResume) ?? false: self.resume()
        default: break
        }
      }
    }
  }

  // MARK: Now Playing and remote commands

  private func updateNowPlaying() {
    guard let episode else { return }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: chapter.map { "\(episode.title) · \($0.title)" } ?? episode.title,
      MPMediaItemPropertyArtist: episode.feed,
      MPMediaItemPropertyAlbumTitle: episode.feed,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
    ]
    if let duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
  }

  /// Headphone buttons and the system's Now Playing screen.
  private func setUpRemoteCommands() {
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { self?.resume() }
      return .success
    }
    center.pauseCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { self?.pause() }
      return .success
    }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { self?.togglePause() }
      return .success
    }
    center.skipForwardCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { self?.skip(forward: true) }
      return .success
    }
    center.skipBackwardCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { self?.skip(forward: false) }
      return .success
    }
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      MainActor.assumeIsolated { self?.seek(to: event.positionTime) }
      return .success
    }
    center.nextTrackCommand.isEnabled = false
    center.previousTrackCommand.isEnabled = false
  }
}
