// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// How the Apple TV app plays episodes. It streams: tvOS keeps no files an app
/// can count on, so nothing is downloaded.
enum TVPlay {
  /// Stopping this close to the end counts as finishing, as on the iPhone.
  static let nearEnd: Double = 30

  /// The video when there is one, as a TV is for watching; else the audio.
  /// Streams (HLS) too.
  static func enclosure(of item: Item) -> Enclosure? {
    item.media?.video ?? item.media?.audio
  }

  /// Where to start: where it was left, unless that was at the very end.
  static func start(of item: Item) -> Double {
    let position = Double(item.resumeAt)
    if let duration = item.media?.duration, position >= Double(duration) - nearEnd { return 0 }
    return position
  }

  static func isFinished(position: Double, duration: Double?) -> Bool {
    guard let duration, duration > 0 else { return false }
    return position >= duration - nearEnd
  }

  /// What plays once `id` ends: the first other episode in Up Next.
  static func next(after id: Int64, queue: [Item]) -> Item? {
    queue.first { $0.id != id && enclosure(of: $0) != nil }
  }

  /// A podcast's episodes, newest first, without any that can't be played.
  static func playable(_ items: [Item]) -> [Item] {
    items.filter { enclosure(of: $0) != nil }
      .sorted { ($0.published, $0.id) > ($1.published, $1.id) }
  }
}
