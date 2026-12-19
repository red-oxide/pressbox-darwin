// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A change to an item (or to many) that is sent to the server.
enum Change: Equatable {
  case read(Int64, Bool)
  case starred(Int64, Bool)
  case position(Int64, Int)
  /// The whole Up Next queue, in order.
  case queue([Int64])
  /// Mark all as read, for a list.
  case markAll(MarkRead)
}

/// Changes made while the server couldn't be reached, kept on disk and sent
/// when it can be (see `Store.flushOutbox`). For each item only the latest
/// change of each kind is kept: marking an episode read twice, or saving its
/// position every 15 seconds while offline, leaves one change to send.
struct Outbox: Codable, Equatable {
  var read: [Int64: Bool] = [:]
  var starred: [Int64: Bool] = [:]
  var positions: [Int64: Int] = [:]
  /// The latest Up Next queue, sent after the rest: the server takes items
  /// marked read out of it.
  var queue: [Int64]?
  /// Lists marked read, sent first: what was done to their items after that
  /// comes after it. `nil` in files from before they were kept.
  private(set) var markAll: [MarkRead]?
  /// When each change was made, in Unix seconds, by `key`. `nil` in files from
  /// before it was kept.
  private var times: [String: Int64]?

  private static func key(_ change: Change) -> String {
    switch change {
    case .read(let id, _): "read \(id)"
    case .starred(let id, _): "starred \(id)"
    case .position(let id, _): "position \(id)"
    case .queue: "queue"
    // These have their time themselves.
    case .markAll: "markAll"
    }
  }

  /// When `change` was made, if that is known.
  func time(of change: Change) -> Int64? { times?[Self.key(change)] }

  /// `item`, as the server has it, with the changes it doesn't know of yet.
  func applied(to item: Item) -> Item {
    var item = item
    if let value = read[item.id] { item.read = value }
    if let value = starred[item.id] { item.starred = value }
    if let value = positions[item.id] { item.position = value }
    return item
  }

  var isEmpty: Bool {
    read.isEmpty && starred.isEmpty && positions.isEmpty && queue == nil && !hasMarkAll
  }

  var hasMarkAll: Bool { !(markAll ?? []).isEmpty }

  var changes: [Change] {
    (markAll ?? []).map { .markAll($0) }
      + read.map { .read($0.key, $0.value) }
      + starred.map { .starred($0.key, $0.value) }
      + positions.map { .position($0.key, $0.value) }
      + (queue.map { [Change.queue($0)] } ?? [])
  }

  /// Keeps `change` to send later, replacing any earlier one of its kind.
  mutating func add(_ change: Change, at time: Date = Date()) {
    if case .markAll(let list) = change {
      if !(markAll ?? []).contains(list) { markAll = (markAll ?? []) + [list] }
      return
    }
    times = times ?? [:]
    times?[Self.key(change)] = Int64(time.timeIntervalSince1970)
    switch change {
    case .read(let id, let value): read[id] = value
    case .starred(let id, let value): starred[id] = value
    case .position(let id, let value): positions[id] = value
    case .queue(let ids): queue = ids
    case .markAll: break
    }
  }

  /// Forgets any kept change of the same kind for the same item: `change`
  /// replaces it.
  mutating func supersede(with change: Change) {
    times?[Self.key(change)] = nil
    switch change {
    case .read(let id, _): read[id] = nil
    case .starred(let id, _): starred[id] = nil
    case .position(let id, _): positions[id] = nil
    case .queue: queue = nil
    case .markAll(let list): markAll?.removeAll { $0 == list }
    }
  }

  /// Forgets whether these items were read, if that was set by `time` (Unix
  /// seconds): they have been marked read with the rest of a list since.
  mutating func forgetRead(_ ids: Set<Int64>, until time: Int64) {
    for (id, value) in read where ids.contains(id) {
      if self.time(of: .read(id, value)) ?? 0 <= time { supersede(with: .read(id, value)) }
    }
  }

  /// Forgets `change` once it has been sent, unless a newer one of its kind
  /// was kept meanwhile.
  mutating func remove(_ change: Change) {
    if changes.contains(change) { supersede(with: change) }
  }
}

extension APIClient {
  /// Sends a change, made at `at` (Unix seconds) if not just now.
  func submit(_ change: Change, at: Int64? = nil) async throws {
    switch change {
    case .read(let id, let value): try await setRead(id, value, at: at)
    case .starred(let id, let value): try await setStarred(id, value, at: at)
    case .position(let id, let value): try await setPosition(id, value, at: at)
    case .queue(let ids): try await setQueue(ids, at: at)
    case .markAll(let list): _ = try await markRead(list)
    }
  }
}
