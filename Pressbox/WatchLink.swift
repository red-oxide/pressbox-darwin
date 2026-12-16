// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import WatchConnectivity

/// The iPhone's side of the Watch app, over WatchConnectivity (the messages
/// are in Core/WatchMessages.swift).
///
/// - Tells the watch what this player is doing and what is in Up Next, so it
///   can show and control them.
/// - Does what the watch asks of this player: play or pause, skip, chapters,
///   speed, and playing an episode from Up Next.
/// - Copies the first episodes of Up Next to the watch, so they play there
///   without the phone, the network or the server (which may only be
///   reachable over a tailnet the watch isn't on). They are downloaded here
///   first, if they aren't yet.
/// - Saves on the server what the watch played: positions, and episodes
///   finished. The watch queues these, so they arrive even if this app
///   wasn't running.
@MainActor
final class WatchLink: NSObject {
  static let shared = WatchLink()

  private weak var store: Store?
  /// The episodes the watch has, as it last said.
  private var onWatch: Set<Int64> = []
  /// Chapters of the episodes sent, so they can be listed on the watch.
  private var chapters: [Int64: [Chapter]] = [:]
  private var isSyncing = false

  private var session: WCSession? { WCSession.isSupported() ? .default : nil }

  /// Starts listening to the watch. The store sets this up when it starts.
  func start(_ store: Store) {
    self.store = store
    guard let session else { return }
    session.delegate = self
    session.activate()
  }

  /// A watch is paired and has the Watch app.
  private var watchReady: Bool {
    guard let session, session.activationState == .activated else { return false }
    return session.isPaired && session.isWatchAppInstalled
  }

  /// Tells the watch what this player and Up Next are doing now, and brings
  /// the episodes on it up to date. Called with the widgets (after anything
  /// they show changes) and when the watch asks for something.
  func update() {
    guard let store, let session, watchReady else { return }
    let packed = WatchMessage.pack(makeState(store), as: WatchMessage.stateKey)
    // The context reaches the watch whenever it next can; a message gets
    // there at once if it is reachable now.
    try? session.updateApplicationContext(packed)
    if session.isReachable {
      session.sendMessage(packed, replyHandler: nil, errorHandler: nil)
    }
    Task { await syncFiles() }
  }

  /// An episode finished downloading here: it may be waiting to go to the
  /// watch.
  func downloaded() {
    Task { await syncFiles() }
  }

  private func makeState(_ store: Store) -> RemoteState {
    let playback = store.playback
    var state = RemoteState()
    state.configured = store.isConfigured
    if let item = playback.item {
      var episode = WatchEpisode(
        item, feed: store.feedTitle(item.feedId), chapters: playback.chapters)
      episode.position = playback.position
      episode.duration = playback.duration ?? episode.duration
      state.nowPlaying = episode
    }
    state.isPlaying = playback.isPlaying
    state.rate = playback.rate
    state.written = .now
    state.upNext = store.queue.filter { $0.id != playback.item?.id }.prefix(10).map {
      WatchEpisode($0, feed: store.feedTitle($0.feedId))
    }
    state.skipForward = playback.skipForward
    state.skipBack = playback.skipBack
    state.library = wanted(store).map { episode($0, store: store) }
    return state
  }

  /// The episodes that belong on the watch.
  private func wanted(_ store: Store) -> [Item] {
    store.watchSyncsUpNext ? WatchSync.wanted(queue: store.queue) : []
  }

  /// An episode as the watch gets it: with its chapters, if loaded, and the
  /// extension of the file downloaded here.
  private func episode(_ item: Item, store: Store) -> WatchEpisode {
    let ext = Downloads.shared.saved[item.id].map { Downloads.url(of: $0).pathExtension }
    return WatchEpisode(
      store.item(item.id) ?? item, feed: store.feedTitle(item.feedId),
      chapters: chapters[item.id] ?? [], ext: ext)
  }

  /// Sends the watch the episodes it should have and doesn't, and cancels
  /// sending ones it no longer should. (The watch deletes those itself,
  /// from the state's library.)
  private func syncFiles() async {
    guard let store, let session, watchReady, !isSyncing else { return }
    isSyncing = true
    defer { isSyncing = false }
    let wantedItems = wanted(store)
    let wantedIDs = Set(wantedItems.map(\.id))
    var sending = Set<Int64>()
    for transfer in session.outstandingFileTransfers {
      guard let id = Self.episodeID(of: transfer) else { continue }
      if wantedIDs.contains(id) { sending.insert(id) } else { transfer.cancel() }
    }
    let downloads = Downloads.shared
    let toSend = WatchSync.toSend(
      wanted: wantedItems.map(\.id), onWatch: onWatch, sending: sending)
    for id in toSend {
      guard let item = wantedItems.first(where: { $0.id == id }) else { continue }
      guard let download = downloads.saved[id] else {
        // Download it here first; it goes on to the watch when done.
        if downloads.state(id) == Downloads.State.none { downloads.download(item) }
        continue
      }
      // Saved as video, which is too big to send; its audio isn't saved.
      guard download.kind == .audio else { continue }
      if item.media?.chapters != nil, chapters[id] == nil {
        chapters[id] = await store.chapters(for: item)
      }
      let metadata = WatchMessage.pack(episode(item, store: store), as: WatchMessage.episodeKey)
      session.transferFile(Downloads.url(of: download), metadata: metadata)
    }
  }

  nonisolated private static func episodeID(of transfer: WCSessionFileTransfer) -> Int64? {
    guard let metadata = transfer.file.metadata else { return nil }
    return WatchMessage.unpack(WatchEpisode.self, WatchMessage.episodeKey, from: metadata)?.id
  }

  /// The watch was paired or unpaired, the app installed or removed, or it
  /// says which episodes it has.
  private func watchChanged(_ inventory: WatchInventory?) {
    if let inventory { onWatch = Set(inventory.have) }
    store?.watchAppInstalled = watchReady
    update()
  }

  /// Does what the watch asked of this player.
  private func apply(_ command: RemoteCommand) async {
    guard let store else { return }
    let playback = store.playback
    switch command {
    case .togglePause: await store.togglePlayback()
    case .skip(let forward): playback.skip(forward ? playback.skipForward : -playback.skipBack)
    case .seek(let seconds): playback.seek(to: seconds)
    case .chapter(let next): playback.jumpChapter(next: next)
    case .rate(let rate): playback.setRate(rate)
    case .play(let id):
      if let item = await lookUp(id) { await playback.play(item) }
    }
    update()
  }

  /// Saves what the watch played, here and on the server.
  private func record(_ report: WatchReport) async {
    guard let store else { return }
    switch report {
    case .position(let id, let seconds):
      // Playing here as well: this player's position is the one to keep.
      guard store.playback.item?.id != id else { return }
      if let item = await lookUp(id) {
        await store.savePosition(item, seconds)
      } else {
        _ = await store.send(.position(id, seconds))
      }
    case .finished(let id):
      onWatch.remove(id)
      if let item = await lookUp(id) {
        await store.finished(item)
      } else {
        // Not known here and the server out of reach: the server takes it
        // out of Up Next once it is read.
        _ = await store.send(.position(id, 0))
        _ = await store.send(.read(id, true))
      }
    }
    update()
  }

  /// An item from the lists here, or else from the server.
  private func lookUp(_ id: Int64) async -> Item? {
    guard let store else { return nil }
    if let item = store.item(id) { return item }
    return try? await store.api.item(id)
  }
}

// The session calls these on a queue of its own: they unpack what came and
// hand it to the main actor.
extension WatchLink: WCSessionDelegate {
  nonisolated func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    let inventory = WatchMessage.unpack(
      WatchInventory.self, WatchMessage.inventoryKey, from: session.receivedApplicationContext)
    Task { @MainActor in self.watchChanged(inventory) }
  }

  nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

  /// Switching to another watch: start again with it.
  nonisolated func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
    Task { @MainActor in self.watchChanged(nil) }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    Task { @MainActor in self.watchChanged(nil) }
  }

  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    guard
      let command = WatchMessage.unpack(RemoteCommand.self, WatchMessage.commandKey, from: message)
    else { return }
    Task { @MainActor in await self.apply(command) }
  }

  nonisolated func session(
    _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
  ) {
    let inventory = WatchMessage.unpack(
      WatchInventory.self, WatchMessage.inventoryKey, from: applicationContext)
    Task { @MainActor in self.watchChanged(inventory) }
  }

  nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    guard let report = WatchMessage.unpack(WatchReport.self, WatchMessage.reportKey, from: userInfo)
    else { return }
    Task { @MainActor in await self.record(report) }
  }

  nonisolated func session(
    _ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?
  ) {
    // A failed transfer is tried again at the next update, not at once: it
    // may keep failing.
    guard error == nil, let id = Self.episodeID(of: fileTransfer) else { return }
    Task { @MainActor in
      self.onWatch.insert(id)
      await self.syncFiles()
    }
  }
}
