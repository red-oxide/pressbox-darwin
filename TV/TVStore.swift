// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Observation
import UIKit

/// What the Apple TV app knows: podcasts, Up Next and each podcast's
/// episodes, from the server. It keeps nothing but the address, the token
/// (in the Keychain) and changes not sent yet, as tvOS may clear an app's
/// files whenever it likes.
@MainActor
@Observable
final class TVStore {
  var server: String {
    didSet { UserDefaults.standard.set(server, forKey: "server") }
  }
  var token: String {
    didSet { Keychain.setToken(token) }
  }

  var feeds: [Feed] = []
  var queue: [Item] = []
  /// Servers before 25.x have no Up Next.
  var hasQueue = true
  /// Each podcast's newest episodes, by feed id, once opened.
  var episodes: [String: [Item]] = [:]
  var me: Me?
  var errorMessage: String?
  var isOffline = false
  var isLoading = false

  var pairCode: String?
  var pairStatus: String?
  @ObservationIgnored private var pairTask: Task<Void, Never>?

  @ObservationIgnored private var outbox: Outbox
  @ObservationIgnored private var isFlushing = false
  @ObservationIgnored private var refreshing: Task<Void, Never>?

  let player = TVPlayer()

  init() {
    let defaults = UserDefaults.standard
    server = defaults.string(forKey: "server") ?? ""
    token = Keychain.token() ?? ""
    outbox =
      defaults.data(forKey: "outbox").flatMap { try? JSONDecoder().decode(Outbox.self, from: $0) }
      ?? Outbox()
    player.store = self
  }

  var api: APIClient { APIClient(server: server, token: token) }
  var isConfigured: Bool { !server.isEmpty && !token.isEmpty }
  var isDemo: Bool { Demo.isDemo(server) }

  /// Podcasts only: the TV app leaves the news to the other apps.
  var podcasts: [Feed] {
    feeds.filter { !$0.isArchived && $0.hasEpisodes }
  }

  func feedTitle(_ id: String) -> String {
    feeds.first { $0.id == id }?.title ?? id
  }

  func item(_ id: Int64) -> Item? {
    queue.first { $0.id == id } ?? episodes.values.lazy.flatMap { $0 }.first { $0.id == id }
  }

  func picture(for item: Item) -> Picture? {
    item.media?.picture ?? feeds.first { $0.id == item.feedId }?.picture
  }

  func isQueued(_ item: Item) -> Bool { queue.contains { $0.id == item.id } }

  // MARK: Loading

  /// Runs a request, showing any error instead of throwing it.
  private func run(_ body: () async throws -> Void) async {
    do {
      try await body()
      errorMessage = nil
      isOffline = false
    } catch  where error.isCancellation {
    } catch  where error.isOffline {
      isOffline = true
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func reload() async {
    guard isConfigured else { return }
    isLoading = true
    defer { isLoading = false }
    await flush()
    await run {
      async let feeds = api.feeds()
      async let me = try? api.me()
      self.feeds = try await feeds
      self.me = await me
      do {
        queue = try await api.queue().map { outbox.applied(to: $0) }
        hasQueue = true
      } catch APIError.notFound {
        queue = []
        hasQueue = false
      }
    }
    for feed in episodes.keys { await loadEpisodes(feed) }
  }

  func loadEpisodes(_ feed: String) async {
    await run {
      let page = try await api.items(
        source: .feed(feed), unreadOnly: false, media: true, limit: 50)
      episodes[feed] = TVPlay.playable(page.items.map { outbox.applied(to: $0) })
    }
  }

  /// Reloads while the app is open, each time the server says something
  /// changed. Ends with its task, or at once with a server that can't say.
  func followChanges() async {
    guard isConfigured, !isDemo else { return }
    var failures = 0
    while !Task.isCancelled {
      var heard = false
      do {
        for try await line in try await api.events().lines where line.hasPrefix("data:") {
          heard = true
          refreshSoon()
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

  /// One reload for a burst of changes.
  private func refreshSoon() {
    refreshing?.cancel()
    refreshing = Task {
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      await reload()
    }
  }

  // MARK: Changing

  /// Changes an episode here, wherever it is listed.
  private func update(_ id: Int64, _ change: (inout Item) -> Void) {
    for i in queue.indices where queue[i].id == id { change(&queue[i]) }
    for (feed, list) in episodes {
      guard let i = list.firstIndex(where: { $0.id == id }) else { continue }
      change(&episodes[feed]![i])
    }
  }

  /// Sends a change, keeping it to send later if the server can't be reached.
  private func send(_ change: Change) async {
    outbox.add(change)
    saveOutbox()
    if isFlushing { return }
    do {
      try await api.submit(change)
      isOffline = false
    } catch  where error.isCancellation || error.isWorthRetrying {
      isOffline = (error as? URLError) != nil
      return
    } catch {
      errorMessage = error.localizedDescription
    }
    outbox.remove(change)
    saveOutbox()
  }

  /// Sends what couldn't be sent before, oldest first.
  func flush() async {
    guard !outbox.isEmpty, !isFlushing else { return }
    isFlushing = true
    defer {
      isFlushing = false
      saveOutbox()
    }
    while let change = outbox.changes.first {
      do {
        try await api.submit(change, at: outbox.time(of: change))
      } catch  where error.isCancellation || error.isWorthRetrying {
        return
      } catch {
        // Refused: drop it.
      }
      outbox.remove(change)
    }
  }

  private func saveOutbox() {
    UserDefaults.standard.set(try? JSONEncoder().encode(outbox), forKey: "outbox")
  }

  func savePosition(_ item: Item, _ seconds: Int) async {
    update(item.id) { $0.position = seconds }
    await send(.position(item.id, seconds))
  }

  func setRead(_ item: Item, _ value: Bool) async {
    update(item.id) { $0.read = value }
    await send(.read(item.id, value))
    if value { await dequeue(item) }
  }

  /// Played to the end: read, its position forgotten, and out of Up Next.
  func finished(_ item: Item) async {
    await savePosition(item, 0)
    await setRead(item, true)
  }

  func enqueue(_ item: Item, next: Bool = false) async {
    var new = queue.filter { $0.id != item.id }
    if next { new.insert(item, at: 0) } else { new.append(item) }
    await setQueue(new)
  }

  func dequeue(_ item: Item) async {
    guard isQueued(item) else { return }
    await setQueue(queue.filter { $0.id != item.id })
  }

  private func setQueue(_ new: [Item]) async {
    queue = new
    await send(.queue(new.map(\.id)))
  }

  // MARK: Signing in

  /// Asks the server to pair this Apple TV and waits for approval.
  func startPairing(server newServer: String) {
    pairTask?.cancel()
    let address = newServer.trimmingCharacters(in: .whitespacesAndNewlines)
    pairCode = nil
    pairStatus = "Contacting the server…"
    let client = APIClient(server: address, token: nil)
    pairTask = Task {
      do {
        let start = try await client.pairStart(name: UIDevice.current.name)
        pairCode = start.code
        pairStatus = "Waiting for approval…"
        let deadline = Date().addingTimeInterval(TimeInterval(start.expiresIn))
        while Date() < deadline {
          try await Task.sleep(for: .seconds(2))
          if let approved = try await client.pairPoll(start.pollId) {
            server = address
            token = approved.token
            pairCode = nil
            pairStatus = nil
            await reload()
            return
          }
        }
        pairCode = nil
        pairStatus = "The code expired. Try again."
      } catch  where error.isCancellation {
      } catch APIError.refused(403, let reason) {
        pairCode = nil
        pairStatus =
          "\(APIError.refused(403, reason).localizedDescription) Ask whoever runs it for a token (`pressboxctl add-device`), and enter it below."
      } catch {
        pairCode = nil
        pairStatus = error.localizedDescription
      }
    }
  }

  func cancelPairing() {
    pairTask?.cancel()
    pairCode = nil
    pairStatus = nil
  }

  /// Signs in with a token made on the server, when pairing is turned off.
  func useToken(server newServer: String, token newToken: String) async {
    cancelPairing()
    server = newServer.trimmingCharacters(in: .whitespacesAndNewlines)
    token = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
    await reload()
  }

  func startDemo() async {
    cancelPairing()
    server = Demo.server
    token = Demo.token
    await reload()
  }

  /// The server forgets this device, if it can be reached, and the app forgets
  /// everything.
  func signOut() async {
    let api = self.api
    let demo = isDemo
    player.stop()
    if demo { server = "" }
    token = ""
    feeds = []
    queue = []
    episodes = [:]
    me = nil
    outbox = Outbox()
    saveOutbox()
    TVPictures.shared.removeAll()
    if !demo { try? await api.signOut() }
  }
}
