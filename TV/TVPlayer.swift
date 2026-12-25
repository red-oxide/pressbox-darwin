// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import AVFoundation
import AVKit
import Observation
import UIKit

/// Plays episodes in the system's player: the video, or the audio over the
/// artwork. Saves where it got to, marks an episode played at its end, and goes
/// on through Up Next.
@MainActor
@Observable
final class TVPlayer {
  weak var store: TVStore?
  /// The episode in the player.
  private(set) var item: Item?
  var isPresented = false
  /// What the player shows over audio: the episode's artwork.
  private(set) var artwork: UIImage?
  private(set) var isVideo = false

  @ObservationIgnored let player = AVPlayer()
  @ObservationIgnored private var timeObserver: Any?
  @ObservationIgnored private var endObserver: NSObjectProtocol?
  @ObservationIgnored private var saved: Int?

  init() {
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
  }

  private var position: Double {
    let time = player.currentTime()
    return time.isNumeric ? time.seconds : 0
  }

  private var duration: Double? {
    if let time = player.currentItem?.duration, time.isNumeric { return time.seconds }
    return item?.media?.duration.map(Double.init)
  }

  func play(_ episode: Item) async {
    guard let store, let enclosure = TVPlay.enclosure(of: episode),
      let url = URL(string: enclosure.url)
    else { return }
    if item != nil { leave() }
    let episode = store.item(episode.id) ?? episode
    item = episode
    saved = episode.position
    isVideo = enclosure.isVideo
    artwork = nil
    let playerItem = AVPlayerItem(url: url)
    playerItem.externalMetadata = metadata(episode, feed: store.feedTitle(episode.feedId))
    player.replaceCurrentItem(with: playerItem)
    let start = TVPlay.start(of: episode)
    if start > 0 { await player.seek(to: CMTime(seconds: start, preferredTimescale: 1)) }
    player.play()
    isPresented = true
    observe(playerItem)
    // Artwork and chapters when they come: neither holds up playing.
    Task { await addArtwork(episode, to: playerItem) }
    if episode.media?.chapters != nil {
      Task { await addChapters(episode, to: playerItem) }
    }
  }

  /// The player was closed: keeps where it got to, or marks the episode played
  /// if that was the end.
  func closed() {
    guard item != nil else { return }
    leave()
    item = nil
    artwork = nil
  }

  /// Signing out: drops the episode without saving anything.
  func stop() {
    removeObservers()
    player.replaceCurrentItem(with: nil)
    item = nil
    isPresented = false
  }

  private func leave() {
    guard let item, let store else { return }
    let at = position
    if TVPlay.isFinished(position: at, duration: duration) {
      Task { await store.finished(item) }
    } else {
      save(at)
    }
    removeObservers()
    player.pause()
    player.replaceCurrentItem(with: nil)
  }

  private func save(_ seconds: Double) {
    guard let item, let store else { return }
    let at = Int(max(0, seconds))
    guard at != saved else { return }
    saved = at
    Task { await store.savePosition(item, at) }
  }

  private func observe(_ playerItem: AVPlayerItem) {
    removeObservers()
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 15, preferredTimescale: 1), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated {
        guard let self, time.isNumeric, self.player.rate > 0 else { return }
        self.save(time.seconds)
      }
    }
    endObserver = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.ended() }
    }
  }

  private func removeObservers() {
    if let timeObserver { player.removeTimeObserver(timeObserver) }
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    timeObserver = nil
    endObserver = nil
  }

  /// Played to the end: on to the next in Up Next, or close.
  private func ended() {
    guard let item, let store else { return }
    removeObservers()
    let next = TVPlay.next(after: item.id, queue: store.queue)
    Task {
      await store.finished(item)
      if let next {
        self.item = nil
        await play(next)
      } else {
        self.item = nil
        player.replaceCurrentItem(with: nil)
        isPresented = false
      }
    }
  }

  // MARK: What the player shows

  private func metadata(_ item: Item, feed: String) -> [AVMetadataItem] {
    var list = [
      metadataItem(.commonIdentifierTitle, item.title as NSString),
      metadataItem(.iTunesMetadataTrackSubTitle, feed as NSString),
    ]
    if let summary = item.summary, !summary.isEmpty {
      list.append(metadataItem(.commonIdentifierDescription, summary as NSString))
    }
    return list
  }

  private func metadataItem(
    _ identifier: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol
  ) -> AVMutableMetadataItem {
    let item = AVMutableMetadataItem()
    item.identifier = identifier
    item.value = value
    item.extendedLanguageTag = "und"
    return item
  }

  private func addArtwork(_ episode: Item, to playerItem: AVPlayerItem) async {
    guard let store, let picture = store.picture(for: episode),
      let image = await TVPictures.shared.load(picture, .full, api: store.api),
      player.currentItem === playerItem
    else { return }
    artwork = image
    if let data = image.pngData() {
      var list = playerItem.externalMetadata
      let art = metadataItem(.commonIdentifierArtwork, data as NSData)
      art.dataType = kCMMetadataBaseDataType_PNG as String
      list.append(art)
      playerItem.externalMetadata = list
    }
  }

  /// Chapters, in the info panel and on the scrubber.
  private func addChapters(_ episode: Item, to playerItem: AVPlayerItem) async {
    guard let store,
      let chapters = try? await store.api.chapters(episode.id).filter({ !$0.isHidden }),
      !chapters.isEmpty, player.currentItem === playerItem
    else { return }
    let end = duration ?? chapters.last!.start
    let groups = chapters.enumerated().map { i, chapter in
      let until = chapter.end ?? (i + 1 < chapters.count ? chapters[i + 1].start : end)
      let range = CMTimeRange(
        start: CMTime(seconds: chapter.start, preferredTimescale: 1000),
        end: CMTime(seconds: max(chapter.start, until), preferredTimescale: 1000))
      return AVTimedMetadataGroup(
        items: [
          metadataItem(.commonIdentifierTitle, (chapter.title ?? "Chapter \(i + 1)") as NSString)
        ],
        timeRange: range)
    }
    playerItem.navigationMarkerGroups = [
      AVNavigationMarkersGroup(title: "Chapters", timedNavigationMarkers: groups)
    ]
  }
}
