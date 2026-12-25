// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// The Apple TV app: podcasts and their videos from a pressbox server. No
/// news: that's for the iPhone and the other clients.
@main
struct PressboxTVApp: App {
  @State private var store = TVStore()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      Group {
        if store.isConfigured {
          HomeView()
        } else {
          SetupView()
        }
      }
      .environment(store)
      .fullScreenCover(
        isPresented: Binding(
          get: { store.player.isPresented }, set: { store.player.isPresented = $0 }),
        onDismiss: { store.player.closed() }
      ) {
        PlayerScreen(player: store.player).ignoresSafeArea()
      }
      .task(id: store.server + " " + store.token) {
        await store.reload()
      }
      // Hears of changes while the app is open.
      .task(id: scenePhase == .active ? store.server + " " + store.token : nil) {
        if scenePhase == .active { await store.followChanges() }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { Task { await store.reload() } }
      }
    }
  }
}

/// The tabs along the top.
struct HomeView: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    TabView {
      Tab("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        NavigationStack { UpNextView() }
      }
      Tab("Podcasts", systemImage: "square.stack") {
        NavigationStack { PodcastsView() }
      }
      Tab("Settings", systemImage: "gear") {
        NavigationStack { TVSettingsView() }
      }
    }
  }
}
