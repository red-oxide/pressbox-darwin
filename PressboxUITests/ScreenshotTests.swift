// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

/// The website's iPhone screenshots (pressbox.red-oxide.org), taken against
/// the pressbox repo's demo server (`just demo` there): pairing, the item
/// list and the player. Each is attached to the test result as
/// `iphone-<name>`; `just screenshots` and the Screenshots workflow export
/// them. Run it on a freshly erased simulator, so the app starts unpaired.
final class ScreenshotTests: XCTestCase {
  /// `just demo`'s address and static token.
  static let server = "http://127.0.0.1:8470"
  static let token = "demo-token"

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testScreenshots() async throws {
    let app = XCUIApplication()
    // Fills in the server field (UserDefaults' argument domain).
    app.launchArguments += ["-server", Self.server]
    app.launch()

    // Pairing: the app shows a code, which the demo's token approves.
    let pair = app.buttons["Pair This Device"]
    XCTAssertTrue(pair.waitForExistence(timeout: 30), "Settings didn't open for pairing")
    pair.tap()
    let code = app.staticTexts
      .matching(NSPredicate(format: "label MATCHES %@", "^[A-Z0-9]{3}-[A-Z0-9]{3}$"))
      .firstMatch
    XCTAssertTrue(code.waitForExistence(timeout: 30), "No pairing code")
    shoot("iphone-pairing")
    try await approve(code.label)

    let done = app.buttons["Done"]
    wait(for: done, "isEnabled == true", timeout: 30)
    done.tap()

    // Every item, newest first.
    let all = app.buttons.matching(NSPredicate(format: "label CONTAINS 'All items'")).firstMatch
    XCTAssertTrue(all.waitForExistence(timeout: 30), "No All items tile")
    all.tap()
    let episode = app.buttons
      .matching(NSPredicate(format: "label CONTAINS 'Episode 42'"))
      .firstMatch
    XCTAssertTrue(episode.waitForExistence(timeout: 30), "The podcast's items didn't load")
    sleep(2)  // artwork
    shoot("iphone-items")

    // The player, a little way into the episode.
    episode.tap()
    let play = app.buttons["Play"].firstMatch
    XCTAssertTrue(play.waitForExistence(timeout: 30), "No Play button")
    play.tap()
    let nowPlaying = app.descendants(matching: .any)["nowPlaying"]
    XCTAssertTrue(nowPlaying.waitForExistence(timeout: 30), "Playback didn't start")
    nowPlaying.tap()
    XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 30), "The player didn't open")
    sleep(4)  // chapters, and the position moving
    shoot("iphone-player")
  }

  /// Attaches a screenshot of the whole screen, kept even when the test passes.
  @MainActor
  private func shoot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func wait(for element: XCUIElement, _ predicate: String, timeout: TimeInterval) {
    let expectation = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: predicate), object: element)
    XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, predicate)
  }

  /// Approves a pairing code as the demo's admin, as `pressboxctl approve`
  /// would.
  private func approve(_ code: String) async throws {
    var request = URLRequest(
      url: URL(string: "\(Self.server)/api/v1/pairings/\(code)/approve")!)
    request.httpMethod = "POST"
    request.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
    let (_, response) = try await URLSession.shared.data(for: request)
    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "Approving \(code)")
  }
}
