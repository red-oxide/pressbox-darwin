// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// What a failed request means for what the app was doing.
extension Error {
  /// The request was given up, not failed.
  var isCancellation: Bool {
    self is CancellationError || (self as? URLError)?.code == .cancelled
  }

  /// There was no way to the server: show what is saved, not an error. Its name
  /// not being found counts too, since that is how a server on a VPN (Tailscale,
  /// say) looks with the VPN off.
  var isOffline: Bool {
    guard let error = self as? URLError else { return false }
    return [
      .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
      .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
      .callIsActive,
    ].contains(error.code)
  }

  /// The server never took the change that was sent: it couldn't be reached, is
  /// down or busy, or wants this device to sign in again. Sending it later may
  /// work, as it won't for one the server looked at and refused.
  var isWorthRetrying: Bool {
    if self is URLError { return true }
    switch self as? APIError {
    case .unauthorized, .notConfigured, .invalidServer: return true
    case .status(let code), .refused(let code, _): return code == 408 || code == 429 || code >= 500
    default: return false
    }
  }
}
