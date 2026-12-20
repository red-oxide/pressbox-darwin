// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import CarPlay
import Observation
import UIKit

/// CarPlay's scene: iOS makes this when the iPhone connects to a car, also with
/// the app closed or the iPhone locked. It is named in Info.plist (project.yml).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var screens: CarPlayScreens?

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    let screens = CarPlayScreens(interfaceController, store: .shared)
    self.screens = screens
    screens.start()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    screens?.stop()
    screens = nil
  }
}

/// The CarPlay screens, all for podcasts: Up Next, Podcasts and Downloaded as
/// tabs, and the system's Now Playing screen, which takes what plays and its
/// buttons from `Playback`'s Now Playing info and remote commands.
@MainActor
final class CarPlayScreens: NSObject {
  private enum Content: Equatable {
    case upNext
    case podcasts
    case downloaded
    case podcast(String)
  }

  /// A list, and what it shows now.
  @MainActor
  private final class Screen {
    let template: CPListTemplate
    let content: Content
    var rows: [CarRow]?
    var items: [CPListItem] = []

    init(_ content: Content, title: String) {
      self.content = content
      template = CPListTemplate(title: title, sections: [])
    }
  }

  private let interface: CPInterfaceController
  private let store: Store
  private var playback: Playback { store.playback }
  private let nowPlaying = CPNowPlayingTemplate.shared

  private var tabs: [Screen] = []
  /// Lists opened from the tabs or Now Playing.
  private var opened: [Screen] = []
  /// Podcasts' episodes as the server last gave them, by feed id.
  private var episodes: [String: [Item]] = [:]
  private var isStopped = false
  /// Counts the updates: only the last one's watch for changes matters.
  private var updates = 0
  private var following: Task<Void, Never>?
  /// What Now Playing's buttons and an alert were last made for.
  private var hadChapters: Bool?
  private var lastPlayed: Int64?
  private var lastError: String?

  init(_ interface: CPInterfaceController, store: Store) {
    self.interface = interface
    self.store = store
  }

  func start() {
    tabs = [
      tab(.upNext, "Up Next", symbol: NowPlayingView.upNextSymbol),
      tab(.podcasts, "Podcasts", symbol: "square.stack"),
      tab(.downloaded, "Downloaded", symbol: "arrow.down.circle"),
    ]
    nowPlaying.add(self)
    nowPlaying.isAlbumArtistButtonEnabled = true
    nowPlaying.upNextTitle = "Up Next"
    lastError = playback.errorMessage
    update()
    interface.setRootTemplate(
      CPTabBarTemplate(templates: tabs.map(\.template)), animated: false
    ) { _, _ in }
    Task { await store.restorePlayback() }
    following = Task { [store] in
      guard store.isConfigured else { return }
      await store.catchUp()
      store.catchUpPlayback()
      // The app's window only listens while it is on the iPhone's screen.
      await store.followChanges()
    }
  }

  func stop() {
    isStopped = true
    following?.cancel()
    nowPlaying.remove(self)
  }

  private func tab(_ content: Content, _ title: String, symbol: String) -> Screen {
    let screen = Screen(content, title: title)
    screen.template.tabTitle = title
    screen.template.tabImage = UIImage(systemName: symbol)
    return screen
  }

  // MARK: Keeping up

  /// Shows things as they are now, and again after anything they came from
  /// changes.
  private func update() {
    guard !isStopped else { return }
    updates += 1
    let watch = updates
    let screens = tabs + opened
    var error: String?
    var chapters = false
    var played: Int64?
    let rows = withObservationTracking {
      error = playback.errorMessage
      chapters = playback.chapters.contains { !$0.isHidden }
      played = playback.item?.id
      nowPlaying.isUpNextButtonEnabled = store.hasQueue
      return screens.map { self.rows(for: $0.content) }
    } onChange: { [weak self] in
      // Told before the change, and the position moves every second: look again
      // in a moment, once.
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(250))
        guard let self, watch == self.updates else { return }
        self.update()
      }
    }
    for (screen, rows) in zip(screens, rows) { show(rows, on: screen) }
    if chapters != hadChapters {
      hadChapters = chapters
      updateButtons(chapters: chapters)
    }
    if played != lastPlayed {
      lastPlayed = played
      // Another was played, or finished: which are played has changed.
      for case .podcast(let feed) in opened.map(\.content) { load(feed) }
    }
    if error != lastError {
      lastError = error
      if let error { alert(error) }
    }
  }

  private func rows(for content: Content) -> [CarRow] {
    switch content {
    case .upNext:
      return CarLists.upNext(queue: store.queue, current: playback.item).map {
        row($0, lead: store.feedTitle($0.feedId))
      }
    case .podcasts:
      return CarLists.podcasts(store.feeds)
    case .downloaded:
      return Downloads.shared.saved.keys.compactMap { store.item($0) }
        .sorted { ($0.published, $0.id) > ($1.published, $1.id) }
        .map { row($0, lead: store.feedTitle($0.feedId)) }
    case .podcast(let feed):
      return list(of: feed).map {
        row($0, lead: $0.publishedDate.formatted(.dateTime.month(.abbreviated).day()))
      }
    }
  }

  private func row(_ item: Item, lead: String) -> CarRow {
    CarLists.episode(
      item, lead: lead, picture: store.picture(for: item),
      playing: playback.item.map {
        CarLists.Playing(id: $0.id, position: playback.position, duration: playback.duration)
      },
      downloaded: Downloads.shared.saved[item.id] != nil)
  }

  /// A podcast's episodes: the server's list, or what the app has of it.
  private func list(of feed: String) -> [Item] {
    if let loaded = episodes[feed] { return loaded.map { store.item($0.id) ?? $0 } }
    return CarLists.known(
      store.queue + store.items + Array(store.articles.values)
        + Array(Downloads.shared.episodes.values),
      feed: feed)
  }

  /// Changes the rows in place where it can: replacing a list scrolls it back
  /// to the top.
  private func show(_ rows: [CarRow], on screen: Screen) {
    let rows = Array(rows.prefix(CPListTemplate.maximumItemCount))
    guard rows != screen.rows else { return }
    if let old = screen.rows, old.map(\.target) == rows.map(\.target) {
      for (i, row) in rows.enumerated() where row != old[i] {
        fill(screen.items[i], with: row, old: old[i], on: screen)
      }
    } else {
      screen.items = rows.map { row in
        let item = CPListItem(text: row.title, detailText: row.detail)
        item.handler = { [weak self] _, done in
          self?.choose(row.target)
          done()
        }
        fill(item, with: row, old: nil, on: screen)
        return item
      }
      screen.template.updateSections(
        screen.items.isEmpty ? [] : [CPListSection(items: screen.items)])
    }
    screen.rows = rows
    if rows.isEmpty { explainEmpty(screen) }
  }

  private func fill(_ item: CPListItem, with row: CarRow, old: CarRow?, on screen: Screen) {
    if row.title != old?.title { item.setText(row.title) }
    if row.detail != old?.detail { item.setDetailText(row.detail) }
    item.isPlaying = row.isCurrent
    item.playingIndicatorLocation = .trailing
    switch row.target {
    case .podcast:
      item.accessoryType = .disclosureIndicator
    case .episode:
      item.playbackProgress = row.progress
      // Saved episodes play without a connection; in Downloaded, all are.
      let mark = row.isDownloaded && !row.isCurrent && screen.content != .downloaded
      item.setAccessoryImage(mark ? UIImage(systemName: "arrow.down.circle.fill") : nil)
    }
    if old == nil || row.picture != old?.picture { setPicture(row.picture, on: item) }
  }

  private func setPicture(_ picture: Picture?, on item: CPListItem) {
    let cached = picture.flatMap { Pictures.shared.cached($0, .small) }
    item.setImage(cached ?? UIImage(systemName: "waveform"))
    guard cached == nil, let picture else { return }
    Task {
      if let image = await Pictures.shared.load(picture, .small, api: store.api) {
        item.setImage(image)
      }
    }
  }

  private func explainEmpty(_ screen: Screen) {
    let (title, detail): (String, String) =
      if !store.isConfigured {
        ("Not Set Up", "Open pressbox on your iPhone to connect to your server.")
      } else {
        switch screen.content {
        case .upNext: ("Up Next Is Empty", "Play an episode from Podcasts.")
        case .podcasts: ("No Podcasts", "None of your feeds have episodes.")
        case .downloaded: ("Nothing Downloaded", "Saved episodes play without a connection.")
        case .podcast:
          store.isOffline
            ? ("No Connection", "Your server can't be reached.") : ("No Episodes", "")
        }
      }
    screen.template.emptyViewTitleVariants = [title]
    screen.template.emptyViewSubtitleVariants = detail.isEmpty ? [] : [detail]
  }

  // MARK: Choosing

  private func choose(_ target: CarRow.Target) {
    switch target {
    case .podcast(let feed): open(.podcast(feed), title: store.feedTitle(feed))
    case .episode(let id): play(id)
    }
  }

  private func play(_ id: Int64) {
    if playback.item?.id == id {
      // Tapping what plays opens it, rather than pausing it.
      if !playback.isPlaying { playback.resume() }
    } else if let item = store.item(id) ?? episodes.values.joined().first(where: { $0.id == id }) {
      // The sound only, also of a saved video.
      Task { await playback.play(item, video: false) }
    } else {
      return
    }
    showNowPlaying()
  }

  /// Now Playing can be on the stack only once.
  private func showNowPlaying() {
    if interface.topTemplate === nowPlaying { return }
    if interface.templates.contains(where: { $0 === nowPlaying }) {
      interface.pop(to: nowPlaying, animated: true) { _, _ in }
    } else {
      interface.pushTemplate(nowPlaying, animated: true) { _, _ in }
    }
  }

  private func open(_ content: Content, title: String) {
    // Forget the ones gone back from.
    opened.removeAll { screen in !interface.templates.contains { $0 === screen.template } }
    let screen = Screen(content, title: title)
    opened.append(screen)
    if case .podcast(let feed) = content { load(feed) }
    update()
    interface.pushTemplate(screen.template, animated: true) { _, _ in }
  }

  private func load(_ feed: String) {
    Task {
      // Without a connection, what the app has stays up.
      guard
        let page = try? await store.api.items(
          source: .feed(feed), unreadOnly: false, media: true, limit: 50)
      else { return }
      episodes[feed] = page.items
      update()
    }
  }

  private func alert(_ message: String) {
    guard interface.presentedTemplate == nil else { return }
    let ok = CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
      self?.interface.dismissTemplate(animated: true) { _, _ in }
    }
    interface.presentTemplate(
      CPAlertTemplate(titleVariants: [message], actions: [ok]), animated: true
    ) { _, _ in }
  }

  // MARK: Now Playing

  /// The speed, and the chapters when the episode has any.
  private func updateButtons(chapters: Bool) {
    var buttons: [CPNowPlayingButton] = [
      CPNowPlayingPlaybackRateButton { [weak self] _ in self?.playback.nextRate() }
    ]
    if chapters, let image = UIImage(systemName: "list.bullet") {
      buttons.append(
        CPNowPlayingImageButton(image: image) { [weak self] _ in self?.openChapters() }
      )
    }
    nowPlaying.updateNowPlayingButtons(buttons)
  }

  private func openChapters() {
    let chapters = playback.chapters.filter { !$0.isHidden }
    guard !chapters.isEmpty else { return }
    let episode = playback.item?.id
    let items = chapters.prefix(CPListTemplate.maximumItemCount).map { chapter in
      let item = CPListItem(
        text: chapter.title ?? "Chapter", detailText: formatTime(chapter.start))
      item.isPlaying = chapter == playback.chapter
      item.handler = { [weak self] _, done in
        if let self {
          // Unless it went on to the next episode meanwhile.
          if playback.item?.id == episode { playback.seek(to: chapter.start) }
          showNowPlaying()
        }
        done()
      }
      return item
    }
    interface.pushTemplate(
      CPListTemplate(title: "Chapters", sections: [CPListSection(items: items)]), animated: true
    ) { _, _ in }
  }
}

// CarPlay calls these on the main thread.
extension CarPlayScreens: CPNowPlayingTemplateObserver {
  nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate)
  {
    MainActor.assumeIsolated { open(.upNext, title: "Up Next") }
  }

  /// The podcast's name.
  nonisolated func nowPlayingTemplateAlbumArtistButtonTapped(
    _ nowPlayingTemplate: CPNowPlayingTemplate
  ) {
    MainActor.assumeIsolated {
      guard let item = playback.item else { return }
      open(.podcast(item.feedId), title: store.feedTitle(item.feedId))
    }
  }
}
