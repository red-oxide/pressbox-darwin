// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Observation
import WatchConnectivity

/// The watch's side of the link with the iPhone app (the messages are in
/// Core/WatchMessages.swift), and the episodes the phone copied here.
///
/// The watch never talks to the pressbox server: the phone may reach it over
/// a tailnet the watch isn't on. Everything goes through the phone, which
/// saves what was played here on the server.
@MainActor
@Observable
final class PhoneLink {
  static let shared = PhoneLink()

  /// The phone's player and Up Next, as it last said.
  private(set) var remote = RemoteState()
  /// The phone can be messaged now: in Bluetooth or Wi-Fi range.
  private(set) var reachable = false
  /// Episodes saved on the watch, in the order they play.
  private(set) var library: [WatchEpisode] = []
  var errorMessage: String?

  /// What plays here, so its episode isn't deleted while it plays.
  @ObservationIgnored weak var player: WatchPlayer?
  @ObservationIgnored private let delegate = SessionDelegate()
  private var session: WCSession? {
    WCSession.isSupported() ? .default : nil
  }

  private init() {
    library = Self.loadIndex().filter {
      FileManager.default.fileExists(atPath: Self.url(of: $0).path)
    }
  }

  func start() {
    guard let session else { return }
    session.delegate = delegate
    session.activate()
  }

  // MARK: Asking the phone

  /// Asks the phone's player to do something. Only while the phone is in
  /// reach: a command that arrived later would surprise.
  func send(_ command: RemoteCommand) {
    guard let session, session.activationState == .activated, session.isReachable else {
      errorMessage = "Your iPhone isn't in reach."
      return
    }
    errorMessage = nil
    session.sendMessage(
      WatchMessage.pack(command, as: WatchMessage.commandKey), replyHandler: nil
    ) { error in
      let message = error.localizedDescription
      Task { @MainActor in PhoneLink.shared.errorMessage = message }
    }
  }

  /// Tells the phone what was played here. Queued: delivered when the phone
  /// can be reached, even with its app closed.
  func report(_ report: WatchReport) {
    if case .position(let id, let seconds) = report, let i = index(id) {
      library[i].position = Double(seconds)
      saveIndex()
    }
    session?.transferUserInfo(WatchMessage.pack(report, as: WatchMessage.reportKey))
  }

  // MARK: Episodes on the watch

  func url(for episode: WatchEpisode) -> URL? {
    let url = Self.url(of: episode)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Deletes an episode's file: finished, or no longer wanted.
  func remove(_ id: Int64) {
    guard let i = index(id) else { return }
    try? FileManager.default.removeItem(at: Self.url(of: library[i]))
    library.remove(at: i)
    saveIndex()
    sendInventory()
  }

  private func index(_ id: Int64) -> Int? { library.firstIndex { $0.id == id } }

  /// A report on this episode is still on its way to the phone, so what
  /// the phone says of it is older than what is known here.
  private func reporting(_ id: Int64) -> Bool {
    (session?.outstandingUserInfoTransfers ?? []).contains { transfer in
      let report = WatchMessage.unpack(
        WatchReport.self, WatchMessage.reportKey, from: transfer.userInfo)
      switch report {
      case .some(.position(let reported, _)), .some(.finished(let reported)): return reported == id
      case .none: return false
      }
    }
  }

  /// Tells the phone which episodes are here, so it sends only the rest.
  private func sendInventory() {
    guard let session, session.activationState == .activated else { return }
    try? session.updateApplicationContext(
      WatchMessage.pack(WatchInventory(have: library.map(\.id)), as: WatchMessage.inventoryKey))
  }

  // MARK: From the session

  fileprivate func activated(_ state: RemoteState?, reachable: Bool) {
    self.reachable = reachable
    if let state { received(state) }
    sendInventory()
  }

  fileprivate func reachabilityChanged(_ reachable: Bool) {
    self.reachable = reachable
    if reachable { errorMessage = nil }
  }

  /// The phone's state: show it, and bring the episodes here in line with
  /// its library.
  fileprivate func received(_ state: RemoteState) {
    // Messages and the context can arrive out of order.
    guard state.written >= remote.written else { return }
    remote = state
    let playing = player?.episode?.id
    let order = state.library.map(\.id)
    let unwanted = WatchSync.toDelete(
      onWatch: Set(library.map(\.id)), library: order, playing: playing)
    for id in unwanted { remove(id) }
    // Titles, chapters and positions from the phone, unless the episode is
    // playing here or a report of it hasn't reached the phone yet. The file
    // keeps the extension it was saved with.
    for i in library.indices {
      let id = library[i].id
      guard id != playing, !reporting(id),
        var fresh = state.library.first(where: { $0.id == id })
      else { continue }
      fresh.ext = library[i].ext
      library[i] = fresh
    }
    // In Up Next's order; the one playing, if no longer in it, first.
    library.sort { (order.firstIndex(of: $0.id) ?? -1) < (order.firstIndex(of: $1.id) ?? -1) }
    saveIndex()
  }

  /// A file the phone sent, already moved into the Episodes folder.
  fileprivate func receivedFile(_ episode: WatchEpisode) {
    if let i = index(episode.id) {
      library[i] = episode
    } else {
      library.append(episode)
    }
    saveIndex()
    // Puts it in order, or deletes it if Up Next changed meanwhile.
    received(remote)
    sendInventory()
  }

  // MARK: Files

  /// Application Support/Episodes.
  nonisolated static var folder: URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return base.appending(path: "Episodes", directoryHint: .isDirectory)
  }

  nonisolated static func url(of episode: WatchEpisode) -> URL {
    folder.appending(path: episode.file)
  }

  private static var indexURL: URL {
    folder.deletingLastPathComponent().appending(path: "pressbox-watch.json")
  }

  private static func loadIndex() -> [WatchEpisode] {
    guard let data = try? Data(contentsOf: indexURL) else { return [] }
    return (try? JSONDecoder().decode([WatchEpisode].self, from: data)) ?? []
  }

  private func saveIndex() {
    guard let data = try? JSONEncoder().encode(library) else { return }
    try? FileManager.default.createDirectory(
      at: Self.folder.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: Self.indexURL, options: .atomic)
  }
}

/// The session's delegate. Its callbacks come on a queue of its own: a file
/// received has to be moved before `didReceive` returns; the rest goes to
/// `PhoneLink` on the main actor.
private final class SessionDelegate: NSObject, WCSessionDelegate {
  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    let state = WatchMessage.unpack(
      RemoteState.self, WatchMessage.stateKey, from: session.receivedApplicationContext)
    let reachable = session.isReachable
    Task { @MainActor in PhoneLink.shared.activated(state, reachable: reachable) }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    let reachable = session.isReachable
    Task { @MainActor in PhoneLink.shared.reachabilityChanged(reachable) }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any])
  {
    received(applicationContext)
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    received(message)
  }

  private func received(_ dictionary: [String: Any]) {
    guard let state = WatchMessage.unpack(RemoteState.self, WatchMessage.stateKey, from: dictionary)
    else { return }
    Task { @MainActor in PhoneLink.shared.received(state) }
  }

  func session(_ session: WCSession, didReceive file: WCSessionFile) {
    guard let metadata = file.metadata,
      let episode = WatchMessage.unpack(WatchEpisode.self, WatchMessage.episodeKey, from: metadata)
    else { return }
    let fileManager = FileManager.default
    var folder = PhoneLink.folder
    let destination = PhoneLink.url(of: episode)
    do {
      try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? folder.setResourceValues(values)
      try? fileManager.removeItem(at: destination)
      try fileManager.moveItem(at: file.fileURL, to: destination)
    } catch {
      return
    }
    Task { @MainActor in PhoneLink.shared.receivedFile(episode) }
  }
}
