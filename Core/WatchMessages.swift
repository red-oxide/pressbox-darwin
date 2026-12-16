// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

// What the iPhone app and the Watch app send each other over
// WatchConnectivity. Both apps compile this file; it is kept to Foundation so
// its tests run on Linux too.
//
// - The phone sends `RemoteState` (its player, Up Next, and which episodes
//   belong on the watch) as the application context, and as a message when
//   the watch is reachable. Episodes for the watch go as files, with their
//   `WatchEpisode` as the transfer's metadata.
// - The watch sends `RemoteCommand`s as messages (they only make sense while
//   the phone is reachable), `WatchReport`s as user info (queued, and
//   delivered even if the phone app isn't running), and `WatchInventory` as
//   its application context.

/// The speeds the speed buttons step through, on the phone and the watch.
let playbackRates: [Float] = [1, 1.25, 1.5, 1.75, 2, 0.75]

/// "1.5×".
func speedLabel(_ rate: Float) -> String {
  (rate == rate.rounded() ? String(Int(rate)) : String(format: "%g", rate)) + "×"
}

/// The speed after `rate` in `playbackRates`.
func speed(after rate: Float) -> Float {
  let i = playbackRates.firstIndex(of: rate).map { ($0 + 1) % playbackRates.count } ?? 0
  return playbackRates[i]
}

/// A chapter, as the watch shows it.
struct WatchChapter: Codable, Hashable, Sendable {
  /// Seconds from the start.
  let start: Double
  let title: String
}

/// An episode, as the watch knows it: enough to list it and play it.
struct WatchEpisode: Codable, Hashable, Identifiable, Sendable {
  let id: Int64
  let title: String
  /// The podcast's title.
  let feed: String
  /// Seconds, if known.
  var duration: Double?
  /// Where it was left, in seconds.
  var position: Double
  var chapters: [WatchChapter]
  /// The extension of its file on the watch (AVPlayer tells a file's format
  /// by it).
  var ext: String

  /// Its name in the watch's Episodes folder.
  var file: String { "\(id).\(ext)" }

  init(
    id: Int64, title: String, feed: String, duration: Double? = nil, position: Double = 0,
    chapters: [WatchChapter] = [], ext: String = "mp3"
  ) {
    self.id = id
    self.title = title
    self.feed = feed
    self.duration = duration
    self.position = position
    self.chapters = chapters
    self.ext = ext
  }

  /// From an item of the API, with its feed's title, and its chapters if
  /// they were loaded (hidden ones only change artwork, so they're left
  /// out).
  init(_ item: Item, feed: String, chapters: [Chapter] = [], ext: String? = nil) {
    self.init(
      id: item.id, title: item.title, feed: feed,
      duration: item.media?.duration.map(Double.init),
      position: Double(item.resumeAt),
      chapters: chapters.filter { !$0.isHidden }.map {
        WatchChapter(start: $0.start, title: $0.title ?? "")
      },
      ext: ext
        ?? DownloadFiles.enclosure(of: item, video: false).map(DownloadFiles.fileExtension)
        ?? "mp3")
  }

  /// The chapter at `position`.
  func chapter(at position: Double) -> WatchChapter? {
    chapters.last { $0.start <= position }
  }

  /// Where the next chapter starts, or (`next` false) where this one does,
  /// or the one before near its start; `nil` when there is nowhere to go.
  func chapterJump(from position: Double, next: Bool) -> Double? {
    let starts = chapters.map(\.start)
    if next { return starts.first { $0 > position + 0.5 } }
    return starts.last { $0 < position - 3 } ?? (chapters.isEmpty ? nil : 0)
  }
}

/// The phone's player and Up Next, as the watch shows them, and the
/// episodes the watch should keep.
struct RemoteState: Codable, Equatable, Sendable {
  /// The episode playing or paused on the phone, with its position when this
  /// was written.
  var nowPlaying: WatchEpisode?
  var isPlaying = false
  var rate: Float = 1
  /// When this was written, to work out where playback has got to since.
  var written = Date.distantPast
  /// Up Next, without the episode playing.
  var upNext: [WatchEpisode] = []
  /// How far the skip buttons jump, as set on the phone.
  var skipForward: Double = 30
  var skipBack: Double = 10
  /// The episodes that belong on the watch, in the order they play: the
  /// first of Up Next. The watch deletes the files of any others.
  var library: [WatchEpisode] = []
  /// The phone is signed in to a server.
  var configured = false

  /// Where the phone's player has got to by `now`.
  func position(at now: Date) -> Double {
    guard let episode = nowPlaying else { return 0 }
    guard isPlaying else { return episode.position }
    let moved = max(0, now.timeIntervalSince(written)) * Double(rate)
    let position = episode.position + moved
    return episode.duration.map { min(position, $0) } ?? position
  }
}

/// What the watch asks the phone's player to do.
enum RemoteCommand: Codable, Equatable, Sendable {
  case togglePause
  /// Forward or back, as far as set on the phone.
  case skip(forward: Bool)
  case seek(Double)
  case chapter(next: Bool)
  case rate(Float)
  /// Plays an episode from Up Next.
  case play(Int64)
}

/// What the watch tells the phone about episodes it played, for the server.
enum WatchReport: Codable, Equatable, Sendable {
  /// Where it stopped, in seconds.
  case position(Int64, Int)
  /// Played to the end: mark it read and take it out of Up Next.
  case finished(Int64)
}

/// The episodes whose files the watch has.
struct WatchInventory: Codable, Equatable, Sendable {
  var have: [Int64] = []
}

/// Packs the messages into the property-list dictionaries WatchConnectivity
/// sends, as JSON under one key per kind.
enum WatchMessage {
  static let stateKey = "state"
  static let commandKey = "command"
  static let reportKey = "report"
  static let inventoryKey = "inventory"
  static let episodeKey = "episode"

  static func pack<T: Encodable>(_ value: T, as key: String) -> [String: Any] {
    guard let data = try? JSONEncoder().encode(value) else { return [:] }
    return [key: data]
  }

  static func unpack<T: Decodable>(_ type: T.Type, _ key: String, from dictionary: [String: Any])
    -> T?
  {
    guard let data = dictionary[key] as? Data else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }
}

/// Which episodes go to the watch.
enum WatchSync {
  /// How many episodes of Up Next are kept on the watch.
  static let limit = 3

  /// The first `limit` episodes of Up Next whose audio can be saved as a
  /// file (not only a stream).
  static func wanted(queue: [Item], limit: Int = limit) -> [Item] {
    Array(queue.filter { DownloadFiles.enclosure(of: $0, video: false) != nil }.prefix(limit))
  }

  /// The episodes to send: wanted, and neither on the watch nor on their way
  /// there.
  static func toSend(wanted: [Int64], onWatch: Set<Int64>, sending: Set<Int64>) -> [Int64] {
    wanted.filter { !onWatch.contains($0) && !sending.contains($0) }
  }

  /// Files on the watch to delete: no longer wanted, unless it is the one
  /// loaded in the player.
  static func toDelete(onWatch: Set<Int64>, library: [Int64], playing: Int64?) -> Set<Int64> {
    onWatch.subtracting(library).subtracting(playing.map { [$0] } ?? [])
  }
}
