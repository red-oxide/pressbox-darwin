// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

#if canImport(FoundationNetworking)
  // URLProtocol and URLSession, on Linux.
  import FoundationNetworking
#endif

/// The demo: a pressbox server inside the app, with made-up feeds (news, a
/// blog, and a podcast with chapters and a transcript), so the app can be
/// tried, and reviewed, without a server of one's own. The feeds are those of
/// pressbox's `demo/demo.py`, so the demo looks like the website's
/// screenshots.
///
/// Settings' Try the Demo sets the server to `Demo.server`, and `APIClient`
/// then talks to `DemoServer` instead of the network. What's done in the demo
/// (read, starred, Up Next, where an episode stopped) lasts until the app
/// quits.
enum Demo {
  /// The server address that means the demo.
  static let server = "demo:"
  /// Any token will do; Store wants one to count as configured.
  static let token = "demo"

  static func isDemo(_ server: String) -> Bool {
    server.trimmingCharacters(in: .whitespaces) == Self.server
  }

  /// A session whose requests DemoServer answers.
  static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [DemoServer.self]
    return URLSession(configuration: configuration)
  }()

  // MARK: Files

  /// The artwork and the episodes' audio, made on first use: AVPlayer and
  /// image loading read them from disk, not through DemoServer.
  static var folder: URL {
    let caches =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    // Versioned, so changed files are made again.
    return caches.appendingPathComponent("pressbox-demo-1", isDirectory: true)
  }

  static func artwork(_ feed: String) -> URL {
    folder.appendingPathComponent("\(feed).png")
  }

  static var audio: URL { folder.appendingPathComponent("episode.wav") }

  /// Makes any files that are missing.
  static func makeFiles() {
    let fileManager = FileManager.default
    try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    for feed in DemoContent.feeds {
      let url = artwork(feed.id)
      if !fileManager.fileExists(atPath: url.path) {
        try? DemoFiles.png(size: 256, top: feed.art.top, bottom: feed.art.bottom)
          .write(to: url, options: .atomic)
      }
    }
    if !fileManager.fileExists(atPath: audio.path) {
      try? DemoFiles.wav(seconds: DemoContent.episodeSeconds).write(to: audio, options: .atomic)
    }
  }
}

// MARK: - Content

/// The demo's feeds, as in pressbox's `demo/demo.py`.
enum DemoContent {
  struct FeedInfo {
    let id: String
    let title: String
    let tags: [String]
    let podcast: Bool
    let art: (top: [UInt8], bottom: [UInt8])
    /// Hours ago, title, summary; newest first.
    let items: [(Double, String, String)]
  }

  static let episodeSeconds = 600

  static let feeds: [FeedInfo] = [
    FeedInfo(
      id: "box-score", title: "Box Score Daily", tags: ["news"], podcast: false,
      art: ([0, 45, 98], [223, 70, 1]),
      items: [
        (
          3, "Rotation set for the opening homestand",
          "The manager named his five starters on Tuesday, with the young left-hander slotted fourth after a spring of strikeouts and few walks."
        ),
        (
          9, "Minor-league report: the double-A club's hot start",
          "Twelve wins in fifteen games, built on a bullpen that has allowed four runs in its last forty innings."
        ),
        (
          20, "Why the shift rules changed how infielders train",
          "Coaches say range drills replaced positioning charts, and the numbers on balls in play back them up."
        ),
        (
          30, "Ballpark food, ranked by the people who sell it",
          "Vendors on the upper deck agree on the crab fries, and disagree on everything else."
        ),
        (
          52, "Scouting the spring's top catching prospects",
          "Framing, arm strength and game calling: what scouts watched for in March."
        ),
      ]),
    FeedInfo(
      id: "lab-notes", title: "Lab Notes", tags: ["tech"], podcast: false,
      art: ([46, 125, 50], [245, 240, 225]),
      items: [
        (
          5, "Declaring a home server in one flake",
          "Every service, its secrets and its backups in one place, and what changed when the old shell scripts went away."
        ),
        (
          26, "A week with a tiling Wayland compositor",
          "Scrolling columns instead of a grid took two days to get used to, and then it was hard to go back."
        ),
        (
          74, "Self-hosting feeds, five years on",
          "Why a feed reader still beats a timeline for keeping up with a few dozen sites."
        ),
      ]),
    FeedInfo(
      id: "bullpen", title: "The Bullpen", tags: ["podcasts"], podcast: true,
      art: ([223, 70, 1], [39, 37, 31]),
      items: [
        (
          2, "Episode 42: Building a bullpen",
          "How front offices find relievers, and why so many come from other teams' rotations."
        ),
        (
          50, "Episode 41: The art of the scouting report",
          "A former area scout on what a report says, and what it leaves out."
        ),
        (
          122, "Episode 40: Spring training stories",
          "Bus rides, back fields and the players who made it from a minor-league camp."
        ),
      ]),
  ]

  /// Seconds from the start, and title.
  static let chapters: [(Double, String)] = [
    (0, "Cold open"),
    (45, "Where relievers come from"),
    (210, "Converting starters"),
    (380, "Listener questions"),
    (540, "Wrapping up"),
  ]

  static let transcript: [(String, String)] = [
    ("Host", "Welcome back to The Bullpen. Today it's all about relievers."),
    ("Guest", "Thanks for having me. It's my favorite part of a roster to build."),
    ("Host", "So where do most of them come from these days?"),
    (
      "Guest",
      "Other teams' rotations, mostly. A starter with two good pitches can be a great reliever."
    ),
    ("Host", "And the third pitch never shows up?"),
    ("Guest", "Exactly. In one inning, you don't need it."),
  ]

  static func articleHTML(_ summary: String) -> String {
    [
      summary,
      "This is sample text from pressbox's demo. Every feed here is made up, so you can see what the app does without a server of your own.",
      "Items have a title, a summary and full text, like most feeds. Mark them read, star the ones to keep, or search them: on a real server, the state is the same on every device.",
    ]
    .map { "<p>\(escape($0))</p>" }.joined()
  }

  private static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }
}

// MARK: - Server

/// The demo's state: every item, with what's been done to it, and Up Next.
final class DemoLibrary: @unchecked Sendable {
  static let shared = DemoLibrary()

  private let lock = NSLock()
  private var feeds: [Feed] = []
  /// Newest first, with their full text.
  private var items: [Item] = []
  private var queue: [Int64] = []

  init(now: Date = Date()) {
    let published = Int64(now.timeIntervalSince1970)
    for (f, info) in DemoContent.feeds.enumerated() {
      let site = "https://example.org/\(info.id)/"
      let art = Demo.artwork(info.id).absoluteString
      feeds.append(
        Feed(
          id: info.id, title: info.title, url: "\(site)feed.xml", siteUrl: site, tags: info.tags,
          unread: 0, total: 0, episodes: 0, unreadEpisodes: 0, lastFetched: published,
          lastError: nil, archived: nil, image: art, medium: info.podcast ? "podcast" : nil))
      for (n, (hours, title, summary)) in info.items.enumerated() {
        // Episodes 42, 41, 40.
        let number = 42 - n
        let media =
          info.podcast
          ? Media(
            enclosures: [
              Enclosure(
                url: Demo.audio.absoluteString, mime: "audio/wav",
                length: Int64(DemoFiles.wavLength(seconds: DemoContent.episodeSeconds)),
                bitrate: nil, height: nil, title: nil)
            ],
            duration: DemoContent.episodeSeconds, image: art, season: nil, episode: number,
            chapters: "\(site)chapters/\(number).json",
            transcripts: [
              TranscriptFile(
                url: "\(site)transcripts/\(number).vtt", mime: "text/vtt", lang: "en", rel: nil)
            ])
          : nil
        items.append(
          Item(
            id: Int64((f + 1) * 100 + n + 1), feedId: info.id, title: title,
            url: "\(site)\(info.id)-\(info.items.count - n)", author: nil, summary: summary,
            content: DemoContent.articleHTML(summary),
            published: published - Int64(hours * 3600), read: false, starred: false,
            media: media, position: nil))
      }
    }
    items.sort { $0.published > $1.published }
    // Something in Up Next from the start: the two newest episodes.
    queue = items.filter(\.isEpisode).prefix(2).map(\.id)
  }

  private func locked<T>(_ work: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try work()
  }

  // What the endpoints answer with.

  func allFeeds() -> [Feed] {
    locked {
      feeds.map { feed in
        var feed = feed
        let mine = items.filter { $0.feedId == feed.id }
        let unread = mine.filter { !$0.read }
        feed = Feed(
          id: feed.id, title: feed.title, url: feed.url, siteUrl: feed.siteUrl, tags: feed.tags,
          unread: unread.count, total: mine.count, episodes: mine.filter(\.isEpisode).count,
          unreadEpisodes: unread.filter(\.isEpisode).count, lastFetched: feed.lastFetched,
          lastError: nil, archived: nil, image: feed.image, medium: feed.medium)
        return feed
      }
    }
  }

  /// A list's items, as the server lists them: without their full text.
  func list(
    starred: Bool, feed: String?, tag: String?, search: String?, unread: Bool, media: Bool?,
    limit: Int
  ) -> [Item] {
    locked {
      let tagged = Set(feeds.filter { tag.map($0.tags.contains) ?? true }.map(\.id))
      let search = search?.lowercased()
      return
        items
        .filter { item in
          (!starred || item.starred) && (feed.map { item.feedId == $0 } ?? true)
            && tagged.contains(item.feedId)
            && (search.map {
              item.title.lowercased().contains($0)
                || (item.summary ?? "").lowercased().contains($0)
            } ?? true)
            && (search != nil || !unread || !item.read)
            && (media.map { item.isEpisode == $0 } ?? true)
        }
        .prefix(limit)
        .map { item in
          var item = item
          item.content = nil
          return item
        }
    }
  }

  func item(_ id: Int64) -> Item? {
    locked { items.first { $0.id == id } }
  }

  /// Changes an item; false if there's no such item.
  func change(_ id: Int64, _ change: (inout Item) -> Void) -> Bool {
    locked {
      guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
      change(&items[i])
      // As on the server: read items leave Up Next.
      if items[i].read { queue.removeAll { $0 == id } }
      return true
    }
  }

  /// Marks read every unread item matching; returns how many.
  func markRead(feed: String?, tag: String?, media: Bool?, from: Int64? = nil) -> Int {
    locked {
      // Newest first: that item and those after it.
      let start = from.map { id in items.firstIndex { $0.id == id } ?? items.endIndex } ?? 0
      let tagged = Set(feeds.filter { tag.map($0.tags.contains) ?? true }.map(\.id))
      var count = 0
      for i in items.indices[start...]
      where !items[i].read && (feed.map { items[i].feedId == $0 } ?? true)
        && tagged.contains(items[i].feedId) && (media.map { items[i].isEpisode == $0 } ?? true)
      {
        items[i].read = true
        queue.removeAll { $0 == items[i].id }
        count += 1
      }
      return count
    }
  }

  func upNext() -> [Item] {
    locked {
      queue.compactMap { id in
        items.first { $0.id == id }.map { item in
          var item = item
          item.content = nil
          return item
        }
      }
    }
  }

  func setQueue(_ ids: [Int64]) {
    locked {
      let known = Set(items.map(\.id))
      queue = ids.filter(known.contains)
    }
  }
}

/// Answers APIClient's requests from `DemoLibrary`, as pressboxd would.
final class DemoServer: URLProtocol {
  static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return encoder
  }()

  override class func canInit(with request: URLRequest) -> Bool {
    request.url.map { Demo.isDemo("\($0.scheme ?? ""):") } ?? false
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    let (status, body) = Self.answer(
      request.httpMethod ?? "GET", url, body: Self.body(of: request), library: .shared)
    let response = HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}

  /// The status and JSON body pressboxd would answer a request with.
  static func answer(_ method: String, _ url: URL, body: Data?, library: DemoLibrary) -> (
    Int, Data
  ) {
    Demo.makeFiles()
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let query = Dictionary(
      (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
      uniquingKeysWith: { _, last in last })
    let path = (components?.path ?? "").split(separator: "/").map {
      String($0).removingPercentEncoding ?? String($0)
    }
    guard path.count >= 3, path[0] == "api", path[1] == "v1" else { return notFound }
    let route = Array(path.dropFirst(2))

    switch (method, route.first, route.count) {
    case ("GET", "feeds", 1):
      return ok(library.allFeeds())

    case ("POST", "feeds", 3) where route[2] == "read-all":
      return ok(Updated(updated: library.markRead(feed: route[1], tag: nil, media: nil)))

    case ("GET", "items", 1):
      let items = library.list(
        starred: query["starred"] == "true", feed: query["feed"], tag: query["tag"],
        search: query["q"].flatMap { $0.isEmpty ? nil : $0 }, unread: query["unread"] == "true",
        media: query["media"].map { $0 == "true" }, limit: query["limit"].flatMap(Int.init) ?? 100)
      return ok(ItemPage(items: items, nextCursor: nil, nextOffset: nil))

    case ("POST", "items", 2) where route[1] == "read-all":
      guard let body, let list = try? JSONDecoder().decode(MarkRead.self, from: body) else {
        return (400, Data())
      }
      return ok(
        Updated(
          updated: library.markRead(
            feed: list.feed, tag: list.tag, media: list.media, from: list.from)))

    case ("GET", "items", 2):
      guard let id = Int64(route[1]), let item = library.item(id) else { return notFound }
      return ok(item)

    case ("PUT", "items", 3):
      guard let id = Int64(route[1]), let body else { return notFound }
      let changed: Bool
      switch route[2] {
      case "read":
        guard let flag = try? JSONDecoder().decode(Flag.self, from: body) else {
          return (400, Data())
        }
        changed = library.change(id) { $0.read = flag.value }
      case "starred":
        guard let flag = try? JSONDecoder().decode(Flag.self, from: body) else {
          return (400, Data())
        }
        changed = library.change(id) { $0.starred = flag.value }
      case "position":
        guard let position = try? JSONDecoder().decode(Position.self, from: body) else {
          return (400, Data())
        }
        changed = library.change(id) {
          $0.position = position.position > 0 ? position.position : nil
        }
      default:
        return notFound
      }
      return changed ? ok(Updated(updated: 1)) : notFound

    case ("GET", "items", 3) where route[2] == "chapters":
      guard let id = Int64(route[1]), library.item(id)?.isEpisode == true else { return notFound }
      let starts = DemoContent.chapters.map(\.0) + [Double(DemoContent.episodeSeconds)]
      return ok(
        Chapters(
          chapters: DemoContent.chapters.enumerated().map { i, chapter in
            Chapter(
              start: chapter.0, end: starts[i + 1], title: chapter.1, image: nil, url: nil,
              hidden: nil)
          }))

    case ("GET", "items", 3) where route[2] == "transcript":
      guard let id = Int64(route[1]), library.item(id)?.isEpisode == true else { return notFound }
      return ok(
        Transcript(
          segments: DemoContent.transcript.enumerated().map { i, line in
            let start = Double(3 + i * 8)
            return Segment(start: start, end: start + 7, speaker: line.0, text: line.1)
          }))

    case ("GET", "queue", 1):
      return ok(Queue(items: library.upNext()))

    case ("PUT", "queue", 1):
      guard let body, let order = try? JSONDecoder().decode(QueueOrder.self, from: body) else {
        return (400, Data())
      }
      library.setQueue(order.ids)
      return ok(Queue(items: library.upNext()))

    case ("POST", "refresh", 1):
      return ok(Updated(updated: 0))

    case ("GET", "me", 1):
      return ok(Me(user: "demo", admin: false, device: nil))

    // Pairing: a code that's never approved, as on a server nobody answers.
    case ("POST", "pair", 1):
      return ok(PairStart(code: "DEM-0000", pollId: "demo", expiresIn: 600))
    case ("GET", "pair", 2):
      return (202, Data("{}".utf8))
    case ("GET", "pairings", 1):
      return ok([PendingPairing]())

    // No version: Settings then shows none, rather than a made-up one. And
    // nothing to approve.
    default:
      return notFound
    }
  }

  private static let notFound = (404, Data(#"{"error":"not found"}"#.utf8))

  private static func ok<T: Encodable>(_ value: T) -> (Int, Data) {
    (200, (try? encoder.encode(value)) ?? Data())
  }

  /// URLSession hands a protocol the body as a stream, not `httpBody`.
  private static func body(of request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count <= 0 { break }
      data.append(buffer, count: count)
    }
    return data
  }
}

// MARK: - Files

/// The demo's artwork and audio, made here rather than shipped: a few lines
/// instead of binary files in the repo and the app.
enum DemoFiles {
  /// A square PNG split diagonally into two colors (RGB).
  static func png(size: Int, top: [UInt8], bottom: [UInt8]) -> Data {
    var rows = [UInt8]()
    rows.reserveCapacity(size * (size * 3 + 1))
    for y in 0..<size {
      rows.append(0)  // No filter.
      for x in 0..<size {
        rows.append(contentsOf: x + y < size ? top : bottom)
      }
    }
    var header = Data()
    header.append(bigEndian: UInt32(size))
    header.append(bigEndian: UInt32(size))
    header.append(contentsOf: [8, 2, 0, 0, 0])  // 8-bit RGB.
    var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    png.append(chunk("IHDR", header))
    png.append(chunk("IDAT", zlibStored(rows)))
    png.append(chunk("IEND", Data()))
    return png
  }

  /// The bytes of `wav(seconds:)`.
  static func wavLength(seconds: Int) -> Int { 44 + seconds * rate * 2 }

  private static let rate = 8000

  /// Mono 16-bit audio: a quiet chime every second and a half, so the player
  /// has something real, and audible, to play.
  static func wav(seconds: Int) -> Data {
    let count = seconds * rate
    // A pentatonic scale, in an order that doesn't repeat for a while.
    let notes: [Double] = [523.25, 587.33, 659.25, 783.99, 880.0]
    let every = rate * 3 / 2
    var samples = [Int16](repeating: 0, count: count)
    for start in stride(from: 0, to: count, by: every) {
      let k = start / every
      let frequency = notes[(k * 3 + k / 5) % notes.count]
      let step = 2 * Double.pi * frequency / Double(rate)
      for i in 0..<min(every, count - start) {
        let t = Double(i) / Double(rate)
        let level = 0.12 * exp(-t / 0.4) * min(1, t * 200)
        samples[start + i] = Int16(level * sin(step * Double(i)) * Double(Int16.max))
      }
    }
    var wav = Data("RIFF".utf8)
    wav.append(littleEndian: UInt32(36 + count * 2))
    wav.append(contentsOf: Data("WAVEfmt ".utf8))
    wav.append(littleEndian: UInt32(16))
    wav.append(littleEndian: UInt16(1))  // PCM.
    wav.append(littleEndian: UInt16(1))  // Mono.
    wav.append(littleEndian: UInt32(rate))
    wav.append(littleEndian: UInt32(rate * 2))
    wav.append(littleEndian: UInt16(2))
    wav.append(littleEndian: UInt16(16))
    wav.append(contentsOf: Data("data".utf8))
    wav.append(littleEndian: UInt32(count * 2))
    samples.withUnsafeBufferPointer { buffer in
      for sample in buffer { wav.append(littleEndian: UInt16(bitPattern: sample)) }
    }
    return wav
  }

  private static func chunk(_ kind: String, _ data: Data) -> Data {
    let body = Data(kind.utf8) + data
    var chunk = Data()
    chunk.append(bigEndian: UInt32(data.count))
    chunk.append(body)
    chunk.append(bigEndian: crc32(body))
    return chunk
  }

  /// zlib data in stored (uncompressed) deflate blocks: no compressor needed.
  private static func zlibStored(_ bytes: [UInt8]) -> Data {
    var data = Data([0x78, 0x01])
    var offset = 0
    repeat {
      let length = min(65535, bytes.count - offset)
      let last = offset + length == bytes.count
      data.append(last ? 1 : 0)
      data.append(littleEndian: UInt16(length))
      data.append(littleEndian: ~UInt16(length))
      data.append(contentsOf: bytes[offset..<offset + length])
      offset += length
    } while offset < bytes.count
    var a: UInt32 = 1
    var b: UInt32 = 0
    for byte in bytes {
      a = (a + UInt32(byte)) % 65521
      b = (b + a) % 65521
    }
    data.append(bigEndian: b << 16 | a)
    return data
  }

  private static let crcTable: [UInt32] = (0..<256).map { n in
    var c = UInt32(n)
    for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    return c
  }

  static func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    return crc ^ 0xFFFF_FFFF
  }
}

extension Data {
  fileprivate mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
    Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
  }

  fileprivate mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}
