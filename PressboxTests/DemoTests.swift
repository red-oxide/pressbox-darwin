// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing

@testable import Pressbox

// The demo: APIClient against DemoServer, as the app uses it, and the state
// it keeps (against a library of each test's own, so they don't see each
// other's changes).

/// Sends a request to a library of the test's own, as APIClient would.
private func send(
  _ library: DemoLibrary, _ method: String, _ path: String, body: Encodable? = nil
) throws -> (Int, Data) {
  let url = try #require(URL(string: "demo:/api/v1\(path)"))
  let data = try body.map { try JSONEncoder().encode($0) }
  return DemoServer.answer(method, url, body: data, library: library)
}

private func decode<T: Decodable>(_ type: T.Type, _ answer: (Int, Data)) throws -> T {
  #expect(answer.0 == 200)
  return try APIClient.decoder.decode(type, from: answer.1)
}

struct DemoClientTests {
  let api = APIClient(server: Demo.server, token: Demo.token)

  @Test func listsTheFeedsWithTheirCounts() async throws {
    let feeds = try await api.feeds()
    #expect(feeds.map(\.title) == ["Box Score Daily", "Lab Notes", "The Bullpen"])
    let podcast = try #require(feeds.last)
    #expect(podcast.medium == "podcast")
    #expect(podcast.total == 3)
    #expect(podcast.episodes == 3)
    #expect(feeds.allSatisfy { $0.countsEpisodes })
  }

  @Test func servesAnEpisodeWithItsFiles() async throws {
    let page = try await api.items(source: .feed("bullpen"), unreadOnly: false)
    let episode = try #require(page.items.first)
    #expect(episode.title == "Episode 42: Building a bullpen")
    #expect(episode.content == nil)
    let full = try await api.item(episode.id)
    #expect(full.content?.contains("<p>") == true)

    let audio = try #require(full.media?.audio.flatMap { URL(string: $0.url) })
    #expect(audio.isFileURL)
    let wav = try Data(contentsOf: audio)
    #expect(wav.prefix(4) == Data("RIFF".utf8))
    #expect(wav.count == DemoFiles.wavLength(seconds: DemoContent.episodeSeconds))
    let art = try #require(URL(artwork: full.media?.image))
    #expect(try Data(contentsOf: art).prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))

    let chapters = try await api.chapters(episode.id)
    #expect(chapters.map(\.title) == DemoContent.chapters.map(\.1))
    #expect(chapters.last?.end == Double(DemoContent.episodeSeconds))
    let transcript = try #require(try await api.transcript(episode.id))
    #expect(transcript.segments.first?.speaker == "Host")
  }

  @Test func articlesHaveNoChapters() async throws {
    let page = try await api.items(source: .feed("lab-notes"), unreadOnly: false)
    let article = try #require(page.items.first)
    #expect(try await api.chapters(article.id).isEmpty)
    #expect(try await api.transcript(article.id) == nil)
  }

  @Test func pairingWaitsForever() async throws {
    let start = try await api.pairStart(name: "Phone")
    #expect(try await api.pairPoll(start.pollId) == nil)
    #expect(try await api.me().admin == false)
  }

  @Test func otherServersStillUseTheNetwork() {
    #expect(!Demo.isDemo("https://rss.example.org"))
    #expect(Demo.isDemo(" demo: "))
  }
}

struct DemoLibraryTests {
  let library = DemoLibrary()

  @Test func readItemsLeaveUpNextAndTheUnreadCounts() throws {
    let queue = try decode(Queue.self, send(library, "GET", "/queue"))
    let first = try #require(queue.items.first)
    #expect(queue.items.count == 2)

    _ = try send(library, "PUT", "/items/\(first.id)/read", body: Flag(value: true))
    #expect(try decode(Queue.self, send(library, "GET", "/queue")).items.count == 1)
    let feeds = try decode([Feed].self, send(library, "GET", "/feeds"))
    #expect(feeds.first { $0.id == "bullpen" }?.unread == 2)
    #expect(feeds.first { $0.id == "bullpen" }?.unreadEpisodes == 2)

    let unread = try decode(ItemPage.self, send(library, "GET", "/items?unread=true"))
    #expect(!unread.items.contains { $0.id == first.id })
  }

  @Test func filtersLists() throws {
    let episodes = try decode(ItemPage.self, send(library, "GET", "/items?media=true"))
    #expect(episodes.items.count == 3 && episodes.items.allSatisfy { $0.isEpisode })
    let news = try decode(ItemPage.self, send(library, "GET", "/items?tag=news&limit=2"))
    #expect(news.items.map(\.feedId) == ["box-score", "box-score"])
    let found = try decode(ItemPage.self, send(library, "GET", "/items?q=WAYLAND"))
    #expect(found.items.map(\.title) == ["A week with a tiling Wayland compositor"])
    let all = try decode(ItemPage.self, send(library, "GET", "/items"))
    #expect(all.items.count == 11)
    #expect(all.items.map(\.published) == all.items.map(\.published).sorted(by: >))
  }

  @Test func starsAndRemembersWhereAnEpisodeStopped() throws {
    let all = try decode(ItemPage.self, send(library, "GET", "/items?media=true"))
    let id = try #require(all.items.first?.id)
    _ = try send(library, "PUT", "/items/\(id)/starred", body: Flag(value: true))
    _ = try send(library, "PUT", "/items/\(id)/position", body: Position(position: 90))
    let starred = try decode(ItemPage.self, send(library, "GET", "/items?starred=true"))
    #expect(starred.items.map(\.id) == [id])
    #expect(starred.items.first?.position == 90)
    #expect(try send(library, "PUT", "/items/999/read", body: Flag(value: true)).0 == 404)
  }

  @Test func marksAListRead() throws {
    let updated = try decode(
      Updated.self,
      send(library, "POST", "/items/read-all", body: MarkRead(source: .tag("tech"), media: nil)))
    #expect(updated.updated == 3)
    let feed = try decode(Updated.self, send(library, "POST", "/feeds/bullpen/read-all"))
    #expect(feed.updated == 3)
    #expect(try decode(Queue.self, send(library, "GET", "/queue")).items.isEmpty)
    let unread = try decode(ItemPage.self, send(library, "GET", "/items?unread=true"))
    #expect(unread.items.count == 5)
  }

  @Test func marksReadFromAnItemDown() throws {
    let all = try decode(ItemPage.self, send(library, "GET", "/items?tag=news"))
    let list = MarkRead(source: .tag("news"), media: nil, from: all.items[1].id)
    let updated = try decode(
      Updated.self, send(library, "POST", "/items/read-all", body: list))
    #expect(updated.updated == 4, "not the newest")
  }

  @Test func setsUpNext() throws {
    let all = try decode(ItemPage.self, send(library, "GET", "/items?media=true"))
    let ids = all.items.map(\.id).reversed() + [999]
    _ = try send(library, "PUT", "/queue", body: QueueOrder(ids: Array(ids)))
    let queue = try decode(Queue.self, send(library, "GET", "/queue"))
    #expect(queue.items.map(\.id) == all.items.map(\.id).reversed())
  }

  @Test func hasNoVersionAndNothingToApprove() throws {
    #expect(try send(library, "GET", "/version").0 == 404)
    #expect(try send(library, "POST", "/pairings/ABC-123/approve").0 == 404)
  }
}

struct DemoFileTests {
  @Test func makesAValidPNG() {
    let png = DemoFiles.png(size: 4, top: [255, 0, 0], bottom: [0, 0, 255])
    #expect(png.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    // IHDR: its length, then the type, 4×4.
    #expect(png[8..<16] == Data([0, 0, 0, 13]) + Data("IHDR".utf8))
    #expect(png[16..<24] == Data([0, 0, 0, 4, 0, 0, 0, 4]))
  }

  @Test func crc32MatchesZlib() {
    #expect(DemoFiles.crc32(Data("IEND".utf8)) == 0xAE42_6082)
  }
}
