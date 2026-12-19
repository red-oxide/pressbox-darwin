// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

// What Settings opens about the server: the devices signed in, and the feeds
// asked for.

/// The devices signed in, to sign one out.
struct DevicesView: View {
  @Environment(Store.self) private var store
  @State private var devices: [Device]?
  @State private var error: String?
  @State private var removing: Device?

  var body: some View {
    List {
      if let devices {
        Section {
          ForEach(devices) { device in row(device) }
        } footer: {
          Text("Signing a device out makes the server forget it. It can pair again.")
        }
      } else if error == nil {
        ProgressView().frame(maxWidth: .infinity)
      }
      if let error {
        Text(error).foregroundStyle(Theme.error)
      }
    }
    .themedSheet()
    .navigationTitle("Signed-In Devices")
    .task { await load() }
    .refreshable { await load() }
    .confirmationDialog(
      "Sign this device out?",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      presenting: removing
    ) { device in
      Button("Sign Out \(device.name)", role: .destructive) { Task { await remove(device) } }
    }
  }

  private func isThis(_ device: Device) -> Bool { device.name == store.me?.device }

  private func row(_ device: Device) -> some View {
    LabeledContent {
      // This one signs out with Sign Out, which clears the app too.
      if isThis(device) {
        Text("This device")
      } else {
        Button("Sign Out", role: .destructive) { removing = device }
          .buttonStyle(.borderless)
      }
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(device.name)
        Text(detail(device)).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }

  private func detail(_ device: Device) -> String {
    let used =
      device.lastSeen.map { "last used \(Self.day($0))" } ?? "never used"
    // Whose it is only matters where there are others'.
    let others = (devices ?? []).contains { $0.user != store.me?.user }
    return (others ? "\(device.user), " : "") + used
  }

  private static func day(_ time: Int64) -> String {
    Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .abbreviated, time: .omitted)
  }

  private func load() async {
    do {
      devices = try await store.api.devices()
      error = nil
    } catch APIError.notFound {
      error = "The server is too old to list devices. It needs pressbox 26.1.0."
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func remove(_ device: Device) async {
    do {
      try await store.api.removeDevice(device.name)
      devices?.removeAll { $0.id == device.id }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }
}

/// Asks the server for a feed, and lists the ones asked for and not added yet.
struct FeedRequestsView: View {
  @Environment(Store.self) private var store
  @State private var address = ""
  @State private var asking = false
  @State private var requests: [FeedRequest] = []
  @State private var error: String?

  private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    List {
      Section {
        HStack {
          TextField("example.org", text: $address)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { Task { await ask() } }
            .disabled(asking)
          if asking {
            ProgressView()
          } else {
            Button("Ask") { Task { await ask() } }
              .buttonStyle(.glass)
              .disabled(trimmed.isEmpty)
          }
        }
        if let error {
          Text(error).foregroundStyle(Theme.error)
        }
      } footer: {
        Text(
          "The address of a feed, or of a site that has one. Feeds are added on the server: whoever runs it sees what you ask for."
        )
      }
      if !requests.isEmpty {
        Section("Asked For") {
          ForEach(requests) { request in row(request) }
            .onDelete { offsets in
              let gone = offsets.map { requests[$0] }
              Task { for request in gone { await remove(request) } }
            }
        }
      }
    }
    .themedSheet()
    .navigationTitle("Ask for a Feed")
    .task { await load() }
    .refreshable { await load() }
  }

  private func row(_ request: FeedRequest) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(request.feeds.map { $0.title ?? $0.url }.joined(separator: ", "))
      Text(
        request.user == store.me?.user ? request.url : "\(request.url), asked by \(request.user)"
      )
      .font(.footnote)
      .foregroundStyle(.secondary)
    }
  }

  private func load() async {
    do {
      requests = try await store.api.feedRequests()
      error = nil
    } catch APIError.notFound {
      error = "The server is too old to ask for feeds. It needs pressbox 26.1.0."
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func ask() async {
    guard !trimmed.isEmpty, !asking else { return }
    asking = true
    defer { asking = false }
    do {
      let request = try await store.api.requestFeed(trimmed)
      requests.removeAll { $0.id == request.id }
      requests.append(request)
      address = ""
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func remove(_ request: FeedRequest) async {
    do {
      try await store.api.removeFeedRequest(request.id)
      requests.removeAll { $0.id == request.id }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
  }
}
