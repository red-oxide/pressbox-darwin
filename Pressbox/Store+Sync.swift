// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Keeping up with the server: only what changed is asked for, when the server
/// says something did (while the app is open) or when the app comes back.
extension Store {
  /// Brings everything up to date with the server, without moving what is on
  /// screen. Loads everything instead if the server is too old (before 26.1) or
  /// can't tell what changed.
  func sync() async {
    guard isConfigured else { return }
    // A list on its way may or may not have the changes, and a Mark all as read
    // still waiting for its toast isn't on the server: it reloads once sent.
    guard !isSyncing, !isLoading, pendingMarkAll == nil else {
      syncAgain = true
      return
    }
    isSyncing = true
    var reloads = false
    repeat {
      syncAgain = false
      guard let start = since else {
        reloads = true
        break
      }
      await flushOutbox()
      var answered = false
      await run {
        guard let changes = try await api.changes(since: start) else {
          since = nil
          reloads = true
          return
        }
        answered = true
        if changes.reset {
          reloads = true
        } else {
          try await apply(changes)
          // Only now: had anything failed, they are asked for again.
          since = changes.next
          saveCache()
          if changes.more { syncAgain = true }
        }
      }
      // Offline, say: try again later, not at once.
      if !answered { break }
    } while syncAgain && !reloads && !Task.isCancelled
    isSyncing = false
    if reloads { await reload() }
  }

  private func apply(_ changes: Changes) async throws {
    guard !changes.isEmpty else { return }
    var changes = changes
    // What was changed here and not sent yet is newer.
    changes.items = changes.items.map { outbox.applied(to: $0) }
    let known = changes.items.reduce(into: [Int64: Item]()) { $0[$1.id] = item($1.id) }
    let counts = changes.changeCounts { known[$0] }
    let arrived = changes.items.contains { known[$0.id] == nil && !$0.read }

    // An order set here and not sent yet stands.
    if outbox.queue != nil { changes.queue = nil }
    if hasQueue {
      if let new = changes.queue(after: queue, known: { self.item($0) }) {
        queue = new
      } else {
        try await loadQueue()
      }
    }
    items.apply(changes, whole: nextPage == nil, belongs: isListed)
    latestUnread.apply(changes, whole: latestUnread.count < 8) { !$0.read }
    latestUnread = Array(latestUnread.filter { !$0.read }.prefix(8))
    for new in changes.items {
      if let old = articles[new.id] { articles[new.id] = old.updated(to: new) }
      Downloads.shared.update(new.id) { $0 = new }
      if new.read { dropDownload(new.id) }
    }
    if counts { feeds = try await api.feeds() }
    updateBadge()
    saveCache()
    if arrived {
      await syncDownloads()
      await prefetchUnread()
    }
  }

  /// Whether the list showing has this item, as `loadItems` asks the server
  /// for it. Which items match a search is for the server to say.
  private func isListed(_ item: Item) -> Bool {
    guard let source, search == nil else { return false }
    if let media, media != item.isEpisode { return false }
    switch source {
    case .starred: return item.starred
    case .all: break
    case .feed(let id): if item.feedId != id { return false }
    case .tag(let tag):
      if feeds.first(where: { $0.id == item.feedId })?.tags.contains(tag) != true {
        return false
      }
    }
    return !unreadOnly || !item.read
  }

  /// The app is back: what changed meanwhile, and a list of unread items
  /// without those read since, as when it is loaded.
  func catchUp() async {
    guard since != nil, !items.isEmpty else {
      await reload()
      return
    }
    await sync()
    guard pendingMarkAll == nil, unreadOnly, search == nil, source != .starred else { return }
    items.removeAll(where: \.read)
    saveCache()
    // What is left may not fill the screen, so ask for the next page now.
    if let last = items.last {
      await loadMoreIfNeeded(after: last)
    } else {
      await run { try await loadItems() }
    }
  }

  /// Listens while the app is open, and syncs each time the server says
  /// something changed. Ends when its task is cancelled, or at once with a
  /// server that can't say (before 26.1).
  func followChanges() async {
    guard isConfigured, !isDemo else { return }
    var failures = 0
    while !Task.isCancelled {
      var heard = false
      do {
        // Each event has one line of data. What it says is of no use here: the
        // changes themselves are asked for.
        for try await line in try await api.events().lines where line.hasPrefix("data:") {
          heard = true
          await sync()
        }
      } catch APIError.notFound {
        return
      } catch {
        // Offline, or the server is restarting: listen again in a while.
      }
      failures = heard ? 0 : failures + 1
      try? await Task.sleep(for: .seconds(min(60, 1 << min(failures, 6))))
    }
  }
}

extension APIClient {
  /// What the server sends each time something changes, for as long as the
  /// connection lasts. Throws `.notFound` from servers without events.
  func events() async throws -> URLSession.AsyncBytes {
    // It sends something at least every 25 seconds.
    let request = try request("GET", "/api/v1/events", timeout: 60)
    let (bytes, response) = try await session.bytes(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    switch status {
    case 200: return bytes
    case 404: throw APIError.notFound
    default: throw APIError.status(status)
    }
  }
}
