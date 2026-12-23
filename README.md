<!--
SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
SPDX-License-Identifier: MPL-2.0
-->

# pressbox-darwin

The iPhone, Apple Watch and Apple TV apps for
[pressbox](https://github.com/red-oxide/pressbox), a self-hosted feed reader
whose feeds and users are declared in NixOS. It reads from your pressbox server
over its HTTP API (`/api/v1`) and shares read and starred state with the other
clients, such as the `pressbox` terminal reader.

> [!NOTE]
> pressbox-darwin is in its early days. Expect rough edges, and features and
> behavior that may change between versions.

## Requirements

- iOS 27 or later on an iPhone. (iPad and Mac apps are planned; the repository
  is named for them.) The Apple Watch app needs watchOS 27, on a watch paired
  with that iPhone. The Apple TV app needs tvOS 27.
- A pressbox server, 26.0.0 or later, reachable over HTTPS. iOS only allows
  plain HTTP to local network addresses; `tailscale serve --bg 8470` on the
  server is the least work, and a reverse proxy with ACME works too.
- To build: a Mac with Xcode 27 or later and
  [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Building

The repo holds an XcodeGen spec (`project.yml`) and the SwiftUI sources
(`Pressbox/`); the Xcode project is generated, not committed. It builds for
iPhone only for now.

```sh
nix develop    # provides xcodegen on macOS, or: brew install xcodegen
just open      # xcodegen, then open Pressbox.xcodeproj
```

Set your team under Signing & Capabilities (or `DEVELOPMENT_TEAM` in
`project.yml`), pick an iPhone or an iPhone simulator, and run it. CI builds the
app for the iOS simulator on every change (and the Watch app, in `Watch/`, for
the watchOS simulator: `just build-watch`), and runs the unit tests
(`PressboxTests/`, with Swift Testing) in an iPhone simulator
(`.github/workflows/apple.yml`); `just build` and `just test-app` do the same
locally.

The logic with no screens (the API client and its JSON, the offline outbox,
which file a download saves, time formatting) is in `Core/`, which the app
compiles and `Package.swift` also builds as a Swift package. `just test` runs
its tests with `swift test`, on Linux too, in seconds and without Xcode
(`just coverage` adds a coverage report); CI runs them on Linux as well. Keep
`Core/` to Foundation, so it still builds there: anything that needs UIKit,
AVFoundation, WidgetKit and the like stays in `Pressbox/`.

## Using it

On first launch, enter the server address and tap "Pair this device". The app
shows a code like `K7W-4QX`: approve it on the server with
`sudo pressboxctl approve K7W-4QX`, or from a device that is already paired
(`pressbox approve K7W-4QX`). See pressbox's docs on
[pairing](https://github.com/red-oxide/pressbox/blob/master/docs/pairing.md) and
[users](https://github.com/red-oxide/pressbox/blob/master/docs/server.md#users).

No server yet? **Try the Demo**, at the bottom of the first screen, fills the
app with sample feeds and a podcast (with chapters and a transcript), all made
up and served from inside the app, so it works offline. They're the same feeds
as pressbox's `demo/demo.py`. What you do there (read, starred, Up Next, where
an episode stopped) lasts until the app quits. **Leave the Demo**, in Settings,
goes back to connecting a server. It's also how App Review tries the app.

Settings also has:

- **Signed-In Devices**, with when each was last used, to sign one out (a lost
  phone, say). Admins see everyone's.
- **Ask for a Feed**: feeds are declared on the server, so this takes a feed's
  address or its site's, and whoever runs the server sees the request there.
- **Approve a device**, for pairing other clients from your phone. Admins can
  approve a device for another user.
- **Require Face ID**, which locks the app whenever it goes to the background.
- **Mark as read when scrolled past**, off by default: items are marked read as
  they scroll off the top of the list while you scroll (not in search results).
- **Unread count on app icon**, kept current by background refresh.

The Server section shows the address, the signed-in user and device, and the
server's version.

### Downloads

Episodes can be saved to play without a connection. The audio of the 10 newest
unread episodes downloads by itself as they come in (turn it off in Settings),
and any episode's audio or video downloads from the Download button in its
bottom bar, which also shows the progress and removes it. Lists mark saved
episodes with a filled arrow. Downloads carry on with the app closed.

Settings › Downloads chooses **Wi-Fi only** (the default) or **Wi-Fi and
cellular**, shows the space used, and removes everything. A download is removed
once its episode is finished or read (here or in any other client), and an
automatic one once it is no longer among the 10 newest unread. Streams (HLS)
can't be saved, so an episode that only has one plays online.

### Apple Watch

The Watch app installs with the iPhone app. It never talks to the server (which
may only be reachable over a tailnet the watch isn't on): everything goes
through the iPhone, over WatchConnectivity.

- **Play on Apple Watch**: the iPhone copies the audio of the first 3 episodes
  in Up Next to the watch, downloading them first if they aren't yet (on the
  network Settings › Downloads allows). They play through Bluetooth headphones
  or speakers, with the iPhone left at home: play and pause, skip, previous and
  next chapter, and speed, going on to the next one at the end. The position
  goes back to the iPhone as it plays, and finishing an episode marks it read
  and takes it out of Up Next; the watch queues these until the iPhone is in
  reach. An episode's file leaves the watch once it is finished or no longer
  among the first in Up Next. Episodes saved on the iPhone as video, or only
  available as a stream, aren't copied.
- **On iPhone**: what plays on the iPhone, with the same controls, and Up Next,
  whose episodes play on the iPhone when tapped. This needs the iPhone in reach.

Settings › Apple Watch (shown when a watch has the app) turns the copying off.

### CarPlay

In the car, pressbox has your podcasts, not the news:

- **Up Next**: the episode you were playing first, then the queue.
- **Podcasts**: each podcast's newest episodes. Podcasts with unplayed ones come
  first, since some cars only show the start of a list while driving.
- **Downloaded**: episodes saved on the iPhone.

Choosing an episode plays it from where it was left and opens Now Playing, with
the skip lengths from Settings, the speed, the chapters when it has them, and Up
Next. Tap the podcast's name there for its other episodes. Saved videos play
their sound.

Audio streams from the podcast's own host, so it plays without reaching your
server; with its VPN off, the lists are as the app last saw them, and positions
are sent later. Downloaded episodes, marked with a filled arrow, need no
connection at all. CarPlay works with the iPhone locked, also with **Require
Face ID** on.

### Apple TV

The Apple TV app is for podcasts, and plays an episode's video when it has one.
It pairs like the iPhone app, with a code to approve, and it can also take a
token or try the demo. Your iPhone's keyboard can type the server address.

- **Up Next**: the episode last played, then the queue.
- **Podcasts**: each podcast's newest 50 episodes; podcasts with unplayed ones
  first.

Select an episode to play it from where it was left, in the system's player:
swipe to skip, and the info panel has the chapters and the speed. Audio plays
over the episode's artwork. Hold Select for Play Next, Up Next and Mark as
Played. Positions are saved as it plays and finishing an episode marks it
played and goes on to the next in Up Next, the same as on the iPhone.

It streams and keeps nothing, so the server has to be reachable from the Apple
TV: on your network, or with Tailscale installed on it too.

### Siri, Shortcuts and Control Center

"Play or pause pressbox", "Pause pressbox", "Play Up Next in pressbox", "Skip
forward in pressbox" and "Skip back in pressbox" work with Siri, without setup.
The same actions are in the Shortcuts app, so the Action button can run them,
and Control Center has a pressbox play/pause control. All of them work with the
app closed.

### Widgets

Two widgets, for the Home Screen and Today view:

- **Unread**: the unread count (small), or the count and the newest unread items
  (medium and large); tap an item to open it. On the Lock Screen it shows the
  count, or the count and the newest title.
- **Up Next**: the episode playing, or the first in Up Next, with a progress bar
  and a play/pause button that works without opening the app; the medium size
  also lists what plays next.

The widgets show what the app last saw, through an App Group
(`group.org.red-oxide.pressbox`): they redraw when the app changes something and
after background refreshes.

### Podcasts

Podcast episodes (items with audio or video) show a waveform in the list, a
half-filled circle once started, and a speaker while playing. An episode's
bottom bar has Play (resuming where it was left), Up Next, Download, and More:
Watch Video, Chapters and Transcript when it has them, then star, read, share
and Safari. Its byline adds the length, season and episode, and where it was
left. Opening an episode doesn't mark it read; playing it to the end (or
stopping in its last 30 seconds) does.

While an episode plays, a bar sits above the controls of every screen but an
episode's own (whose bottom bar has Play, and Now Playing in More); tap it for
the full player: artwork (the chapter's, when it has one), a scrubber, back 10 /
forward 30 seconds, previous and next chapter, the speed (1× to 2×, and 0.75×,
keeping the pitch), a sleep timer (15 to 60 minutes, or the end of the episode,
which also stops it going on into Up Next), AirPlay, the chapter list and the
transcript, which follows along and jumps where you tap. Audio keeps playing in
the background and shows on the Lock Screen and in Control Center, whose buttons
and headphones work too; video plays in the player, full screen or in picture in
picture.

The position is saved on the server every 15 seconds and when you pause or stop,
so playback resumes where you left off here or in any other pressbox client.

While the app is open it hears from the server when something changes, so new
items and what you do on other devices show up by themselves. An item read
elsewhere stays in an unread list until you leave the app or pull to refresh, so
nothing moves under you. This, the devices, asking for feeds and artwork from
the server need pressbox 26.1.0; with an older one, pull to refresh.

Search is in the item list. Opened articles, and the content of up to 30 unread
items per refresh, are saved for offline reading. The token is kept in the
keychain on this device only; it is readable after the first unlock (rather than
behind Face ID) so the badge can update in the background.

## Development

```sh
just           # list the recipes
just fmt       # swift-format and the other formatters (devfmt's treefmt setup)
just verify    # check formatting, then nix flake check (formatting, reuse lint)
just update    # relock the Nix pins (tack)
```

Nix inputs are pinned with [tack](https://github.com/manic-systems/tack) in
`.tack/pins.toml`, not flake inputs, so there is no `flake.lock`. The
`update-pins` workflow relocks them daily and commits the new lock to master.

Changes are recorded in [CHANGELOG.md](CHANGELOG.md). Versions are calendar
versions, `YY.MINOR.PATCH` (26.0.0, then 26.0.1, 26.1.0, and 27.0.0 in January).
A release sets `MARKETING_VERSION` in `project.yml` to it and
`CURRENT_PROJECT_VERSION` to the same as digits, with MINOR and PATCH as three
each (26000000 for 26.0.0, 26001002 for 26.1.2), and is tagged
`vYY.MINOR.PATCH`. Pushing the tag builds the iOS app and uploads it to
TestFlight (`.github/workflows/testflight.yml`).

## License

pressbox-darwin is [REUSE](https://reuse.software) compliant; every file states
its license in an SPDX header (`reuse lint` checks this, also in
`nix flake check`).

- The app, build files and docs are licensed under the
  [Mozilla Public License 2.0](LICENSES/MPL-2.0.txt). It keeps changes to its
  files open while allowing distribution through the App Store, which the GPL
  does not.

- The app icon (`Pressbox/AppIcon.icon` and its flat version,
  `assets/app-icon.svg`) is licensed under
  [Creative Commons Attribution-ShareAlike 4.0](LICENSES/CC-BY-SA-4.0.txt).

- tack's vendored resolver (`.tack/default.nix`) is tack's, under the
  [European Union Public Licence 1.2](LICENSES/EUPL-1.2.txt).

### Name and logo

The pressbox name and logo identify the pressbox project. The licenses above
cover copyright, not trademarks: you're welcome to use the logo to refer to
pressbox, but forks and derived apps must use their own name and icon.
