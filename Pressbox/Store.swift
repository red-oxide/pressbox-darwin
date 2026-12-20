// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import BackgroundTasks
import Foundation
import LocalAuthentication
import Observation
import UIKit
import UserNotifications

/// App state shared by every view.
@MainActor
@Observable
final class Store {
  /// The one store: the iPhone's window and CarPlay's screens come and go apart
  /// from each other.
  static let shared = Store()

  nonisolated static let refreshTaskID = "org.red-oxide.pressbox.refresh"

  var feeds: [Feed] = []
  var items: [Item] = []
  var source: Source? = .all
  var unreadOnly = true
  /// News, podcasts or both, chosen on the feed list.
  var shows: Shows {
    didSet {
      if let data = try? JSONEncoder().encode(shows) {
        UserDefaults.standard.set(data, forKey: "shows")
      }
    }
  }
  /// Active full-text search; searches include read items.
  var search: String?
  /// Where the next page of `items` starts, if there is one.
  var nextPage: NextPage?
  var isLoading = false
  var errorMessage: String?
  /// The last load failed for lack of a connection; showing cached data.
  var isOffline = false
  /// When the server last answered a request.
  var lastContact: Date?
  /// Why the server can't be used, though the network is up: it rejected
  /// this device's token, failed with a server error, or couldn't be connected
  /// to securely. `nil` when it is fine or not known.
  var serverProblem: String?
  // What the Store+ files use is internal, not private (Swift's private ends
  // at the file); only the store and its extensions set these.

  /// Full articles opened or prefetched, for offline reading.
  var articles: [Int64: Item] = [:]
  /// Read, starred and position changes the server hasn't had yet.
  private(set) var outbox = Outbox()
  private var isFlushing = false
  /// Where to ask the server for changes from (see Store+Sync); `nil` before
  /// the first load, or from a server that can't say.
  @ObservationIgnored var since: String?
  @ObservationIgnored var isSyncing = false
  /// Something changed while it couldn't be asked for.
  @ObservationIgnored var syncAgain = false
  /// The episodes to play next, in order, as the server keeps them.
  var queue: [Item] = []
  /// The server keeps a queue (older ones don't), so Up Next is shown.
  var hasQueue = false
  /// The newest unread items in any feed, for the widgets.
  var latestUnread: [Item] = []
  var widgetUpdate: Task<Void, Never>?

  // Pairing in progress: the code to show the user.
  var pairCode: String?
  var pairStatus: String?
  var pairTask: Task<Void, Never>?

  /// Plays podcast episodes.
  let playback = Playback()

  var isLocked = false
  /// Who this device is signed in as.
  var me: Me?
  var serverVersion: ServerVersion?

  var server: String {
    didSet { UserDefaults.standard.set(server, forKey: "server") }
  }
  var token: String {
    didSet { Keychain.setToken(token) }
  }
  var lockEnabled: Bool {
    didSet { UserDefaults.standard.set(lockEnabled, forKey: "lockEnabled") }
  }
  var badgeEnabled: Bool {
    didSet { UserDefaults.standard.set(badgeEnabled, forKey: "badgeEnabled") }
  }
  /// The system shows the badge: notifications are allowed for pressbox and
  /// their Badges switch is on. If not, setting the count does nothing.
  var badgeAllowed = true
  /// The last action to confirm with a haptic (see `haptic(_:)`).
  var feedback: Feedback?

  /// What the Undo toast offers, while it shows (see Store+Undo).
  var undoable: Undoable?
  @ObservationIgnored var undoTimer: Task<Void, Never>?
  /// Items marked read by scrolling since the toast last went: Undo marks
  /// them all unread again.
  @ObservationIgnored var scrolledRead: [Int64] = []
  /// Mark all as read, done here and waiting for the toast to go before it
  /// is sent.
  @ObservationIgnored var pendingMarkAll: PendingMarkAll?

  /// Mark items read as they scroll off the top of the list.
  var markReadOnScroll: Bool {
    didSet { UserDefaults.standard.set(markReadOnScroll, forKey: "markReadOnScroll") }
  }

  /// A watch is paired and has the Watch app (see WatchLink).
  var watchAppInstalled = false
  /// Keep the first episodes of Up Next on the watch, to play there.
  var watchSyncsUpNext: Bool {
    didSet {
      UserDefaults.standard.set(watchSyncsUpNext, forKey: "watchSyncsUpNext")
      WatchLink.shared.update()
    }
  }

  init() {
    server = UserDefaults.standard.string(forKey: "server") ?? ""
    token = Keychain.token() ?? ""
    lockEnabled = UserDefaults.standard.bool(forKey: "lockEnabled")
    badgeEnabled = UserDefaults.standard.bool(forKey: "badgeEnabled")
    markReadOnScroll = UserDefaults.standard.bool(forKey: "markReadOnScroll")
    watchSyncsUpNext = UserDefaults.standard.object(forKey: "watchSyncsUpNext") as? Bool ?? true
    shows =
      UserDefaults.standard.data(forKey: "shows")
      .flatMap { try? JSONDecoder().decode(Shows.self, from: $0) } ?? Shows()
    isLocked = lockEnabled
    if let snapshot = Cache.load() {
      feeds = snapshot.feeds
      items = snapshot.items
      articles = snapshot.articles
      queue = snapshot.queue ?? []
      hasQueue = snapshot.queue != nil
      since = snapshot.since
    }
    outbox = Cache.loadOutbox()
    playback.store = self
    // Playback from the widget, Control Center, Siri and Shortcuts.
    PlaybackBridge.toggle = { [weak self] in await self?.togglePlayback() }
    PlaybackBridge.skip = { [weak self] forward in
      guard let playback = self?.playback else { return }
      playback.skip(forward ? playback.skipForward : -playback.skipBack)
    }
    // The Watch app.
    WatchLink.shared.start(self)
  }

  var isConfigured: Bool {
    !server.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty
  }
  /// The demo's sample feeds (see Demo), not a server of one's own.
  var isDemo: Bool { Demo.isDemo(server) }
  /// Every unread item, news and podcasts alike: the app icon's badge and
  /// the widgets.
  var totalUnread: Int { feeds.filter { !$0.isArchived }.reduce(0) { $0 + $1.unread } }

  /// The server counts episodes, so the feed list can offer news, podcasts
  /// or both.
  var canFilterKinds: Bool { feeds.contains(where: \.countsEpisodes) }

  /// The `media` filter for item lists, from `shows`.
  var media: Bool? { canFilterKinds ? shows.media : nil }

  /// Feeds in the server's config with items of the kinds shown.
  var shownFeeds: [Feed] {
    feeds.filter { !$0.isArchived && $0.isShown(in: shows) }
  }

  /// Tags of the feeds shown, sorted.
  var tags: [String] {
    Set(shownFeeds.flatMap(\.tags)).sorted()
  }

  /// Feeds shown with this tag.
  func feedsTagged(_ tag: String) -> [Feed] {
    shownFeeds.filter { $0.tags.contains(tag) }
  }

  /// Feeds shown with no tag, under the tagged ones in the feed list.
  var untaggedFeeds: [Feed] {
    shownFeeds.filter { $0.tags.isEmpty }
  }

  func unread(tagged tag: String) -> Int {
    feedsTagged(tag).reduce(0) { $0 + $1.unread(in: shows) }
  }

  /// Unread items in a list, of the kinds shown; Mark all as read marks
  /// these.
  func unread(in source: Source) -> Int {
    switch source {
    case .all: shownFeeds.reduce(0) { $0 + $1.unread(in: shows) }
    case .feed(let id): feeds.first { $0.id == id }?.unread(in: shows) ?? 0
    case .tag(let tag): unread(tagged: tag)
    default: 0
    }
  }

  /// Shows news, podcasts or both. A feed with nothing left to show goes
  /// back to all items.
  func setShows(_ value: Shows) async {
    guard value != shows else { return }
    shows = value
    if case .feed(let id) = source, let feed = feeds.first(where: { $0.id == id }),
      !feed.isShown(in: shows)
    {
      source = .all
    } else if case .tag(let tag) = source, feedsTagged(tag).isEmpty {
      source = .all
    }
    await run { try await loadItems() }
  }

  var api: APIClient { APIClient(server: server, token: token) }

  func title(for source: Source) -> String {
    switch source {
    case .all:
      switch media {
      case .some(true): "All podcasts"
      case .some(false): "All news"
      case .none: "All items"
      }
    case .starred: "Starred"
    case .feed(let id): feedTitle(id)
    case .tag(let tag): tag
    }
  }

  func feedTitle(_ id: String) -> String {
    feeds.first { $0.id == id }?.title ?? id
  }

  func item(_ id: Int64) -> Item? {
    items.first { $0.id == id } ?? articles[id] ?? queue.first { $0.id == id }
      ?? Downloads.shared.episodes[id]
  }

  /// Runs a request, showing any error instead of throwing it.
  func run(_ body: () async throws -> Void) async {
    do {
      try await body()
      errorMessage = nil
      isOffline = false
      reached()
    } catch is CancellationError {
    } catch let error as URLError where error.code == .cancelled {
    } catch  where error.isOffline {
      isOffline = true
      errorMessage = nil
      serverProblem = nil
    } catch {
      errorMessage = error.localizedDescription
      failed(error)
    }
  }

  /// A request went through: the server is connected.
  private func reached() {
    lastContact = .now
    serverProblem = nil
  }

  /// What a failed request says about the connection. Most HTTP errors
  /// (an item the server no longer has, a request only admins may make) are
  /// about the request: the server answered, so it is connected.
  private func failed(_ error: Error) {
    switch error {
    case APIError.unauthorized, APIError.invalidServer, APIError.notConfigured:
      serverProblem = error.localizedDescription
    case APIError.status(let code) where code >= 500:
      lastContact = .now
      serverProblem = error.localizedDescription
    case is APIError, is DecodingError:
      reached()
    default:
      // A TLS failure and the like.
      serverProblem = error.localizedDescription
    }
  }

  /// Asks the server who this device is, to show whether it is connected
  /// (Settings).
  func checkConnection() async {
    guard isConfigured else { return }
    await run { me = try await api.me() }
  }

  /// Sends a change to the server. It is kept on disk until the server has it,
  /// as iOS may end the app before then, and sent again later if the server
  /// can't take it now. Returns false only if the server refused it.
  func send(_ change: Change) async -> Bool {
    outbox.add(change)
    Cache.saveOutbox(outbox)
    // While the outbox is being sent, queue behind it, so an older change to
    // the same item can't reach the server after this one.
    if isFlushing { return true }
    do {
      try await api.submit(change)
      errorMessage = nil
      isOffline = false
      reached()
    } catch  where error.isCancellation {
      return true
    } catch {
      isOffline = error.isOffline
      if !isOffline { failed(error) }
      if error.isWorthRetrying { return true }
      errorMessage = error.localizedDescription
      outbox.remove(change)
      Cache.saveOutbox(outbox)
      return false
    }
    outbox.remove(change)
    Cache.saveOutbox(outbox)
    return true
  }

  /// Sends the changes kept while offline, before anything is loaded so the
  /// server's unread counts include them. Stops if the server still can't take
  /// them. A change the server refuses (an item it no longer has, say) is
  /// dropped, since sending it again won't help.
  func flushOutbox() async {
    guard !outbox.isEmpty, !isFlushing else { return }
    isFlushing = true
    defer {
      isFlushing = false
      Cache.saveOutbox(outbox)
    }
    // One at a time, taking the next from the outbox each round, so changes
    // made meanwhile are sent too.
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

  func saveCache() {
    Cache.save(
      Snapshot(
        feeds: feeds, items: items, articles: articles, queue: hasQueue ? queue : nil,
        since: since))
  }

  func reload() async {
    guard isConfigured else {
      errorMessage = APIError.notConfigured.errorDescription
      return
    }
    isLoading = true
    // First, so the server's counts and items have it.
    await commitMarkAll(thenReload: false)
    await flushOutbox()
    await run {
      // Before the lists, so nothing in between is missed.
      since = try await api.changes(since: nil)?.next
      feeds = try await api.feeds()
      try await loadItems()
      try await loadQueue()
      latestUnread = try await api.items(source: .all, unreadOnly: true, limit: 8).items
      if me == nil { me = try await api.me() }
      // Older servers don't have the endpoint; that's not an error.
      if serverVersion == nil { serverVersion = try? await api.version() }
    }
    isLoading = false
    await checkBadgeAllowed()
    updateBadge()
    saveCache()
    updateWidgets()
    await syncDownloads()
    await prefetchUnread()
    if syncAgain, since != nil { await sync() }
  }

  /// Downloads the newest unread episodes, and removes downloads done with.
  func syncDownloads() async {
    guard let unread = try? await api.unreadEpisodes(limit: 50) else { return }
    await Downloads.shared.sync(unread: unread, api: api)
  }

  /// Deletes an episode's download, unless it is the one playing.
  func dropDownload(_ id: Int64) {
    guard playback.item?.id != id else { return }
    Downloads.shared.remove(id)
  }

  func loadItems() async throws {
    guard let source else { return }
    // A Mark all as read still waiting out its toast goes to the server
    // first, so the items come back read.
    await commitMarkAll(thenReload: false)
    if outbox.hasMarkAll { await flushOutbox() }
    let before = since
    let page = try await api.items(
      source: source, unreadOnly: unreadOnly, search: search, media: media)
    items = page.items
    nextPage = page.next
    // Changes merged into the old list meanwhile may be missing from this one:
    // ask for them again.
    if since != before {
      since = before
      Task { await sync() }
    }
  }

  func select(_ source: Source?) async {
    self.source = source
    items = []
    await run { try await loadItems() }
  }

  func setUnreadOnly(_ value: Bool) async {
    unreadOnly = value
    await run { try await loadItems() }
  }

  func setSearch(_ text: String?) async {
    let text = text?.trimmingCharacters(in: .whitespaces)
    search = (text?.isEmpty ?? true) ? nil : text
    await run { try await loadItems() }
  }

  func loadMoreIfNeeded(after item: Item) async {
    guard let next = nextPage, let source,
      items.suffix(5).contains(where: { $0.id == item.id })
    else { return }
    nextPage = nil
    await run {
      let page = try await api.items(
        source: source, unreadOnly: unreadOnly, search: search, media: media, after: next)
      items.append(contentsOf: page.items)
      nextPage = page.next
    }
  }

  /// The full item with content, from the server or the offline cache, and
  /// marks it read, unless it is a podcast episode: those are read once
  /// played to the end.
  func open(_ item: Item) async -> Item {
    var full = articles[item.id] ?? item
    await run {
      full = try await api.item(item.id)
      articles[item.id] = full
    }
    if !full.isEpisode {
      await setRead(full, true)
      full.read = true
    }
    saveCache()
    return full
  }

  // MARK: Podcasts

  /// An episode's chapters; none if it has none or they can't be had.
  func chapters(for item: Item) async -> [Chapter] {
    (try? await api.chapters(item.id)) ?? []
  }

  /// An episode's transcript, or `nil`.
  func transcript(for item: Item) async -> Transcript? {
    var transcript: Transcript?
    await run { transcript = try await api.transcript(item.id) }
    return transcript
  }

  /// Saves where playback stopped, here and on the server.
  func savePosition(_ item: Item, _ position: Int) async {
    update(item.id) { $0.position = position }
    _ = await send(.position(item.id, position))
  }

  /// An episode played to the end: read, its position forgotten, and out of
  /// Up Next.
  func finished(_ item: Item) async {
    await savePosition(item, 0)
    let current = self.item(item.id) ?? articles[item.id] ?? item
    await setRead(current, true)
    // Already read (played again), marking it read changed nothing.
    if isQueued(item) { await dequeue(item) }
    dropDownload(item.id)
  }

  /// Downloads the content of unread items not cached yet, so they can be
  /// read offline.
  func prefetchUnread() async {
    let missing = items.filter { !$0.read && articles[$0.id] == nil }.prefix(30)
    guard !missing.isEmpty else { return }
    for item in missing {
      guard let full = try? await api.item(item.id) else { break }
      articles[item.id] = full
    }
    saveCache()
  }

  /// Marks an item read or unread: here at once, and on the server as soon as
  /// it can be reached. Undone if the server refuses it.
  func setRead(_ item: Item, _ value: Bool) async {
    guard item.read != value else { return }
    applyRead(item, value)
    if !(await send(.read(item.id, value))) { applyRead(item, !value) }
  }

  private func applyRead(_ item: Item, _ value: Bool) {
    update(item.id) { $0.read = value }
    // As on the server: read items leave Up Next.
    if value {
      queue.removeAll { $0.id == item.id }
      latestUnread.removeAll { $0.id == item.id }
      dropDownload(item.id)
    }
    if let i = feeds.firstIndex(where: { $0.id == item.feedId }) {
      let change = value ? -1 : 1
      feeds[i].unread = max(0, feeds[i].unread + change)
      if item.isEpisode, let episodes = feeds[i].unreadEpisodes {
        feeds[i].unreadEpisodes = max(0, episodes + change)
      }
    }
    updateBadge()
    saveCache()
  }

  /// Stars or unstars an item, as `setRead` does.
  func setStarred(_ item: Item, _ value: Bool) async {
    update(item.id) { $0.starred = value }
    saveCache()
    if !(await send(.starred(item.id, value))) {
      update(item.id) { $0.starred = !value }
      saveCache()
    }
  }

  // MARK: Mark all as read

  /// Marks every item in the list read: here at once, with Undo, and on the
  /// server once the toast goes (`commitMarkAll`), or before anything else
  /// is loaded.
  func markAllRead() async {
    guard let source else { return }
    let hasUnread = { (feed: Feed) in feed.unread(in: self.shows) > 0 }
    let targets: [String]
    switch source {
    case .feed(let id): targets = [id]
    case .tag(let tag): targets = feedsTagged(tag).filter(hasUnread).map(\.id)
    case .all: targets = shownFeeds.filter(hasUnread).map(\.id)
    default: return
    }
    guard !targets.isEmpty else { return }
    // An earlier one, still waiting, goes first.
    await commitMarkAll(thenReload: false)
    let count = unread(in: source)
    let media = self.media
    let marked = Set(targets)
    // Of a kind shown, in a feed being marked.
    let affected = { (item: Item) in
      marked.contains(item.feedId) && (media.map { $0 == item.isEpisode } ?? true)
    }
    let unreadItems = Set(items.filter { !$0.read && affected($0) }.map(\.id))
    pendingMarkAll = PendingMarkAll(
      list: MarkRead(
        source: source, media: media, from: search == nil ? items.first?.id : nil,
        at: Int64(Date().timeIntervalSince1970)),
      before: Dictionary(
        feeds.filter { marked.contains($0.id) }.map { ($0.id, $0) },
        uniquingKeysWith: { a, _ in a }),
      items: unreadItems, queue: queue, latestUnread: latestUnread)
    for i in feeds.indices where marked.contains(feeds[i].id) {
      let episodes = feeds[i].unreadEpisodes ?? 0
      switch media {
      case .none:
        feeds[i].unread = 0
        if feeds[i].unreadEpisodes != nil { feeds[i].unreadEpisodes = 0 }
      case .some(true):
        feeds[i].unread = max(0, feeds[i].unread - episodes)
        feeds[i].unreadEpisodes = 0
      case .some(false):
        // Only the episodes are left unread.
        feeds[i].unread = episodes
      }
    }
    for id in unreadItems { update(id) { $0.read = true } }
    // As on the server: read items leave Up Next.
    queue.removeAll(where: affected)
    latestUnread.removeAll(where: affected)
    updateBadge()
    saveCache()
    offerUndo(.markAll, count == 1 ? "Marked 1 item as read" : "Marked \(count) items as read")
  }

  /// Sends a Mark all as read that was waiting for its toast to go (or keeps
  /// it, like other changes, until the server can be reached), then
  /// (with `thenReload`) reloads, for the server's counts.
  func commitMarkAll(thenReload: Bool = true) async {
    guard let pending = pendingMarkAll else { return }
    pendingMarkAll = nil
    if undoable?.kind == .markAll { hideUndo() }
    outbox.forgetRead(pending.items, until: pending.list.at ?? 0)
    _ = await send(.markAll(pending.list))
    if thenReload { await reload() }
  }

  /// Undo for Mark all as read, before it was sent: the lists as they were.
  func cancelMarkAll() {
    guard let pending = pendingMarkAll else { return }
    pendingMarkAll = nil
    for i in feeds.indices {
      if let before = pending.before[feeds[i].id] {
        feeds[i].unread = before.unread
        feeds[i].unreadEpisodes = before.unreadEpisodes
      }
    }
    for id in pending.items { update(id) { $0.read = false } }
    queue = pending.queue
    latestUnread = pending.latestUnread
    updateBadge()
    saveCache()
  }

  func refreshServer() async {
    await run { try await api.refresh() }
    try? await Task.sleep(for: .seconds(3))
    await reload()
  }

  private func update(_ id: Int64, _ change: (inout Item) -> Void) {
    for i in items.indices where items[i].id == id { change(&items[i]) }
    for i in queue.indices where queue[i].id == id { change(&queue[i]) }
    if articles[id] != nil { change(&articles[id]!) }
    Downloads.shared.update(id, change)
  }

  /// Starts the demo: sample feeds and a podcast from inside the app, for
  /// trying pressbox (and for App Review) without a server.
  func startDemo() async {
    server = Demo.server
    token = Demo.token
    await reload()
  }

  /// Signs out: the server forgets this device's token, if it can be reached,
  /// and the app forgets everything.
  func signOut() async {
    let api = self.api
    let demo = isDemo
    forget()
    if !demo { try? await api.signOut() }
  }

  func forget() {
    playback.discard()
    // What was about to be sent isn't for the next server.
    hideUndo()
    pendingMarkAll = nil
    scrolledRead = []
    // Leaving the demo: back to an empty address to connect to.
    if isDemo {
      server = ""
      serverVersion = nil
    }
    token = ""
    me = nil
    feeds = []
    items = []
    articles = [:]
    queue = []
    hasQueue = false
    latestUnread = []
    since = nil
    UserDefaults.standard.removeObject(forKey: Self.backgroundSince)
    Pictures.shared.removeAll()
    updateWidgets()
    Downloads.shared.removeAll()
    outbox = Outbox()
    Cache.clear()
  }

  // MARK: Face ID lock

  func lockIfEnabled() {
    if lockEnabled { isLocked = true }
  }

  func unlock() async {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
      // No passcode set: there is nothing to unlock with.
      isLocked = false
      return
    }
    let ok = try? await context.evaluatePolicy(
      .deviceOwnerAuthentication, localizedReason: "Unlock your feeds")
    isLocked = !(ok ?? false)
  }
}
