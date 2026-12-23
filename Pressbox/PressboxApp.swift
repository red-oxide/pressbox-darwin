// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

@main
struct PressboxApp: App {
  @State private var store = Store.shared

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environment(store)
    }
    // The menu bar on iPad.
    .commands { FeedCommands(store: store) }
    .backgroundTask(.appRefresh(Store.refreshTaskID)) {
      await Store.backgroundRefresh()
    }
    // Episode downloads that finished while the app was away.
    .backgroundTask(.urlSession(Downloads.sessionID)) {
      await Downloads.shared.handleBackgroundEvents()
    }
  }
}

/// Menu commands, in the iPad's menu bar, for what
/// pull-to-refresh and the toolbars do on iPhone.
struct FeedCommands: Commands {
  let store: Store

  var body: some Commands {
    CommandGroup(after: .toolbar) {
      Button("Reload") {
        Task { await store.reload() }
      }
      .keyboardShortcut("r")
      .disabled(!store.isConfigured)
      Button("Refresh Feeds on Server") {
        Task { await store.refreshServer() }
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])
      .disabled(!store.isConfigured || store.isLoading)
    }
  }
}

struct ContentView: View {
  @Environment(Store.self) private var store
  @Environment(\.scenePhase) private var scenePhase
  @State private var selectedItem: Item.ID?
  @State private var showSettings = false
  /// The list and the item open, kept with the window: when iOS closes the
  /// app in the background, it reopens where it was. Swiping it away in the
  /// app switcher discards these, and it starts afresh.
  @SceneStorage("source") private var savedSource = ""
  @SceneStorage("selectedItem") private var savedItem = 0
  /// The column showing when the split view is stacked. The feed and item
  /// lists are grids of tiles, which don't push and pop the stack by
  /// themselves as a list's selection does, so it follows the selection,
  /// and going back (Back, or swiping from the edge) clears it.
  @State private var compactColumn: NavigationSplitViewColumn = .sidebar

  @Environment(\.horizontalSizeClass) private var sizeClass

  /// The split view's columns are stacked, one screen at a time, so each
  /// screen gets Back (and Home) in its bottom toolbar. Clearing a column's
  /// selection pops back to it.
  private var stacked: Bool { sizeClass == .compact }

  /// The deepest column with something selected to show.
  private var selectedColumn: NavigationSplitViewColumn {
    if selectedItem != nil { return .detail }
    return store.source == nil ? .sidebar : .content
  }

  /// The article column shows an episode.
  private var episodeOpen: Bool {
    selectedItem.flatMap { store.item($0) }?.isEpisode ?? false
  }

  var body: some View {
    NavigationSplitView(preferredCompactColumn: $compactColumn) {
      FeedListView(showSettings: $showSettings)
        .environment(\.showsMiniPlayer, stacked)
    } content: {
      ItemListView(selection: $selectedItem)
        .environment(\.navigation, stacked ? Navigation(back: { store.source = nil }) : nil)
        // Side by side, it moves here from the article column while an
        // episode is open there.
        .environment(\.showsMiniPlayer, stacked || episodeOpen)
    } detail: {
      if let id = selectedItem, let item = store.item(id) {
        ArticleView(item: item)
          .environment(
            \.navigation,
            stacked
              ? Navigation(
                back: { selectedItem = nil },
                home: {
                  selectedItem = nil
                  store.source = nil
                }) : nil
          )
          // An episode's bottom bar has Play, so the mini player stays off
          // its page.
          .environment(\.showsMiniPlayer, !item.isEpisode)
      } else {
        ContentUnavailableView("No item selected", systemImage: "doc.text")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .themedScreen()
          .miniPlayerAbove()
      }
    }
    .settings(isPresented: $showSettings)
    .sensoryFeedback(trigger: store.feedback) { _, new in new?.sensory }
    // pressbox://item/123, from the widgets.
    .onOpenURL { url in
      guard let id = WidgetStore.itemID(in: url) else { return }
      Task {
        await store.reveal(id)
        selectedItem = id
      }
    }
    .overlay {
      if store.isLocked {
        LockView()
      }
    }
    .onChange(of: store.source) { _, source in
      // In an array: JSONDecoder may not take a bare `null`.
      if let data = try? JSONEncoder().encode([source]) {
        savedSource = String(decoding: data, as: UTF8.self)
      }
    }
    .onChange(of: selectedItem) { _, id in savedItem = id.map(Int.init) ?? 0 }
    .onChange(of: selectedColumn, initial: true) { _, column in compactColumn = column }
    .onChange(of: compactColumn) { _, column in
      // Back to a column before the one selected: clear what's after it.
      guard stacked, column.depth < selectedColumn.depth else { return }
      if column.depth < NavigationSplitViewColumn.detail.depth { selectedItem = nil }
      if column.depth < NavigationSplitViewColumn.content.depth { store.source = nil }
    }
    .task {
      if store.isLocked { await store.unlock() }
      if store.isConfigured {
        await restoreState()
        await store.reload()
        // After reload: the position saved on the server is the latest.
        await store.restorePlayback()
      } else {
        showSettings = true
      }
    }
    // Hears of changes while the app is open, on whichever server it uses.
    .task(id: scenePhase == .active ? store.server + " " + store.token : nil) {
      if scenePhase == .active { await store.followChanges() }
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active:
        Task {
          if store.isLocked { await store.unlock() }
          if store.isConfigured { await store.catchUp() }
        }
      case .background:
        store.dismissUndoForBackground()
        store.lockIfEnabled()
        Store.scheduleBackgroundRefresh()
      default:
        break
      }
    }
  }
}

extension ContentView {
  /// Back to the list and item the window had open.
  fileprivate func restoreState() async {
    if let saved = try? JSONDecoder().decode([Source?].self, from: Data(savedSource.utf8)),
      let source = saved.first
    {
      store.source = source
    }
    guard selectedItem == nil, savedItem != 0 else { return }
    let id = Int64(savedItem)
    // From the offline cache, or the server.
    await store.reveal(id)
    if store.item(id) != nil { selectedItem = id }
  }
}

extension View {
  /// Settings, as a sheet.
  fileprivate func settings(isPresented: Binding<Bool>) -> some View {
    modifier(SettingsPresentation(isPresented: isPresented))
  }
}

private struct SettingsPresentation: ViewModifier {
  @Binding var isPresented: Bool

  func body(content: Content) -> some View {
    content.sheet(isPresented: $isPresented) {
      SettingsView()
    }
  }
}

/// Covers the app while it is locked, including in the app switcher.
struct LockView: View {
  @Environment(Store.self) private var store

  var body: some View {
    ZStack {
      Rectangle().fill(.regularMaterial).ignoresSafeArea()
      VStack(spacing: 16) {
        Image(systemName: "lock.fill").font(.largeTitle)
        Text("pressbox is locked").font(.headline)
        Button("Unlock") { Task { await store.unlock() } }
          .buttonStyle(.glassProminent)
      }
    }
  }
}

extension NavigationSplitViewColumn {
  /// Feeds, then items, then the article.
  fileprivate var depth: Int {
    switch self {
    case .sidebar: 0
    case .content: 1
    default: 2
    }
  }
}
