<!--
SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
SPDX-License-Identifier: MPL-2.0
-->

# Changelog

All notable changes to pressbox-darwin (formerly pressbox-ios). The format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions
are [calendar versions](https://calver.org/), `YY.MINOR.PATCH`: the year of the
release, then a count of that year's releases and a count of fixes to each, both
starting at 0 (26.0.0, then 26.0.1 for a fix, 26.1.0, and 27.0.0 in January).
The app is versioned on its own; it talks to pressbox servers through API v1
(`/api/v1`).

## [Unreleased]

- An Apple TV app (tvOS 27), for podcasts: Up Next and your podcasts as artwork,
  playing the video when an episode has one, in the system's player with its
  chapters and speeds. It saves positions, marks episodes played and plays on
  through Up Next like the iPhone app, pairs with a code, and has the demo too.

- CarPlay: Up Next, your podcasts and the downloaded episodes, with Now Playing
  for skipping, speed and chapters. It works with the iPhone locked.

- Episodes start right away when the server can't be reached. Changing episodes
  used to wait until saving the last one's position had failed.

- Downloaded episodes keep their titles and artwork addresses, so they can be
  listed without a connection.

- A play button on headphones or in a car resumes the last episode when nothing
  is loaded yet.

- The saved lists and articles can be read once the iPhone has been unlocked
  since it started, like the sign-in token, instead of only while it is
  unlocked. CarPlay and the widgets start the app while it is locked.

## [26.1.0] - 2026-12-20

With pressbox 26.1.0 or later on the server (older ones work as before):

- Lists follow the server while the app is open: new items, and what you read,
  star or queue on another device, show up within a second or so. Coming back to
  the app, and refreshing in the background, only ask for what changed.
- Artwork comes from the server, scaled down, instead of from the feeds' own
  hosts, and shows offline once it has been seen.
- Settings lists the devices signed in as you (everyone's, for an admin) and can
  sign them out. Sign Out, in place of Forget This Device, also makes the server
  forget this one.
- Ask for a Feed, in Settings: give a feed's address or its site's, and whoever
  runs the server sees the request there (`pressboxctl requests`).
- Changes made offline are sent with the time they were made, so they don't undo
  newer ones from another device.

And with any server:

- Mark All as Read leaves items that arrived after the list was shown unread.
- Changes are no longer lost when the server can't take them: with its VPN
  (Tailscale, say) off, while it restarts, or after it revoked this device.
  They are kept and sent later, and only dropped if the server refuses them.
  They are also kept while the device is locked.
- Mark All as Read is kept while offline, too. With pressbox 26.1.0 or later,
  items marked unread after it stay unread.
- With the server's name not found, as with its VPN off, the app says it is
  offline instead of showing an error.
- The position in an episode is saved when a call, Siri or an alarm interrupts
  it, and when headphones are unplugged or disconnect.
- Downloads under way aren't started a second time when iOS wakes the app to
  refresh.
- The app shows the server's reason when it refuses something. When pairing is
  turned off it says how to get a token instead.
- A demo, for trying pressbox without a server: Try the Demo, on the first
  screen, fills the app with sample feeds and a podcast with chapters and a
  transcript, served from inside the app (the feeds of pressbox's
  `demo/demo.py`). Reading, starring, Up Next, playback, downloads and the
  watch all work in it; Leave the Demo, in Settings, goes back to connecting a
  server. It's also what App Review uses.
- An Apple Watch app (watchOS 27). The iPhone copies the audio of the first 3
  episodes in Up Next to the watch (downloading them first if need be), and
  they play there through Bluetooth headphones, without the iPhone, the network
  or the server: play and pause, skip, chapters and speed, carrying on into the
  next one. Where you stop and what you finish go back through the iPhone to
  the server, queued if it is out of reach. The Watch app also shows and
  controls what plays on the iPhone, and plays an episode from Up Next there.
  Settings › Apple Watch turns the copying off.
- The app reopens on the episode last played, paused where it stopped, instead
  of forgetting it when iOS ends the app in the background. The play button on
  the widgets, in Control Center and in Shortcuts resumes that episode too,
  rather than starting the first in Up Next. Episodes played to the end (here or
  on another device) aren't reopened.
- Nix inputs are pinned with [tack](https://github.com/manic-systems/tack) in
  `.tack/` instead of flake inputs, and `flake.lock` is gone. A daily
  `update-pins` workflow (`tack update`) replaces `update-flake-lock`, and
  `just update-input` relocks single pins.

## [26.0.0] - 2026-11-21

The first release: an iPhone app for a pressbox server. Needs iOS 27 and
pressbox 26.0.0. Available through TestFlight only for now, not yet on the App
Store.

- Feeds, item lists and an article reader (SwiftUI), with search and offline
  reading. Item lists page by cursor, so they stay fast far down a long list.
- The feed list is in sections by tag: one per tag in the server's config, with
  every feed that has it (a feed with two tags is in both), then Other Feeds for
  those with none. A section's header shows the tag's unread count and opens the
  items of every feed with that tag.
- Pairing with a short code, and approving other devices (for any user, as an
  admin).
- The feed list and the item lists are grids of tiles: as many columns as fit,
  three on iPhone. A feed's tile shows its artwork and unread count; an item's
  shows the episode's artwork (else the feed's), with playing, downloaded and
  starred on it. The title (and an item's feed and age) is on the tile, over a
  shade at the foot of the artwork, or in white under a large newspaper or
  headphones (the News and Podcasts symbols) on an orange tile when there is
  none. Touch and hold an item for Mark as Read or Unread, Star and Up Next.
- News and Podcasts toggles in the bottom bar of the feed list, All items and
  Starred: both on shows everything; one on shows only news or only podcast
  episodes, in every list, with unread counts to match, and hides feeds with
  nothing of that kind. Turning off the only one on switches to the other. The
  badge and the widgets still count everything.
- Mark All as Read is in a More (⋯) menu at the top of an item list, out of easy
  reach, and asks first, saying how many items it will mark (only the kind
  shown, with the News and Podcasts toggles). Afterwards a toast says how many
  were marked, with Undo for 6 seconds: the change is made in the app at once
  and sent to the server when the toast goes (or before anything else loads, or
  when the app goes to the background), so Undo doesn't need the server. Mark as
  read on scroll (off by default) adds up in one toast while you keep scrolling.
- Podcasts: episodes play with AVPlayer, resume where any client left off (the
  position syncs every 15 seconds and on pause and stop) and are marked read
  when played to the end; opening an episode doesn't mark it read. A mini player
  above every screen's controls opens a full player with scrubbing, skips,
  chapters, speeds that keep the pitch, AirPlay and the transcript, which
  follows along. The mini player stays off an episode's page, whose bottom bar
  already has Play; its More menu opens the full player instead. Audio plays in
  the background with Lock Screen and Control Center controls; video plays
  inline, full screen or in picture in picture.
- A sleep timer in the full player: 15, 30, 45 or 60 minutes, or the end of the
  episode (which also stops it going on into Up Next).
- Podcast settings: how far the skip buttons jump, back and forward (5 to 60
  seconds; also on the Lock Screen, in Control Center and for Siri and
  Shortcuts), and a default speed. Each podcast keeps its own speed: change it
  in the player and that podcast's episodes play at it from then on; set it back
  to the default to forget it. Speeds are kept on this device.
- Up Next: episodes to play one after another, kept on the server so every
  client shares it. Add an episode by swiping its row, from its context menu
  (Play Next or Play Last), or with the button in its bottom bar; open Up Next
  from the feed list or the full player to play, reorder or remove. When an
  episode ends, the first one in Up Next starts, and finished episodes leave it.
- Downloads, to play episodes offline: the audio of the 10 newest unread
  episodes downloads automatically, and any episode's audio or video from its
  page. Settings chooses Wi-Fi only (the default) or Wi-Fi and cellular, shows
  the space used and removes everything. Downloads go once an episode is
  finished or read, anywhere, and automatic ones once they leave the 10 newest
  unread. They use a background session, so they finish with the app closed.
- Changes made offline are kept and sent later: marking items read or unread,
  starring, podcast positions, Up Next and episodes finishing. They show in the
  app at once, wait on disk while the server can't be reached, and are sent
  before the next reload. The offline banner says when changes are waiting.
- Settings shows whether the server is connected, at the top of its Server
  section: a green Connected with when it last answered, a yellow Offline with
  how many changes are waiting to sync, or a red problem such as a rejected
  token, a server error or a server that can't be found. Check Now asks again;
  opening Settings checks too.
- Face ID lock, and an unread badge kept current by background refresh. When
  Badges (or all notifications) are turned off for pressbox in the Settings app,
  Settings warns under the badge switch, with a button to the right page there.
  The check runs on every reload and when Settings opens.
- Widgets: Unread (the count, and the newest unread items; on the Lock Screen
  too) and Up Next (the episode playing or next, with a play/pause button that
  works without opening the app, and what follows). The app shares what they
  show through the App Group `group.org.red-oxide.pressbox`, and background
  refresh runs whenever a server is set, to keep them current. Items open from
  the widgets with `pressbox://item/ID` links.
- Siri and Shortcuts: play or pause (or play Up Next), skip forward and skip
  back, with phrases that need no setup, and so on the Action button too; and a
  play/pause control for Control Center.
- Controls are grouped together in the middle of a bottom toolbar, within thumb
  reach: Settings and Refresh under the feeds; an Unread only toggle under the
  items, with search beside it; star, read, share and Safari under an article,
  and under an episode Play, Up Next, Download and a More menu with the rest:
  Watch Video, Chapters and Transcript when the episode has them, then star,
  read, share and Safari. An episode has no header above it; its length, number
  and where it was left are in its byline. Back (and Home, to the feed list,
  from an article) lead the group; the feed list has neither. Swiping from the
  edge goes back. Item lists show their title small and inline.
- Picks up where you left off: when iOS closes pressbox in the background, it
  reopens to the same list and item (swiping it away in the app switcher starts
  afresh). Articles and episode pages also reopen where they were scrolled to,
  at any time; the 200 most recent are kept on the device.
- Empty lists say why, and what to do: Starred says how to star items; All
  caught up offers Show All Items; an empty list offline, or one that failed to
  load, says so (with Try Again) instead of looking caught up; and a server with
  no feeds yet says where to add them.
- Haptics for what you do by hand: a tick for read or unread and star or unstar
  (swipes and the article's buttons), a light tap for adding to Up Next, and a
  success buzz for Mark All as Read. Items marked read by scrolling stay quiet.
- Birdland colors throughout: Orioles orange as the tint, Birdland backgrounds
  and text in dark mode and Birdland Light in light mode, brass stars, a Camden
  green read action, and article text and links in the same palette. The colors
  are color sets in `Assets.xcassets`, and `Theme.swift` maps them to their
  uses.
- Liquid Glass: Up Next, the player and Settings are glass sheets, so a
  half-height sheet lets the screen beneath show around it; the bottom toolbar
  puts Back and Feeds in one glass group and the filters in another; the offline
  and error banners float as glass capsules; the Unlock and Approve buttons use
  glass styles; and the undo and status banners and the mini player get the
  scroll edge effect.
- The app icon is the filled home plate, layered (an Icon Composer file), so it
  picks up Liquid Glass and the dark, clear and tinted Home Screen looks.
- Buttons, menu items, toggles, pickers and section headers use title-style
  capitalization, as the Human Interface Guidelines ask.
- Artwork at a plain http address off the local network is asked for over https,
  which App Transport Security allows.
- An About section at the bottom of Settings: the app's version and build (to
  tell TestFlight builds apart), and links to the source code, the changelog,
  red-oxide.org and the license.
- The repository is named pressbox-darwin (it was pressbox-ios), for the iPad
  and Mac apps to come.
- The logic with no screens is in `Core/`, which also builds as a Swift package:
  `just test` runs its unit tests with `swift test` on Linux or macOS, and CI
  runs them on Linux too. `just test-app` runs all the tests in the iOS
  simulator. Building needs Xcode 27; CI builds on GitHub's xcode-27 runners,
  and runs the Linux tests with Swift 6.4, the same compiler.

[26.0.0]: https://github.com/red-oxide/pressbox-darwin/releases/tag/v26.0.0
[26.1.0]: https://github.com/red-oxide/pressbox-darwin/releases/tag/v26.1.0
[unreleased]: https://github.com/red-oxide/pressbox-darwin/compare/v26.1.0...HEAD
