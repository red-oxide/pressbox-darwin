// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// Connecting to a server: pair with a code, enter a token, or try the demo.
struct SetupView: View {
  @Environment(TVStore.self) private var store
  @State private var server = UserDefaults.standard.string(forKey: "server") ?? "https://"
  @State private var token = ""
  @State private var usesToken = false

  var body: some View {
    HStack(alignment: .top, spacing: 100) {
      VStack(alignment: .leading, spacing: 24) {
        Image("Plate")
          .resizable().scaledToFit().frame(width: 160)
        Text("pressbox").font(.largeTitle.bold())
        Text(
          "Your podcasts from your pressbox server, with videos where they have them. Your iPhone's keyboard can type the address."
        )
        .foregroundStyle(.secondary)
      }
      .frame(width: 600)

      VStack(alignment: .leading, spacing: 30) {
        TextField("Server address", text: $server)
          .keyboardType(.URL)
          .textContentType(.URL)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.never)
        if usesToken {
          SecureField("Token", text: $token)
          Button("Sign In") { Task { await store.useToken(server: server, token: token) } }
            .disabled(server.count < 9 || token.isEmpty)
        } else if let code = store.pairCode {
          VStack(alignment: .leading, spacing: 12) {
            Text(code).font(.system(size: 96, weight: .bold, design: .monospaced))
            Text(
              "Approve it on the server with `sudo pressboxctl approve \(code)`, or from a device that is already paired."
            )
            .foregroundStyle(.secondary)
          }
          Button("Cancel") { store.cancelPairing() }
        } else {
          Button("Pair This Apple TV") { store.startPairing(server: server) }
            .disabled(server.count < 9)
        }
        if let status = store.pairStatus, store.pairCode == nil {
          Text(status).foregroundStyle(.secondary)
        }
        if let error = store.errorMessage {
          Text(error).foregroundStyle(.red)
        }
        HStack(spacing: 40) {
          Button(usesToken ? "Pair Instead" : "Use a Token") {
            store.cancelPairing()
            usesToken.toggle()
          }
          Button("Try the Demo") { Task { await store.startDemo() } }
        }
        .padding(.top, 40)
      }
      .frame(width: 900)
    }
    .padding(80)
  }
}

struct TVSettingsView: View {
  @Environment(TVStore.self) private var store

  var body: some View {
    List {
      Section("Server") {
        if store.isDemo {
          LabeledContent("Server", value: "The demo")
        } else {
          LabeledContent("Address", value: store.server)
          if let me = store.me {
            LabeledContent("Signed in as", value: me.user)
            if let device = me.device { LabeledContent("This device", value: device) }
          }
        }
      }
      Section {
        Button(store.isDemo ? "Leave the Demo" : "Sign Out", role: .destructive) {
          Task { await store.signOut() }
        }
      } footer: {
        if !store.isDemo {
          Text("Signing out makes the server forget this Apple TV. It can pair again.")
        }
      }
      Section("About") {
        LabeledContent("Version", value: Self.version)
      }
    }
    .frame(maxWidth: 1200)
  }

  private static var version: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "\(version) (\(build))"
  }
}
