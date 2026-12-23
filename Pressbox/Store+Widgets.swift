// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// What the widgets show, and what they open.
extension Store {
  /// Writes what the widgets show, a moment after the last change (one action
  /// can change several things), and tells the Watch app.
  func updateWidgets() {
    widgetUpdate?.cancel()
    widgetUpdate = Task {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      WidgetStore.save(widgetSnapshot())
      WatchLink.shared.update()
    }
  }

  private func widgetSnapshot() -> WidgetSnapshot {
    let entry = { (item: Item) in
      WidgetSnapshot.Entry(
        id: item.id, title: item.title, feed: self.feedTitle(item.feedId),
        published: item.published)
    }
    var snapshot = WidgetSnapshot()
    snapshot.configured = isConfigured
    snapshot.unread = totalUnread
    snapshot.latest = latestUnread.filter { !$0.read }.map(entry)
    if let item = playback.item {
      snapshot.nowPlaying = entry(item)
      snapshot.isPlaying = playback.isPlaying
      snapshot.position = playback.position
      snapshot.duration = playback.duration
      snapshot.rate = playback.rate
    }
    snapshot.hasQueue = hasQueue
    snapshot.upNext = queue.filter { $0.id != playback.item?.id }.prefix(4).map(entry)
    snapshot.written = Date()
    return snapshot
  }

  /// Loads (paused) the episode last played, if it isn't finished: so the
  /// app, the widgets and the Lock Screen pick up where it stopped instead
  /// of at the start of Up Next.
  func restorePlayback() async {
    guard playback.item == nil, let id = Playback.lastEpisode else { return }
    if item(id) == nil {
      await run { articles[id] = try await api.item(id) }
    }
    // Offline and not cached: try again next launch.
    guard let episode = item(id) else { return }
    guard episode.isEpisode, !episode.read else {
      // Finished, maybe on another device.
      Playback.lastEpisode = nil
      return
    }
    await playback.play(episode, autoplay: false)
  }

  /// Moves the episode loaded (paused) to where it was stopped on another
  /// device, once the server has said.
  func catchUpPlayback() {
    guard let loaded = playback.item, !playback.isPlaying, let item = item(loaded.id),
      abs(Double(item.resumeAt) - playback.position) > 1
    else { return }
    playback.seek(to: Double(item.resumeAt))
  }

  /// The widget's button: pauses or resumes the episode last played, or
  /// plays the first in Up Next.
  func togglePlayback() async {
    await restorePlayback()
    if playback.item != nil {
      playback.togglePause()
    } else if let next = queue.first {
      await playback.play(next)
    }
  }

  /// Shows an item a widget opened, fetching it if no list here has it.
  func reveal(_ id: Int64) async {
    if item(id) == nil {
      await run {
        let full = try await api.item(id)
        articles[id] = full
      }
    }
    if source == nil { source = .all }
  }
}
