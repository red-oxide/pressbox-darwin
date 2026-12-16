// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing

@testable import Pressbox

// The Watch app's link with the phone (Core/WatchMessages.swift): what the
// messages carry, where the phone's player has got to, and which episodes
// go to the watch.

/// An episode with one enclosure of this type.
private func episode(_ id: Int64, mime: String = "audio/mpeg", url: String? = nil) throws -> Item {
  let url = url ?? "https://example.org/\(id).mp3"
  let json = #"""
    {"id":\#(id),"feed_id":"show","title":"Episode \#(id)","url":null,"author":null,
     "summary":null,"published":0,"read":false,"starred":false,"position":90,
     "media":{"enclosures":[{"url":"\#(url)","mime":"\#(mime)"}],"duration":1800}}
    """#
  return try APIClient.decoder.decode(Item.self, from: Data(json.utf8))
}

struct WatchMessageTests {
  @Test func messagesSurviveTheTrip() {
    var state = RemoteState()
    state.nowPlaying = WatchEpisode(id: 7, title: "Seven", feed: "Show", duration: 600)
    state.isPlaying = true
    state.rate = 1.5
    state.written = Date(timeIntervalSince1970: 1_000)
    state.library = [WatchEpisode(id: 8, title: "Eight", feed: "Show", ext: "m4a")]
    let packed = WatchMessage.pack(state, as: WatchMessage.stateKey)
    #expect(WatchMessage.unpack(RemoteState.self, WatchMessage.stateKey, from: packed) == state)

    for command in [
      RemoteCommand.togglePause, .skip(forward: true), .seek(42), .chapter(next: false),
      .rate(1.25), .play(9),
    ] {
      let packed = WatchMessage.pack(command, as: WatchMessage.commandKey)
      let unpacked = WatchMessage.unpack(RemoteCommand.self, WatchMessage.commandKey, from: packed)
      #expect(unpacked == command)
    }
    let report = WatchReport.position(7, 125)
    let reportPacked = WatchMessage.pack(report, as: WatchMessage.reportKey)
    let reportUnpacked = WatchMessage.unpack(
      WatchReport.self, WatchMessage.reportKey, from: reportPacked)
    #expect(reportUnpacked == report)
  }

  @Test func unpackingTheWrongKeyGivesNothing() {
    let packed = WatchMessage.pack(RemoteCommand.togglePause, as: WatchMessage.commandKey)
    #expect(WatchMessage.unpack(RemoteCommand.self, WatchMessage.reportKey, from: packed) == nil)
    #expect(WatchMessage.unpack(RemoteState.self, WatchMessage.commandKey, from: packed) == nil)
  }

  @Test func episodeFromAnItem() throws {
    let item = try episode(3, mime: "audio/mp4", url: "https://example.org/3")
    let chapters = [
      Chapter(start: 0, end: nil, title: "Intro", image: nil, url: nil, hidden: nil),
      Chapter(start: 30, end: nil, title: nil, image: "a.jpg", url: nil, hidden: true),
      Chapter(start: 60, end: nil, title: "Main", image: nil, url: nil, hidden: nil),
    ]
    let watch = WatchEpisode(item, feed: "Show", chapters: chapters)
    #expect(watch.id == 3)
    #expect(watch.feed == "Show")
    #expect(watch.duration == 1800)
    #expect(watch.position == 90)
    #expect(watch.chapters.map(\.title) == ["Intro", "Main"])
    // No extension in the URL: from the type.
    #expect(watch.file == "3.m4a")
    #expect(WatchEpisode(item, feed: "Show", ext: "mp3").file == "3.mp3")
  }

  @Test func chapterJumps() {
    let episode = WatchEpisode(
      id: 1, title: "", feed: "",
      chapters: [
        WatchChapter(start: 0, title: "A"), WatchChapter(start: 60, title: "B"),
        WatchChapter(start: 120, title: "C"),
      ])
    #expect(episode.chapter(at: 70)?.title == "B")
    #expect(episode.chapterJump(from: 70, next: true) == 120)
    #expect(episode.chapterJump(from: 130, next: true) == nil)
    // Well into a chapter: back to its start; near its start: the one before.
    #expect(episode.chapterJump(from: 70, next: false) == 60)
    #expect(episode.chapterJump(from: 61, next: false) == 0)
    #expect(WatchEpisode(id: 2, title: "", feed: "").chapterJump(from: 10, next: false) == nil)
  }

  @Test func speeds() {
    #expect(speedLabel(1) == "1×")
    #expect(speedLabel(1.25) == "1.25×")
    #expect(speed(after: 1) == 1.25)
    #expect(speed(after: 0.75) == 1)
    #expect(speed(after: 3) == 1)
  }
}

struct RemoteStateTests {
  @Test func positionMovesOnlyWhilePlaying() {
    var state = RemoteState()
    state.nowPlaying = WatchEpisode(id: 1, title: "", feed: "", duration: 100, position: 40)
    state.rate = 2
    state.written = Date(timeIntervalSince1970: 1_000)
    let later = Date(timeIntervalSince1970: 1_010)
    #expect(state.position(at: later) == 40)
    state.isPlaying = true
    #expect(state.position(at: later) == 60)
    // Never past the end, nor back before it was written.
    #expect(state.position(at: Date(timeIntervalSince1970: 2_000)) == 100)
    #expect(state.position(at: Date(timeIntervalSince1970: 900)) == 40)
    #expect(RemoteState().position(at: later) == 0)
  }
}

struct WatchSyncTests {
  @Test func wantsTheFirstEpisodesThatCanBeSaved() throws {
    let queue = [
      try episode(1),
      try episode(2, mime: "application/x-mpegURL", url: "https://example.org/2.m3u8"),
      try episode(3), try episode(4), try episode(5),
    ]
    #expect(WatchSync.wanted(queue: queue).map(\.id) == [1, 3, 4])
    #expect(WatchSync.wanted(queue: queue, limit: 1).map(\.id) == [1])
  }

  @Test func sendsWhatTheWatchLacks() {
    #expect(WatchSync.toSend(wanted: [1, 2, 3], onWatch: [1], sending: [2]) == [3])
    #expect(WatchSync.toSend(wanted: [1], onWatch: [1], sending: []).isEmpty)
  }

  @Test func deletesWhatIsNoLongerWantedButNotWhatPlays() {
    #expect(WatchSync.toDelete(onWatch: [1, 2, 3], library: [3, 4], playing: 1) == [2])
    #expect(WatchSync.toDelete(onWatch: [1, 2], library: [], playing: nil) == [1, 2])
  }
}
