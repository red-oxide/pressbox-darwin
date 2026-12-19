// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import XCTest

/// The website's iPhone screenshots (red-oxide/pressbox#59). Pairing needs a
/// server to hand out a code: pressbox's demo server (`demo/demo.py` there, on
/// http://127.0.0.1:8470). The rest is the app's own demo (Try the Demo),
/// which has the same made-up feeds. The Screenshots workflow runs it once per
/// appearance, from a fresh install.
///
/// Each screenshot is written to `$SCREENSHOTS_DIR/<name>-$SCREENSHOTS_SUFFIX.png`
/// (xcodebuild passes them in as `TEST_RUNNER_SCREENSHOTS_DIR` and
/// `TEST_RUNNER_SCREENSHOTS_SUFFIX`), and attached to the test result too.
@MainActor
final class Screenshots: XCTestCase {
  static let server = "http://127.0.0.1:8470"
  static let episode = "Episode 42: Building a bullpen"
  /// How long to wait for the app or the server.
  static let timeout: TimeInterval = 30

  let app = XCUIApplication()

  override func setUp() async throws {
    continueAfterFailure = false
  }

  func testScreenshots() {
    app.launch()

    // A fresh install opens on Settings, to connect.
    let serverField = app.textFields["https://rss.example.org"]
    XCTAssert(serverField.waitForExistence(timeout: Self.timeout))
    serverField.tap()
    // Return ends editing, so the keyboard is gone from the screenshot.
    serverField.typeText(Self.server + "\n")

    // Pairing: the code shows while it waits to be approved, which it never
    // is here.
    app.buttons["Pair This Device"].tap()
    XCTAssert(app.buttons["Cancel"].waitForExistence(timeout: Self.timeout))
    settle()
    screenshot("iphone-pairing")
    app.buttons["Cancel"].tap()

    // The rest from the app's demo: its feeds are the demo server's, and
    // its audio is a file, so playback doesn't depend on streaming.
    app.buttons["Try the Demo"].tap()

    // In the demo, Settings closes by itself, but not always: close it, and
    // wait until it's gone (the feed list behind it answers queries, but
    // taps would land on the sheet). Done is enabled once it's connected.
    let done = app.buttons["Done"].firstMatch
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "isEnabled == true"), object: done)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: Self.timeout), .completed)
    settle()
    let settings = app.navigationBars["Settings"]
    if settings.exists {
      done.tap()
    }
    XCTAssert(settings.waitForNonExistence(timeout: Self.timeout))

    // The feed list, then every item.
    let allItems = app.staticTexts["All items"]
    XCTAssert(allItems.waitForExistence(timeout: Self.timeout))
    allItems.tap()
    let episode = app.staticTexts[Self.episode]
    XCTAssert(episode.waitForExistence(timeout: Self.timeout))
    settle()
    screenshot("iphone-items")

    // Play the episode, then open the player. An episode's page has no mini
    // player (it would repeat the page): the player is in More, as Now
    // Playing.
    episode.tap()
    let play = app.buttons["Play"].firstMatch
    XCTAssert(play.waitForExistence(timeout: Self.timeout))
    play.tap()
    XCTAssert(app.buttons["Pause"].firstMatch.waitForExistence(timeout: Self.timeout))
    app.buttons["More"].firstMatch.tap()
    let nowPlaying = app.buttons["Now Playing"].firstMatch
    XCTAssert(nowPlaying.waitForExistence(timeout: Self.timeout))
    nowPlaying.tap()
    XCTAssert(app.buttons["Stop"].waitForExistence(timeout: Self.timeout))
    // A few seconds in: past the start, into the first chapter.
    sleep(5)
    screenshot("iphone-player")
  }

  /// Lets animations finish before a screenshot.
  private func settle() {
    sleep(2)
  }

  private func screenshot(_ name: String) {
    let shot = XCUIScreen.main.screenshot()
    let attachment = XCTAttachment(screenshot: shot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)

    let environment = ProcessInfo.processInfo.environment
    guard let directory = environment["SCREENSHOTS_DIR"] else { return }
    let suffix = environment["SCREENSHOTS_SUFFIX"].map { "-\($0)" } ?? ""
    let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name)\(suffix).png")
    do {
      try shot.pngRepresentation.write(to: url)
    } catch {
      XCTFail("Couldn't write \(url.path): \(error)")
    }
  }
}
