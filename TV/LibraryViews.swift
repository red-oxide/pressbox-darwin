// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import AVKit
import SwiftUI

/// The system's player, with the episode's artwork behind audio.
struct PlayerScreen: UIViewControllerRepresentable {
  let player: TVPlayer

  func makeUIViewController(context: Context) -> AVPlayerViewController {
    let controller = AVPlayerViewController()
    controller.player = player.player
    let artwork = UIImageView()
    artwork.contentMode = .scaleAspectFit
    artwork.translatesAutoresizingMaskIntoConstraints = false
    if let overlay = controller.contentOverlayView {
      overlay.backgroundColor = .black
      overlay.addSubview(artwork)
      NSLayoutConstraint.activate([
        artwork.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
        artwork.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
        artwork.widthAnchor.constraint(equalTo: overlay.heightAnchor, multiplier: 0.6),
        artwork.heightAnchor.constraint(equalTo: artwork.widthAnchor),
      ])
    }
    context.coordinator.artwork = artwork
    return controller
  }

  func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
    // Read here, so SwiftUI calls this again when they change.
    let video = player.isVideo
    context.coordinator.artwork?.image = video ? nil : player.artwork
    controller.contentOverlayView?.backgroundColor = video ? .clear : .black
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  final class Coordinator {
    var artwork: UIImageView?
  }
}

/// An episode as a card: artwork, title, and the podcast and time left.
struct EpisodeCard: View {
  @Environment(TVStore.self) private var store
  let item: Item
  /// Before the length: the podcast, or the date in a podcast's own list.
  let lead: String?

  var body: some View {
    let row = CarLists.episode(
      item, lead: lead, picture: store.picture(for: item),
      playing: nil, downloaded: false)
    Button {
      Task { await store.player.play(item) }
    } label: {
      VStack(alignment: .leading, spacing: 12) {
        ArtworkView(picture: row.picture, title: store.feedTitle(item.feedId))
          .overlay(alignment: .bottom) {
            if row.progress > 0 && row.progress < 1 {
              ProgressView(value: row.progress).tint(Color.accentColor).padding(12)
            }
          }
        Text(item.title).font(.callout).lineLimit(2)
        if let detail = row.detail {
          Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      .frame(width: 300)
    }
    .buttonStyle(.borderless)
    .contextMenu { EpisodeMenu(item: item) }
  }
}

/// What holding Select on an episode offers.
struct EpisodeMenu: View {
  @Environment(TVStore.self) private var store
  let item: Item

  var body: some View {
    Button("Play", systemImage: "play.fill") { Task { await store.player.play(item) } }
    if store.hasQueue {
      Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        Task { await store.enqueue(item, next: true) }
      }
      if store.isQueued(item) {
        Button("Remove from Up Next", systemImage: "minus.circle") {
          Task { await store.dequeue(item) }
        }
      } else {
        Button("Add to Up Next", systemImage: "text.badge.plus") {
          Task { await store.enqueue(item) }
        }
      }
    }
    let current = store.item(item.id) ?? item
    Button(
      current.read ? "Mark as Unplayed" : "Mark as Played",
      systemImage: current.read ? "circle" : "checkmark.circle"
    ) {
      Task { await store.setRead(current, !current.read) }
    }
  }
}

/// A grid of episode cards, or a note when there are none.
struct EpisodeGrid<Empty: View>: View {
  let items: [Item]
  let lead: (Item) -> String?
  @ViewBuilder let empty: () -> Empty

  var body: some View {
    if items.isEmpty {
      empty()
    } else {
      ScrollView {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 300, maximum: 300), spacing: 60)],
          alignment: .leading, spacing: 60
        ) {
          ForEach(items) { EpisodeCard(item: $0, lead: lead($0)) }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 40)
      }
    }
  }
}

struct UpNextView: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    // What was playing first, so it is one click away.
    let items = CarLists.upNext(queue: store.queue, current: store.player.item)
    EpisodeGrid(items: items, lead: { store.feedTitle($0.feedId) }) {
      ContentUnavailableView {
        Label(
          store.hasQueue ? "Up Next Is Empty" : "No Up Next",
          systemImage: "text.line.first.and.arrowtriangle.forward")
      } description: {
        Text(
          store.hasQueue
            ? "Hold Select on an episode, in Podcasts, to add it."
            : "Your server is too old to keep an Up Next queue.")
      }
    }
    .overlay(alignment: .top) { StatusLine() }
  }
}

struct PodcastsView: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    let rows = CarLists.podcasts(store.feeds)
    Group {
      if rows.isEmpty {
        ContentUnavailableView(
          store.isLoading ? "Loading…" : "No Podcasts", systemImage: "square.stack",
          description: Text(store.isLoading ? "" : "None of your feeds have episodes."))
      } else {
        ScrollView {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 300, maximum: 300), spacing: 60)],
            alignment: .leading, spacing: 60
          ) {
            ForEach(rows, id: \.target) { row in
              if case .podcast(let feed) = row.target {
                NavigationLink(value: feed) {
                  VStack(alignment: .leading, spacing: 12) {
                    ArtworkView(picture: row.picture, title: row.title)
                    Text(row.title).font(.callout).lineLimit(1)
                    Text(row.detail ?? " ").font(.caption).foregroundStyle(.secondary)
                  }
                  .frame(width: 300)
                }
                .buttonStyle(.borderless)
              }
            }
          }
          .padding(.horizontal, 80)
          .padding(.vertical, 40)
        }
      }
    }
    .navigationDestination(for: String.self) { PodcastView(feed: $0) }
    .overlay(alignment: .top) { StatusLine() }
  }
}

/// A podcast's newest episodes.
struct PodcastView: View {
  @Environment(TVStore.self) private var store
  let feed: String

  var body: some View {
    let items = store.episodes[feed]
    EpisodeGrid(
      items: items ?? [],
      lead: { $0.publishedDate.formatted(.dateTime.month(.abbreviated).day().year()) }
    ) {
      if items == nil {
        ProgressView()
      } else {
        ContentUnavailableView("No Episodes", systemImage: "waveform")
      }
    }
    .navigationTitle(store.feedTitle(feed))
    .task { await store.loadEpisodes(feed) }
  }
}

/// Says when the server can't be reached, or refused something.
struct StatusLine: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    if let message = store.errorMessage
      ?? (store.isOffline ? "Your server can't be reached." : nil)
    {
      Text(message).font(.caption).foregroundStyle(.secondary).padding(.top, 8)
    }
  }
}
