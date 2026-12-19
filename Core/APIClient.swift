// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

#if canImport(FoundationNetworking)
  // URLSession and URLRequest, on Linux.
  import FoundationNetworking
#endif

enum APIError: LocalizedError, Equatable {
  case notConfigured
  case invalidServer
  case unauthorized
  case forbidden
  case notFound
  /// Refused, with the server's own reason.
  case refused(Int, String)
  case status(Int)

  var errorDescription: String? {
    switch self {
    case .notConfigured: "Set the server address in Settings."
    case .invalidServer: "The server address isn't a valid URL."
    case .unauthorized: "The server rejected this device's token. Pair it again in Settings."
    case .forbidden: "Only admins can approve devices for other users."
    case .notFound: "Not found. The code may be wrong or expired."
    case .refused(_, let reason): Self.sentence(reason)
    case .status(let code): "The server returned HTTP \(code)."
    }
  }
}

extension APIError {
  /// The server's messages are phrases, as in "pairing is turned off on this
  /// server".
  fileprivate static func sentence(_ phrase: String) -> String {
    let text = phrase.prefix(1).uppercased() + phrase.dropFirst()
    return text.hasSuffix(".") ? text : text + "."
  }

  /// The error for an answer that isn't a success.
  fileprivate init(status: Int, body: Data) {
    let reason = try? JSONDecoder().decode(ErrorBody.self, from: body).error
    switch (status, reason) {
    case (401, _): self = .unauthorized
    case (404, _): self = .notFound
    case (400..<500, .some(let reason)) where !reason.isEmpty: self = .refused(status, reason)
    case (403, _): self = .forbidden
    default: self = .status(status)
    }
  }
}

/// Talks to pressboxd's HTTP API.
struct APIClient: Sendable {
  let server: String
  let token: String?
  /// The tests' fake server replaces it.
  var session: URLSession = .shared

  static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
  }()

  /// `name` is one more part of the path, which can have anything in it.
  private func url(
    _ path: String, name: String? = nil, query: [URLQueryItem] = []
  ) throws -> URL {
    let base = server.trimmingCharacters(in: .whitespaces)
    guard !base.isEmpty else { throw APIError.notConfigured }
    guard var components = URLComponents(string: base), components.scheme != nil else {
      throw APIError.invalidServer
    }
    components.path =
      components.path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression) + path
    if let name = name?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
      components.percentEncodedPath += "/" + name
    }
    if !query.isEmpty { components.queryItems = query }
    guard let url = components.url else { throw APIError.invalidServer }
    return url
  }

  func request(
    _ method: String, _ path: String, name: String? = nil, query: [URLQueryItem] = [],
    body: Encodable? = nil, timeout: TimeInterval = 20
  ) throws -> URLRequest {
    var request = URLRequest(url: try url(path, name: name, query: query))
    request.httpMethod = method
    request.timeoutInterval = timeout
    if let token, !token.isEmpty {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(body)
    }
    return request
  }

  /// Sends a request and returns the body and HTTP status.
  private func raw(_ request: URLRequest) async throws -> (Data, Int) {
    // The demo (see Demo) answers from inside the app.
    let session = Demo.isDemo(server) ? Demo.session : session
    let (data, response) = try await session.data(for: request)
    return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
  }

  private func send(_ request: URLRequest) async throws -> Data {
    let (data, status) = try await raw(request)
    guard 200..<300 ~= status else { throw APIError(status: status, body: data) }
    return data
  }

  private func send(
    _ method: String, _ path: String, query: [URLQueryItem] = [], body: Encodable? = nil
  ) async throws -> Data {
    try await send(request(method, path, query: query, body: body))
  }

  private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
    try Self.decoder.decode(type, from: data)
  }

  func feeds() async throws -> [Feed] {
    try decode([Feed].self, try await send("GET", "/api/v1/feeds"))
  }

  /// A page of a list. `media`: only episodes (`true`), only the rest
  /// (`false`), or both.
  func items(
    source: Source, unreadOnly: Bool, search: String? = nil, media: Bool? = nil,
    after next: NextPage? = nil, limit: Int = 100
  ) async throws -> ItemPage {
    var query = [URLQueryItem(name: "limit", value: String(limit))]
    switch source {
    case .all: break
    case .starred: query.append(URLQueryItem(name: "starred", value: "true"))
    case .feed(let id): query.append(URLQueryItem(name: "feed", value: id))
    case .tag(let tag): query.append(URLQueryItem(name: "tag", value: tag))
    }
    if let search, !search.isEmpty {
      query.append(URLQueryItem(name: "q", value: search))
    } else if unreadOnly && source != .starred {
      query.append(URLQueryItem(name: "unread", value: "true"))
    }
    if let media {
      query.append(URLQueryItem(name: "media", value: String(media)))
    }
    switch next {
    case .cursor(let cursor): query.append(URLQueryItem(name: "cursor", value: cursor))
    case .offset(let offset): query.append(URLQueryItem(name: "offset", value: String(offset)))
    case nil: break
    }
    return try decode(ItemPage.self, try await send("GET", "/api/v1/items", query: query))
  }

  /// The newest unread episodes (items with media), newest first.
  func unreadEpisodes(limit: Int) async throws -> [Item] {
    let query = [
      URLQueryItem(name: "unread", value: "true"), URLQueryItem(name: "media", value: "true"),
      URLQueryItem(name: "limit", value: String(limit)),
    ]
    return try decode(ItemPage.self, try await send("GET", "/api/v1/items", query: query)).items
  }

  func item(_ id: Int64) async throws -> Item {
    try decode(Item.self, try await send("GET", "/api/v1/items/\(id)"))
  }

  // `at` is when the change was made, if that was a while ago: the server then
  // leaves anything newer from another device alone.

  func setRead(_ id: Int64, _ value: Bool, at: Int64? = nil) async throws {
    _ = try await send("PUT", "/api/v1/items/\(id)/read", body: Flag(value: value, at: at))
  }

  func setStarred(_ id: Int64, _ value: Bool, at: Int64? = nil) async throws {
    _ = try await send("PUT", "/api/v1/items/\(id)/starred", body: Flag(value: value, at: at))
  }

  /// Saves where playback of an item's media stopped, in seconds.
  func setPosition(_ id: Int64, _ position: Int, at: Int64? = nil) async throws {
    _ = try await send(
      "PUT", "/api/v1/items/\(id)/position", body: Position(position: position, at: at))
  }

  /// The Up Next queue, in order. Throws `.notFound` from servers without one.
  func queue() async throws -> [Item] {
    try decode(Queue.self, try await send("GET", "/api/v1/queue")).items
  }

  /// Replaces the Up Next queue with these items, in order.
  func setQueue(_ ids: [Int64], at: Int64? = nil) async throws {
    _ = try await send("PUT", "/api/v1/queue", body: QueueOrder(ids: ids, at: at))
  }

  /// An item's chapters; none if it has no chapters file.
  func chapters(_ id: Int64) async throws -> [Chapter] {
    do {
      return try decode(Chapters.self, try await send("GET", "/api/v1/items/\(id)/chapters"))
        .chapters
    } catch APIError.notFound {
      return []
    }
  }

  /// An item's transcript; `nil` if it has none.
  func transcript(_ id: Int64) async throws -> Transcript? {
    do {
      return try decode(Transcript.self, try await send("GET", "/api/v1/items/\(id)/transcript"))
    } catch APIError.notFound {
      return nil
    }
  }

  /// Marks every unread item a list shows read, in one request however many
  /// pages it has.
  func markRead(_ list: MarkRead) async throws -> Int {
    let data = try await send("POST", "/api/v1/items/read-all", body: list)
    return try decode(Updated.self, data).updated
  }

  func refresh() async throws {
    _ = try await send("POST", "/api/v1/refresh")
  }

  /// What changed since `since`, the `next` of an earlier answer; without it,
  /// only where to start from. `nil` from servers before 26.1.
  func changes(since: String?) async throws -> Changes? {
    let query = since.map { [URLQueryItem(name: "since", value: $0)] } ?? []
    do {
      return try decode(Changes.self, try await send("GET", "/api/v1/changes", query: query))
    } catch APIError.notFound {
      return nil
    }
  }

  /// Artwork, scaled down by the server.
  func image(_ id: String, size: Picture.Size) async throws -> Data {
    let query = [URLQueryItem(name: "size", value: String(size.rawValue))]
    // The server may have to fetch it first.
    return try await send(
      request("GET", "/api/v1/images/\(id)", query: query, timeout: 45))
  }

  // MARK: Devices

  /// The devices signed in: everyone's for an admin. Throws `.notFound` from
  /// servers before 26.1.
  func devices() async throws -> [Device] {
    try decode([Device].self, try await send("GET", "/api/v1/devices"))
  }

  /// Signs another device out.
  func removeDevice(_ name: String) async throws {
    _ = try await send(request("DELETE", "/api/v1/devices", name: name))
  }

  /// Signs this device out: its token stops working.
  func signOut() async throws {
    _ = try await send("DELETE", "/api/v1/me")
  }

  // MARK: Feed requests

  /// The feeds asked for and not followed yet: everyone's for an admin. Throws
  /// `.notFound` from servers before 26.1.
  func feedRequests() async throws -> [FeedRequest] {
    try decode([FeedRequest].self, try await send("GET", "/api/v1/feed-requests"))
  }

  /// Asks for the feeds at `url`, a feed's address or its site's, which the
  /// server looks for first.
  func requestFeed(_ url: String) async throws -> FeedRequest {
    let data = try await send(
      request("POST", "/api/v1/feed-requests", body: NewFeedRequest(url: url), timeout: 60))
    return try decode(FeedRequest.self, data)
  }

  func removeFeedRequest(_ id: Int64) async throws {
    _ = try await send("DELETE", "/api/v1/feed-requests/\(id)")
  }

  // MARK: Pairing

  /// Asks the server to pair this device; show the returned code to the user.
  func pairStart(name: String) async throws -> PairStart {
    try decode(
      PairStart.self, try await send("POST", "/api/v1/pair", body: PairRequest(name: name)))
  }

  /// The token once approved, `nil` while still waiting. Throws `.notFound`
  /// if the request was denied or expired.
  func pairPoll(_ pollId: String) async throws -> PairApproved? {
    let (data, status) = try await raw(request("GET", "/api/v1/pair/\(pollId)"))
    switch status {
    case 200: return try decode(PairApproved.self, data)
    case 202: return nil
    default: throw APIError(status: status, body: data)
    }
  }

  func pairings() async throws -> [PendingPairing] {
    try decode([PendingPairing].self, try await send("GET", "/api/v1/pairings"))
  }

  func version() async throws -> ServerVersion {
    try decode(ServerVersion.self, try await send("GET", "/api/v1/version"))
  }

  func me() async throws -> Me {
    try decode(Me.self, try await send("GET", "/api/v1/me"))
  }

  /// Approves a pairing code, for `user` if given (admins only).
  func approve(code: String, user: String? = nil) async throws -> Approved {
    let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let id = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? code
    let user = user?.trimmingCharacters(in: .whitespaces)
    let body = ApproveRequest(user: (user?.isEmpty ?? true) ? nil : user)
    return try decode(
      Approved.self, try await send("POST", "/api/v1/pairings/\(id)/approve", body: body))
  }
}
