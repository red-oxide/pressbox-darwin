// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

struct SettingsView: View {
  @Environment(Store.self) private var store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var server = ""
  @State private var deviceName = Self.defaultDeviceName
  @State private var manualToken = ""
  @State private var approveCode = ""
  @State private var approveUser = ""
  @State private var approveStatus: String?
  @State private var confirmForget = false

  var body: some View {
    @Bindable var store = store
    NavigationStack {
      Form {
        if store.isConfigured {
          Section("Server") {
            ConnectionStatus()
            LabeledContent(
              "Address", value: store.isDemo ? "Demo, with sample feeds" : store.server)
            if let version = store.serverVersion {
              LabeledContent("Version", value: "pressboxd \(version.version)")
            }
            if let me = store.me {
              LabeledContent("Signed in as", value: me.admin ? "\(me.user) (admin)" : me.user)
              if let device = me.device {
                LabeledContent("This device", value: device)
              }
            }
          }
          if !store.isDemo {
            Section {
              NavigationLink("Signed-In Devices") { DevicesView() }
              NavigationLink("Ask for a Feed") { FeedRequestsView() }
            }
            approveSection
          }
          Section {
            Toggle(Self.lockLabel, isOn: $store.lockEnabled)
            Toggle("Mark as Read When Scrolled Past", isOn: $store.markReadOnScroll)
            Toggle(
              "Unread count on app icon",
              isOn: Binding(
                get: { store.badgeEnabled },
                set: { value in Task { await store.setBadgeEnabled(value) } }))
            if store.badgeEnabled && !store.badgeAllowed {
              badgeBlocked
            }
          } footer: {
            Text(Self.optionsFooter)
          }
          playbackSection
          if store.watchAppInstalled {
            watchSection
          }
          downloadsSection
          if store.isDemo {
            Section {
              Button("Leave the Demo", role: .destructive) { store.forget() }
            } footer: {
              Text("Back to connecting to a pressbox server of your own.")
            }
          } else {
            Section {
              Button("Sign Out", role: .destructive) { confirmForget = true }
                .confirmationDialog("Sign out of this server?", isPresented: $confirmForget) {
                  Button("Sign Out", role: .destructive) { Task { await store.signOut() } }
                }
            } footer: {
              Text(
                "Removes this device from the server, and what is saved here. If the server can't be reached, sign this device out from another one."
              )
            }
          }
        } else {
          pairSection
        }
        if let message = store.errorMessage {
          Section {
            Text(message).foregroundStyle(Theme.error)
          }
        }
        aboutSection
      }
      .themedSheet()
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .disabled(!store.isConfigured)
        }
      }
      .onAppear { server = store.server }
      .task {
        await store.checkBadgeAllowed()
        await store.checkConnection()
      }
      .onDisappear { store.cancelPairing() }
    }
    .interactiveDismissDisabled(!store.isConfigured)
  }

  @ViewBuilder private var pairSection: some View {
    Section {
      TextField("https://rss.example.org", text: $server)
        .urlEntry()
      TextField("Device name", text: $deviceName)
    } header: {
      Text("Connect to pressbox")
    } footer: {
      Text(
        "Plain http only works for local network addresses; use https otherwise, for example with tailscale serve."
      )
    }
    Section {
      if let code = store.pairCode {
        VStack(alignment: .leading, spacing: 8) {
          Text(code)
            .font(.system(size: 40, weight: .bold, design: .monospaced))
            .textSelection(.enabled)
          Text(
            "Approve it on the server with `pressboxctl approve \(code)`, or from another paired device."
          )
          .font(.callout)
        }
        Button("Cancel", role: .cancel) { store.cancelPairing() }
      } else {
        Button("Pair This Device") {
          store.startPairing(server: server, name: deviceName)
        }
        .disabled(server.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      if let status = store.pairStatus {
        Text(status).foregroundStyle(.secondary)
      }
    }
    Section {
      DisclosureGroup("Use a token instead") {
        SecureField("Token from pressboxctl add-device", text: $manualToken)
          .plainEntry()
        Button("Use Token") {
          store.server = server.trimmingCharacters(in: .whitespacesAndNewlines)
          store.token = manualToken.trimmingCharacters(in: .whitespacesAndNewlines)
          Task {
            await store.reload()
            if store.errorMessage == nil { dismiss() }
          }
        }
        .disabled(manualToken.isEmpty || server.isEmpty)
      }
    }
    Section {
      Button("Try the Demo") {
        Task {
          await store.startDemo()
          if store.errorMessage == nil { dismiss() }
        }
      }
    } footer: {
      Text(
        "No server yet? Try pressbox with sample feeds and a podcast, inside the app. Leave the demo in Settings."
      )
    }
  }

  @ViewBuilder private var approveSection: some View {
    Section {
      HStack {
        TextField("Code, e.g. K7W-4QX", text: $approveCode)
          .codeEntry()
          .font(.body.monospaced())
        Button("Approve") {
          Task {
            if let paired = await store.approve(code: approveCode, user: approveUser) {
              approveStatus = "Paired \(paired)."
              approveCode = ""
              approveUser = ""
            }
          }
        }
        .buttonStyle(.glass)
        .disabled(approveCode.trimmingCharacters(in: .whitespaces).count < 6)
      }
      if store.me?.admin == true {
        TextField("For user (blank: you)", text: $approveUser)
          .plainEntry()
      }
      if let approveStatus {
        Text(approveStatus).foregroundStyle(.secondary)
      }
    } header: {
      Text("Approve a Device")
    } footer: {
      Text(
        "Enter the code another device shows while pairing. It's added to your account unless you name another user."
      )
    }
  }
}

/// Whether the server can be reached: connected, offline (with changes
/// waiting to sync), or a problem such as a rejected token; and when it last
/// answered. Check Now asks it again.
private struct ConnectionStatus: View {
  @Environment(Store.self) private var store

  @State private var checking = false

  private enum Status {
    case checking, connected, offline
    case problem(String)
  }

  private var state: Status {
    if store.isOffline { return .offline }
    if let problem = store.serverProblem { return .problem(problem) }
    if store.lastContact != nil { return .connected }
    return .checking
  }

  var body: some View {
    LabeledContent {
      HStack(spacing: 6) {
        if checking || store.isLoading {
          ProgressView().controlSize(.small)
        }
        Button("Check Now") {
          Task {
            checking = true
            await store.checkConnection()
            checking = false
          }
        }
        .disabled(checking || store.isLoading)
      }
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Circle().fill(color).frame(width: 10, height: 10)
          Text(title)
        }
        .accessibilityElement(children: .combine)
        if let detail {
          detail.font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var title: String {
    switch state {
    case .checking: "Checking…"
    case .connected: "Connected"
    case .offline: "Offline"
    case .problem: "Can't use the server"
    }
  }

  private var color: Color {
    switch state {
    case .checking: .secondary
    case .connected: Theme.read
    case .offline: Theme.star
    case .problem: Theme.error
    }
  }

  private var detail: Text? {
    switch state {
    case .checking:
      return nil
    case .connected:
      return store.lastContact.map { Text("Last answered \($0, style: .relative) ago") }
    case .offline:
      let waiting = store.outbox.changes.count
      let reached = store.lastContact.map { Text("Last reached \($0, style: .relative) ago") }
      guard waiting > 0 else { return reached ?? Text("Not reached since pressbox opened") }
      let changes = Text(
        waiting == 1 ? "1 change waiting to sync" : "\(waiting) changes waiting to sync")
      return reached.map { Text("\($0). \(changes)") } ?? changes
    case .problem(let message):
      return Text(message)
    }
  }
}

extension SettingsView {
  /// The badge is on here but off in the system's settings, so it doesn't
  /// show: say so, with the way there.
  @ViewBuilder fileprivate var badgeBlocked: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(
        "Badges are off for pressbox in the Settings app, so the count doesn't show.",
        systemImage: "exclamationmark.triangle.fill"
      )
      .foregroundStyle(Theme.error)
      Button("Turn On Badges in Settings") {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
          openURL(url)
        }
      }
    }
  }

  /// How far the skip buttons jump, and the speed for podcasts without
  /// their own.
  @ViewBuilder fileprivate var playbackSection: some View {
    @Bindable var playback = store.playback
    Section {
      Picker("Skip Back", selection: $playback.skipBack) {
        ForEach(Playback.skipChoices, id: \.self) { Text("\($0) Seconds").tag(Double($0)) }
      }
      Picker("Skip Forward", selection: $playback.skipForward) {
        ForEach(Playback.skipChoices, id: \.self) { Text("\($0) Seconds").tag(Double($0)) }
      }
      Picker("Speed", selection: $playback.defaultRate) {
        ForEach(Playback.rates.sorted(), id: \.self) { Text(Playback.rateLabel($0)).tag($0) }
      }
    } header: {
      Text("Podcasts")
    } footer: {
      Text(
        "Speed is for podcasts you haven't given their own: change the speed in the player and that podcast keeps it."
      )
    }
  }

  /// Episodes kept on the Apple Watch, to play there.
  @ViewBuilder fileprivate var watchSection: some View {
    @Bindable var store = store
    Section {
      Toggle("Keep Up Next on Apple Watch", isOn: $store.watchSyncsUpNext)
    } header: {
      Text("Apple Watch")
    } footer: {
      Text(Self.watchFooter)
    }
  }

  fileprivate static let watchFooter =
    "The audio of the first \(WatchSync.limit) episodes in Up Next is copied to your watch, downloading it here first if need be, so they play there with Bluetooth headphones and without your iPhone. Where you stop and what you finish is saved on the server through this iPhone. The Watch app also controls what plays here."

  /// Episodes saved to play offline: automatic downloads, the network they
  /// use, and the space they take.
  @ViewBuilder fileprivate var downloadsSection: some View {
    @Bindable var downloads = Downloads.shared
    Section {
      Toggle("Download New Episodes", isOn: $downloads.automatic)
      Picker("Download Over", selection: $downloads.cellular) {
        Text("Wi-Fi Only").tag(false)
        Text("Wi-Fi and Cellular").tag(true)
      }
      LabeledContent(
        "Saved",
        value: downloads.saved.isEmpty
          ? "None"
          : "\(downloads.saved.count) episodes, "
            + ByteCountFormatter.string(fromByteCount: downloads.bytesUsed, countStyle: .file))
      Button("Remove All Downloads", role: .destructive) { downloads.removeAll() }
        .disabled(downloads.saved.isEmpty && downloads.progress.isEmpty)
    } header: {
      Text("Downloads")
    } footer: {
      Text(Self.downloadsFooter)
    }
  }

  fileprivate static let downloadsFooter =
    "The audio of the \(Downloads.automaticLimit) newest unread episodes is downloaded as they come in; download video, or any other episode, from its page. Downloads are removed once an episode is finished or read, and automatic ones once they're no longer among the newest unread."

  /// The app's version and build, which tells TestFlight builds apart.
  @ViewBuilder fileprivate var aboutSection: some View {
    Section {
      LabeledContent("Version") {
        Text(Self.appVersion).textSelection(.enabled)
      }
      Link("Source code", destination: Self.repository)
      Link("Changelog", destination: Self.repository.appending(path: "blob/master/CHANGELOG.md"))
      Link("red-oxide.org", destination: URL(string: "https://red-oxide.org")!)
    } header: {
      Text("About")
    } footer: {
      Text(
        "pressbox is free software, under the [Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/)."
      )
    }
  }

  fileprivate static let repository = URL(string: "https://github.com/red-oxide/pressbox-darwin")!

  /// "26.0.0 (26000000.4)": the version, then the build.
  fileprivate static var appVersion: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "\(version) (\(build))"
  }

  fileprivate static var defaultDeviceName: String {
    UIDevice.current.name
  }

  fileprivate static let lockLabel = "Require Face ID"
  fileprivate static let optionsFooter =
    "Scrolled past means off the top of the list while you scroll. The badge is updated in the background from time to time; iOS decides how often."
}

// Keyboard hints for the text fields.
extension View {
  /// A server address.
  fileprivate func urlEntry() -> some View {
    self
      .keyboardType(.URL)
      .textContentType(.URL)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
  }

  /// A token or user name, typed as is.
  fileprivate func plainEntry() -> some View {
    self
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
  }

  /// A pairing code, in capitals.
  fileprivate func codeEntry() -> some View {
    self
      .textInputAutocapitalization(.characters)
      .autocorrectionDisabled()
  }
}
