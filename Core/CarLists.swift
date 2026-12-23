// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// One row of a CarPlay list: an episode to play, or a podcast to open.
struct CarRow: Equatable {
  enum Target: Hashable {
    case episode(Int64)
    case podcast(String)
  }

  let target: Target
  var title: String
  var detail: String?
  /// How far an episode was played, 0 to 1, in steps of a hundredth, so the
  /// row isn't redrawn every second.
  var progress: Double = 0
  /// The episode in the player, playing or paused.
  var isCurrent = false
  var isDownloaded = false
  var picture: Picture?
}

/// What the CarPlay lists show. The templates are in Pressbox/CarPlay.swift.
enum CarLists {
  /// Where the player is in its episode.
  struct Playing {
    let id: Int64
    let position: Double
    let duration: Double?
  }

  /// Up Next with the episode in the player first, so it is one tap away.
  static func upNext(queue: [Item], current: Item?) -> [Item] {
    guard let current else { return queue }
    return [current] + queue.filter { $0.id != current.id }
  }

  /// Podcasts, the ones with unplayed episodes first: a car may show only the
  /// first few rows of a list.
  static func podcasts(_ feeds: [Feed]) -> [CarRow] {
    let podcasts = feeds.filter { !$0.isArchived && $0.hasEpisodes }
    let unplayed = { (feed: Feed) in feed.unreadEpisodes ?? 0 }
    return (podcasts.filter { unplayed($0) > 0 } + podcasts.filter { unplayed($0) == 0 }).map {
      CarRow(
        target: .podcast($0.id), title: $0.title,
        detail: unplayed($0) > 0 ? "\(unplayed($0)) unplayed" : nil, picture: $0.picture)
    }
  }

  /// `lead` goes before the length: the podcast, or the date in a podcast's own
  /// list.
  static func episode(
    _ item: Item, lead: String?, picture: Picture?, playing: Playing?, downloaded: Bool
  ) -> CarRow {
    let current = playing?.id == item.id ? playing : nil
    let position = current?.position ?? Double(item.resumeAt)
    let duration = current?.duration ?? item.media?.duration.map(Double.init)
    var progress = 0.0
    var length: String?
    if let duration, duration > 0 {
      progress = (min(1, max(0, position / duration)) * 100).rounded() / 100
      length =
        position > 0
        ? "\(lengthLabel(max(0, duration - position))) left" : lengthLabel(duration)
    }
    if item.read && current == nil {
      progress = 1
      length = "Played"
    }
    let detail = [lead, length].compactMap { $0 }.joined(separator: " · ")
    return CarRow(
      target: .episode(item.id), title: item.title, detail: detail.isEmpty ? nil : detail,
      progress: progress, isCurrent: current != nil, isDownloaded: downloaded, picture: picture)
  }

  /// "42 min", "1 hr 5 min": whole minutes, to read at a glance.
  static func lengthLabel(_ seconds: Double) -> String {
    let minutes = max(1, Int((seconds / 60).rounded()))
    guard minutes >= 60 else { return "\(minutes) min" }
    return minutes % 60 == 0
      ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
  }

  /// A podcast's episodes as far as the app has them, newest first, for when
  /// the server can't be reached.
  static func known(_ items: [Item], feed: String) -> [Item] {
    var seen = Set<Int64>()
    return
      items
      .filter { $0.feedId == feed && $0.isEpisode && seen.insert($0.id).inserted }
      .sorted { ($0.published, $0.id) > ($1.published, $1.id) }
  }
}
