// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing

@testable import Pressbox

// How the Apple TV app plays episodes (Core/TVPlay.swift).

private func episode(
  _ id: Int64, enclosures: [(String, String)] = [("a.mp3", "audio/mpeg")], position: Int = 0,
  duration: Int? = 3600, published: Int = 0
) throws -> Item {
  let files = enclosures.map { #"{"url":"https://example.org/\#($0.0)","mime":"\#($0.1)"}"# }
    .joined(separator: ",")
  let length = duration.map { #","duration":\#($0)"# } ?? ""
  let json = #"""
    {"id":\#(id),"feed_id":"show","title":"Episode \#(id)","url":null,"author":null,
     "summary":null,"published":\#(published),"read":false,"starred":false,
     "position":\#(position),"media":{"enclosures":[\#(files)]\#(length)}}
    """#
  return try APIClient.decoder.decode(Item.self, from: Data(json.utf8))
}

struct TVPlayTests {
  @Test func prefersTheVideo() throws {
    let both = try episode(1, enclosures: [("a.mp3", "audio/mpeg"), ("v.mp4", "video/mp4")])
    #expect(TVPlay.enclosure(of: both)?.url == "https://example.org/v.mp4")
    #expect(try TVPlay.enclosure(of: episode(2))?.url == "https://example.org/a.mp3")
    // Unlike a download, a stream plays.
    let stream = try episode(3, enclosures: [("v.m3u8", "application/x-mpegURL")])
    #expect(TVPlay.enclosure(of: stream) != nil)
    #expect(try TVPlay.enclosure(of: episode(4, enclosures: [])) == nil)
  }

  @Test func startsWhereItWasLeft() throws {
    #expect(try TVPlay.start(of: episode(1, position: 600)) == 600)
    #expect(try TVPlay.start(of: episode(1, position: 3590)) == 0)
    #expect(try TVPlay.start(of: episode(1, position: 600, duration: nil)) == 600)
  }

  @Test func theLastSecondsCountAsFinished() {
    #expect(TVPlay.isFinished(position: 3580, duration: 3600))
    #expect(!TVPlay.isFinished(position: 3000, duration: 3600))
    #expect(!TVPlay.isFinished(position: 10, duration: nil))
  }

  @Test func playsOnThroughUpNext() throws {
    let queue = try [episode(1), episode(2, enclosures: []), episode(3)]
    #expect(TVPlay.next(after: 1, queue: queue)?.id == 3)
    #expect(TVPlay.next(after: 9, queue: queue)?.id == 1)
    #expect(TVPlay.next(after: 1, queue: [queue[0]]) == nil)
  }

  @Test func playableEpisodesNewestFirst() throws {
    let items = try [
      episode(1, published: 10), episode(2, enclosures: [], published: 40),
      episode(3, published: 30),
    ]
    #expect(TVPlay.playable(items).map(\.id) == [3, 1])
  }
}
