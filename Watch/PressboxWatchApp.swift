// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// The Watch app: plays the episodes of Up Next that the iPhone copied here,
/// and controls what plays on the iPhone.
@main
struct PressboxWatchApp: App {
  @State private var link: PhoneLink
  @State private var player: WatchPlayer

  init() {
    let link = PhoneLink.shared
    let player = WatchPlayer(link: link)
    link.player = player
    link.start()
    _link = State(initialValue: link)
    _player = State(initialValue: player)
  }

  var body: some Scene {
    WindowGroup {
      HomeView()
        .environment(link)
        .environment(player)
    }
  }
}

/// The player screens the home list opens.
enum Screen: Hashable {
  /// What plays on the watch.
  case watch
  /// What plays on the iPhone.
  case phone
}

struct HomeView: View {
  @Environment(PhoneLink.self) private var link
  @Environment(WatchPlayer.self) private var player
  @State private var path: [Screen] = []

  var body: some View {
    NavigationStack(path: $path) {
      List {
        if let message = player.errorMessage ?? link.errorMessage {
          Text(message).font(.footnote).foregroundStyle(.red)
        }
        if let episode = player.episode {
          Section("On Apple Watch") {
            NavigationLink(value: Screen.watch) {
              EpisodeRow(episode: episode, symbol: Self.symbol(playing: player.isPlaying))
            }
          }
        }
        Section("On iPhone") {
          if let episode = link.remote.nowPlaying {
            NavigationLink(value: Screen.phone) {
              EpisodeRow(episode: episode, symbol: Self.symbol(playing: link.remote.isPlaying))
            }
          } else {
            Text(link.remote.configured ? "Nothing playing" : "Pair pressbox on your iPhone")
              .foregroundStyle(.secondary)
          }
        }
        librarySection
        upNextSection
      }
      .navigationTitle("pressbox")
      .navigationDestination(for: Screen.self) { screen in
        switch screen {
        case .watch: WatchPlayerView()
        case .phone: PhonePlayerView()
        }
      }
    }
  }

  private static func symbol(playing: Bool) -> String {
    playing ? "speaker.wave.2.fill" : "pause.fill"
  }

  /// The episodes on the watch: tap to play here.
  @ViewBuilder private var librarySection: some View {
    let waiting = link.library.filter { !player.isCurrent($0) }
    Section {
      if link.library.isEmpty {
        Text("The first episodes of Up Next appear here once your iPhone copies them.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      ForEach(waiting) { episode in
        Button {
          Task {
            await player.play(episode)
            if player.isCurrent(episode) { path = [.watch] }
          }
        } label: {
          EpisodeRow(episode: episode, symbol: "applewatch")
        }
      }
    } header: {
      Text("Play on Apple Watch")
    }
  }

  /// Up Next on the phone: tap to play there.
  @ViewBuilder private var upNextSection: some View {
    if !link.remote.upNext.isEmpty {
      Section("Up Next on iPhone") {
        ForEach(link.remote.upNext) { episode in
          Button {
            link.send(.play(episode.id))
            if link.errorMessage == nil { path = [.phone] }
          } label: {
            EpisodeRow(episode: episode, symbol: "iphone")
          }
        }
      }
    }
  }
}

struct EpisodeRow: View {
  let episode: WatchEpisode
  let symbol: String

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Image(systemName: symbol)
        .foregroundStyle(.tint)
        .imageScale(.small)
      VStack(alignment: .leading) {
        Text(episode.title).lineLimit(2)
        Text(episode.feed)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }
}

/// Playing on the watch.
struct WatchPlayerView: View {
  @Environment(WatchPlayer.self) private var player
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    if let episode = player.episode {
      PlayerControls(
        state: PlayerControls.Model(
          title: episode.title, subtitle: player.chapter?.title ?? episode.feed,
          position: player.position, duration: player.duration, isPlaying: player.isPlaying,
          rate: player.rate, hasChapters: !episode.chapters.isEmpty,
          skipBack: player.skipBack, skipForward: player.skipForward),
        toggle: { player.togglePause() },
        skip: { player.skip(forward: $0) },
        chapter: { player.jumpChapter(next: $0) },
        nextRate: { player.nextRate() })
    } else {
      // Finished, with nothing after it here.
      ContentUnavailableView("Nothing playing", systemImage: "applewatch")
    }
  }
}

/// Controlling the iPhone's player. Its position moves on from the last the
/// phone said, every second, while it plays.
struct PhonePlayerView: View {
  @Environment(PhoneLink.self) private var link

  var body: some View {
    let remote = link.remote
    if let episode = remote.nowPlaying {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        let position = remote.position(at: context.date)
        PlayerControls(
          state: PlayerControls.Model(
            title: episode.title, subtitle: episode.chapter(at: position)?.title ?? episode.feed,
            position: position, duration: episode.duration, isPlaying: remote.isPlaying,
            rate: remote.rate, hasChapters: !episode.chapters.isEmpty,
            skipBack: remote.skipBack, skipForward: remote.skipForward),
          toggle: { link.send(.togglePause) },
          skip: { link.send(.skip(forward: $0)) },
          chapter: { link.send(.chapter(next: $0)) },
          nextRate: { link.send(.rate(speed(after: remote.rate))) })
      }
      .overlay(alignment: .bottom) {
        if !link.reachable {
          Label("iPhone not in reach", systemImage: "iphone.slash")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
    } else {
      ContentUnavailableView("Nothing playing on iPhone", systemImage: "iphone")
    }
  }
}

/// The player's screen, for the watch's player or the phone's.
struct PlayerControls: View {
  struct Model {
    let title: String
    /// The chapter, else the podcast.
    let subtitle: String
    let position: Double
    let duration: Double?
    let isPlaying: Bool
    let rate: Float
    let hasChapters: Bool
    let skipBack: Double
    let skipForward: Double
  }

  let state: Model
  let toggle: () -> Void
  let skip: (_ forward: Bool) -> Void
  let chapter: (_ next: Bool) -> Void
  let nextRate: () -> Void

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        VStack(spacing: 2) {
          Text(state.title)
            .font(.headline)
            .lineLimit(2)
            .multilineTextAlignment(.center)
          Text(state.subtitle)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        progress
        HStack {
          Button {
            skip(false)
          } label: {
            Image(systemName: "gobackward.\(Int(state.skipBack))")
          }
          .accessibilityLabel("Back \(Int(state.skipBack)) seconds")
          Button(action: toggle) {
            Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
              .font(.title2)
          }
          .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
          Button {
            skip(true)
          } label: {
            Image(systemName: "goforward.\(Int(state.skipForward))")
          }
          .accessibilityLabel("Forward \(Int(state.skipForward)) seconds")
        }
        HStack {
          if state.hasChapters {
            Button {
              chapter(false)
            } label: {
              Image(systemName: "backward.end.fill")
            }
            .accessibilityLabel("Previous chapter")
          }
          Button(speedLabel(state.rate), action: nextRate)
            .accessibilityLabel("Speed \(speedLabel(state.rate))")
          if state.hasChapters {
            Button {
              chapter(true)
            } label: {
              Image(systemName: "forward.end.fill")
            }
            .accessibilityLabel("Next chapter")
          }
        }
        .font(.footnote)
      }
    }
  }

  @ViewBuilder private var progress: some View {
    if let duration = state.duration, duration > 0 {
      VStack(spacing: 2) {
        ProgressView(value: min(state.position, duration), total: duration)
        HStack {
          Text(formatTime(state.position))
          Spacer()
          Text("-" + formatTime(duration - state.position))
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(.secondary)
      }
    } else {
      Text(formatTime(state.position))
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
  }
}
