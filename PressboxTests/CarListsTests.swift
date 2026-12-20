// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing

@testable import Pressbox

// What the CarPlay lists show (Core/CarLists.swift).

private func episode(
  _ id: Int64, feed: String = "show", position: Int = 0, duration: Int? = 3600, read: Bool = false,
  published: Int = 0, media: Bool = true
) throws -> Item {
  let length = duration.map { #","duration":\#($0)"# } ?? ""
  let mediaJSON =
    media
    ? #","media":{"enclosures":[{"url":"https://example.org/a.mp3","mime":"audio/mpeg"}]\#(length)}"#
    : ""
  let json = #"""
    {"id":\#(id),"feed_id":"\#(feed)","title":"Episode \#(id)","url":null,"author":null,
     "summary":null,"published":\#(published),"read":\#(read),"starred":false,
     "position":\#(position)\#(mediaJSON)}
    """#
  return try APIClient.decoder.decode(Item.self, from: Data(json.utf8))
}

private func feed(_ id: String, episodes: Int, unplayed: Int, archived: Bool = false) throws -> Feed
{
  let json = #"""
    {"id":"\#(id)","title":"\#(id)","url":"https://example.org","site_url":null,"tags":[],
     "unread":\#(unplayed),"total":\#(episodes + 1),"episodes":\#(episodes),
     "unread_episodes":\#(unplayed),"last_fetched":null,"last_error":null,
     "archived":\#(archived),"image":null,"medium":null}
    """#
  return try APIClient.decoder.decode(Feed.self, from: Data(json.utf8))
}

struct CarListsTests {
  @Test func upNextStartsWithTheEpisodeInThePlayer() throws {
    let queue = try [episode(1), episode(2), episode(3)]
    #expect(CarLists.upNext(queue: queue, current: nil).map(\.id) == [1, 2, 3])
    #expect(CarLists.upNext(queue: queue, current: queue[1]).map(\.id) == [2, 1, 3])
    #expect(try CarLists.upNext(queue: queue, current: episode(9)).map(\.id) == [9, 1, 2, 3])
  }

  @Test func podcastsWithUnplayedEpisodesComeFirst() throws {
    let rows = try CarLists.podcasts([
      feed("a", episodes: 4, unplayed: 0), feed("news", episodes: 0, unplayed: 0),
      feed("b", episodes: 4, unplayed: 2), feed("gone", episodes: 4, unplayed: 1, archived: true),
    ])
    #expect(rows.map(\.target) == [.podcast("b"), .podcast("a")])
    #expect(rows.map(\.detail) == ["2 unplayed", nil])
  }

  @Test func rowsSayHowMuchIsLeft() throws {
    let row = { (item: Item, playing: CarLists.Playing?) in
      CarLists.episode(item, lead: "Show", picture: nil, playing: playing, downloaded: false)
    }
    #expect(try row(episode(1), nil).detail == "Show · 1 hr")
    let started = try row(episode(1, position: 900), nil)
    #expect(started.detail == "Show · 45 min left")
    #expect(started.progress == 0.25)
    #expect(!started.isCurrent)
    #expect(try row(episode(1, position: 900, read: true), nil).detail == "Show · Played")
    #expect(try row(episode(1, duration: nil), nil).detail == "Show")
    // The player knows better than what was last saved.
    let playing = try row(
      episode(1, position: 900), CarLists.Playing(id: 1, position: 1800, duration: 3600))
    #expect(playing.isCurrent)
    #expect(playing.progress == 0.5)
    #expect(playing.detail == "Show · 30 min left")
  }

  @Test func aSecondOfPlayingLeavesTheRowAlone() throws {
    let item = try episode(1)
    let row = { (position: Double) in
      CarLists.episode(
        item, lead: nil, picture: nil,
        playing: CarLists.Playing(id: 1, position: position, duration: 3600), downloaded: true)
    }
    #expect(row(1000) == row(1001))
    #expect(row(1000) != row(1100))
  }

  @Test func lengths() {
    #expect(CarLists.lengthLabel(10) == "1 min")
    #expect(CarLists.lengthLabel(42 * 60) == "42 min")
    #expect(CarLists.lengthLabel(3600) == "1 hr")
    #expect(CarLists.lengthLabel(65 * 60) == "1 hr 5 min")
  }

  @Test func knownEpisodesOfAPodcast() throws {
    let items = try [
      episode(1, published: 10), episode(2, published: 30), episode(1, published: 10),
      episode(3, feed: "other", published: 40), episode(4, published: 50, media: false),
    ]
    #expect(CarLists.known(items, feed: "show").map(\.id) == [2, 1])
  }
}

#if canImport(CarPlay) && os(iOS)
  import CarPlay

  struct CarPlaySceneTests {
    /// Info.plist names the delegate in text: a renamed class would leave
    /// CarPlay with a blank screen.
    @Test func theSceneInTheInfoPlistExists() throws {
      let manifest = try #require(
        Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any])
      let roles = try #require(manifest["UISceneConfigurations"] as? [String: Any])
      let scenes = try #require(
        roles["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: Any]])
      let name = try #require(scenes.first?["UISceneDelegateClassName"] as? String)
      #expect(NSClassFromString(name) is CPTemplateApplicationSceneDelegate.Type)
    }
  }
#endif
