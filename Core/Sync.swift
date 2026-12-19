// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// `GET /api/v1/changes`: what is different for this user since an earlier
/// answer, as it is now.
struct Changes: Codable, Equatable {
  /// New, updated by their feed, or with another read, starred or position;
  /// without `content`.
  var items: [Item] = []
  /// The ids of items that are gone.
  var removed: [Int64] = []
  /// Up Next, as item ids in order, if it changed.
  var queue: [Int64]?
  /// Pass as `since` next time.
  var next: String
  /// Ask again with `next` right away.
  var more = false
  /// The server can't tell what changed: load the lists again, then go on from
  /// `next`.
  var reset = false

  var isEmpty: Bool { !reset && !more && items.isEmpty && removed.isEmpty && queue == nil }

  /// Whether feeds' unread counts may differ from before: an item is new, gone,
  /// or was read or unread. `known` looks up the items the app has, as they
  /// were. (The app's own changes come back to it too, and then nothing
  /// differs.)
  func changeCounts(known: (Int64) -> Item?) -> Bool {
    !removed.isEmpty || items.contains { known($0.id)?.read != $0.read }
  }

  /// Up Next after these changes; `nil` if it has an episode that is neither in
  /// them nor known, so it has to be loaded.
  func queue(after old: [Item], known: (Int64) -> Item?) -> [Item]? {
    var updated = old
    updated.apply(self)
    guard let queue else { return updated }
    let found = queue.compactMap { id in
      items.first { $0.id == id } ?? updated.first { $0.id == id } ?? known(id)
    }
    return found.count == queue.count ? found : nil
  }
}

extension Item {
  /// This item as it is now, keeping the full text, which lists and changes
  /// leave out.
  func updated(to new: Item) -> Item {
    var new = new
    new.content = new.content ?? content
    return new
  }
}

extension [Item] {
  /// Updates a list, which is newest first. Items it has stay where they are,
  /// even when they no longer belong (one read elsewhere, in a list of unread
  /// items), so nothing moves under the user until they reload. New ones that
  /// belong are put in their place, unless that is on a page that isn't loaded
  /// yet (`whole` is false).
  mutating func apply(
    _ changes: Changes, whole: Bool = false, belongs: (Item) -> Bool = { _ in false }
  ) {
    let removed = Set(changes.removed)
    removeAll { removed.contains($0.id) }
    for new in changes.items where !removed.contains(new.id) {
      if let i = firstIndex(where: { $0.id == new.id }) {
        self[i] = self[i].updated(to: new)
      } else if belongs(new) {
        let at =
          firstIndex { ($0.published, $0.id) < (new.published, new.id) } ?? count
        if at < count || whole { insert(new, at: at) }
      }
    }
  }
}
