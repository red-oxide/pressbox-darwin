// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

// Also in the Apple TV app (project.yml).
extension APIClient {
  /// What the server sends each time something changes, for as long as the
  /// connection lasts. Throws `.notFound` from servers without events.
  func events() async throws -> URLSession.AsyncBytes {
    // It sends something at least every 25 seconds.
    let request = try request("GET", "/api/v1/events", timeout: 60)
    let (bytes, response) = try await session.bytes(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    switch status {
    case 200: return bytes
    case 404: throw APIError.notFound
    default: throw APIError.status(status)
    }
  }
}
