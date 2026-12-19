// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing

@testable import Pressbox

// Merging what the server says changed into the app's lists.

private func item(_ id: Int64, read: Bool = false, content: String? = nil) -> Item {
  Item(
    id: id, feedId: "news", title: "Item \(id)", url: nil, author: nil, summary: nil,
    content: content, published: id * 10, read: read, starred: false, media: nil, position: nil)
}

struct SyncTests {
  @Test func listsKeepTheirOrder() {
    let list = [item(7), item(5, content: "text"), item(3)]
    let changes = Changes(
      items: [item(8), item(6), item(5, read: true), item(4, read: true), item(1)],
      removed: [3, 99], next: "n")
    #expect(changes.changeCounts { id in list.first { $0.id == id } })
    var part = list
    part.apply(changes) { !$0.read }
    #expect(part.map(\.id) == [8, 7, 6, 5], "1 is on a later page")
    #expect(part[3].read, "read elsewhere, but stays")
    #expect(part[3].content == "text")
    var whole = list
    whole.apply(changes, whole: true) { !$0.read }
    #expect(whole.map(\.id) == [8, 7, 6, 5, 1])

    // What the app did itself comes back, and changes nothing.
    let echo = Changes(items: [item(5, read: true)], next: "n")
    #expect(!echo.changeCounts { id in whole.first { $0.id == id } })
  }

  @Test func upNextFollows() {
    let queue = [item(1), item(2)]
    let known = { (id: Int64) in id == 3 ? item(3) : nil }
    var moved = item(2)
    moved.position = 60
    var changes = Changes(items: [moved], next: "n")
    #expect(changes.queue(after: queue, known: known)?.map(\.resumeAt) == [0, 60])
    changes.queue = [3, 2]
    #expect(changes.queue(after: queue, known: known)?.map(\.id) == [3, 2])
    changes.queue = [4]
    #expect(changes.queue(after: queue, known: known) == nil, "has to be loaded")
  }

  @Test func whatWasNotSentYetStands() {
    var outbox = Outbox()
    outbox.add(.read(1, true))
    outbox.add(.position(1, 40))
    outbox.add(.starred(2, true))
    let one = outbox.applied(to: item(1))
    #expect(one.read && one.resumeAt == 40 && !one.starred)
    outbox.remove(.read(1, true))
    #expect(outbox.time(of: .read(1, true)) == nil)
    #expect(outbox.time(of: .starred(2, true)) != nil)
  }

  @Test func picturesComeFromTheServerOrTheFeed() {
    #expect(Picture(id: nil, image: nil) == nil)
    #expect(Picture(id: "ab", image: nil)?.original == nil)
    #expect(
      Picture(id: nil, image: "http://x.example/a.png")?.original?.absoluteString
        == "https://x.example/a.png")
  }
}
