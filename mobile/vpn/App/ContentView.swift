// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import NetworkExtension
import SwiftUI

struct ContentView: View {
  @EnvironmentObject private var model: TunnelModel

  var body: some View {
    TabView {
      ServiceView()
        .tabItem { Label("Service", systemImage: "tram.fill") }
      MachinesView()
        .tabItem { Label("Machines", systemImage: "server.rack") }
    }
    // The line of an invitation is an address of this application's: the camera
    // opens it from the code on another machine.
    .onOpenURL { model.invitation = Invitation(line: $0.absoluteString) }
    .sheet(item: $model.invitation) { JoinView(line: $0.line) }
  }
}

/// The tunnel: whether it is on, where it goes out, its configuration and its log.
struct ServiceView: View {
  @EnvironmentObject private var model: TunnelModel
  @State private var editing = false
  @State private var addingSub = false
  @State private var newSubName = ""
  @State private var newSubURL = ""
  @State private var subBusy = false
  @State private var subError: String?

  var body: some View {
    NavigationView {
      Form {
        Section {
          Toggle(isOn: Binding(get: { on }, set: { turn($0) })) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Tunnel")
              Text(statusText).font(.footnote).foregroundStyle(.secondary)
            }
          }
          .disabled(model.busy || model.config.isEmpty || model.changing)
          if let problem = model.problem {
            Text(problem).font(.footnote).foregroundStyle(.red)
          }
        }

        if model.connected {
          Section("Exit") {
            if model.silent {
              Text("The tunnel does not answer the application: nothing of it can be shown here.")
                .font(.footnote).foregroundStyle(.red)
            }
            if model.exits.count > 1 || model.mayBeDirect && !model.exits.isEmpty {
              Picker("In use", selection: Binding(get: { model.inUse }, set: { move(to: $0) })) {
                if model.mayBeDirect { Text("Direct").tag("") }
                ForEach(model.exits, id: \.self) { Text(verbatim: $0).tag($0) }
              }
              .disabled(model.busy)
            } else if model.active.isEmpty {
              HStack {
                Text("In use")
                Spacer()
                Text("Direct").foregroundStyle(.secondary)
              }
            } else {
              HStack {
                Text("In use")
                Spacer()
                Text(model.inUse).foregroundStyle(.secondary)
              }
            }
            HStack {
              Text("Sent")
              Spacer()
              Text(bytes(model.bytesUp)).foregroundStyle(.secondary)
            }
            HStack {
              Text("Received")
              Spacer()
              Text(bytes(model.bytesDown)).foregroundStyle(.secondary)
            }
          }
          if !model.lanes.isEmpty {
            Section("Lanes") {
              ForEach(model.lanes) { lane in
                Picker(
                  selection: Binding(get: { lane.exit }, set: { move(to: $0, lane: lane.name) })
                ) {
                  ForEach(choices(for: lane), id: \.self) { Text($0).tag($0) }
                } label: {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(lane.name)
                    if lane.closed {
                      Text("Closed: its node has not answered")
                        .font(.footnote).foregroundStyle(.red)
                    }
                  }
                }
                .disabled(model.busy)
              }
            }
          }
        }

        Section {
          ForEach(model.subscriptions) { sub in
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                  if model.activeSubscriptionID == sub.id {
                    Image(systemName: "checkmark.circle.fill")
                      .foregroundColor(.accentColor)
                      .font(.caption)
                  }
                  Text(verbatim: sub.name)
                    .font(.body)
                    .lineLimit(1)
                }
                Text(verbatim: subSubtitle(sub))
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer(minLength: 4)
              if model.updatingSubscriptionID == sub.id {
                ProgressView()
              } else {
                Button {
                  Task { await model.refreshSubscription(sub) }
                } label: {
                  Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(model.updatingSubscriptionID != nil)
                .accessibilityLabel(Text("Update"))
              }
              Button(role: .destructive) {
                model.deleteSubscription(sub)
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
              .disabled(model.updatingSubscriptionID == sub.id)
              .accessibilityLabel(Text("Delete"))
            }
            .contentShape(Rectangle())
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              Button(role: .destructive) {
                model.deleteSubscription(sub)
              } label: {
                Label("Delete", systemImage: "trash")
              }
              Button {
                Task { await model.refreshSubscription(sub) }
              } label: {
                Label("Update", systemImage: "arrow.clockwise")
              }
              .tint(.blue)
            }
          }
          Button {
            newSubName = ""
            newSubURL = ""
            subError = nil
            addingSub = true
          } label: {
            Label("Add subscription", systemImage: "plus")
          }
          .disabled(model.updatingSubscriptionID != nil)
        } header: {
          Text("Subscriptions")
        } footer: {
          Text("Add, refresh, or delete subscription links. Updates take effect the next time the tunnel is turned on.")
        }

        Section {
          Button("Edit the configuration") { editing = true }
          Button("Paste a configuration") {
            if let text = UIPasteboard.general.string {
              Task { await model.take(pasted: text) }
            }
          }
        } header: {
          Text("Configuration")
        } footer: {
          Text(
            "Servers' links, the address of a subscription, or yamabiko's own configuration for the adapter mode. A change takes effect the next time the tunnel is turned on."
          )
        }

        if !model.log.isEmpty {
          Section("Log") {
            Text(model.log.suffix(60).joined(separator: "\n"))
              .font(.system(.caption2, design: .monospaced))
              .textSelection(.enabled)
            Button("Copy the log") {
              UIPasteboard.general.string = model.log.joined(separator: "\n")
            }
          }
        }

        Section {
          Text(model.version).font(.footnote).foregroundStyle(.secondary)
        }
      }
      .navigationTitle("yamabiko")
      .sheet(isPresented: $editing) { editor }
      .sheet(isPresented: $addingSub) { addSubscriptionSheet }
    }
    .navigationViewStyle(.stack)
  }

  private var addSubscriptionSheet: some View {
    NavigationView {
      Form {
        Section {
          TextField("Name (optional)", text: $newSubName)
            .disableAutocorrection(true)
          TextField("https://...", text: $newSubURL)
            .disableAutocorrection(true)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
          Button("Paste URL from clipboard") {
            if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
            {
              newSubURL = text
              subError = nil
            }
          }
        } header: {
          Text("Subscription")
        }
        if let subError {
          Section {
            Text(subError).font(.footnote).foregroundStyle(.red)
          }
        }
        if subBusy {
          Section {
            HStack {
              ProgressView()
              Text("Updating …").foregroundStyle(.secondary)
            }
          }
        }
      }
      .navigationTitle("Add subscription")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItemGroup(placement: .cancellationAction) {
          Button("Cancel") { addingSub = false }
            .disabled(subBusy)
        }
        ToolbarItemGroup(placement: .confirmationAction) {
          Button("Add") {
            submitSubscription()
          }
          .disabled(subBusy || newSubURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func submitSubscription() {
    subBusy = true
    subError = nil
    Task {
      let ok = await model.addSubscription(name: newSubName, url: newSubURL)
      subBusy = false
      if ok {
        addingSub = false
      } else {
        subError = model.problem
      }
    }
  }

  private func subSubtitle(_ sub: SavedSubscription) -> String {
    let host = URL(string: sub.url)?.host ?? sub.url
    guard let updated = sub.updatedAt else { return host }
    let rel = RelativeDateTimeFormatter()
    rel.unitsStyle = .short
    let ago = rel.localizedString(for: updated, relativeTo: Date())
    return "\(host) · \(ago)"
  }

  private var editor: some View {
    NavigationView {
      TextEditor(text: $model.config)
        .font(.system(.footnote, design: .monospaced))
        .disableAutocorrection(true)
        .textInputAutocapitalization(.never)
        .padding(.horizontal, 8)
        .navigationTitle("Configuration")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              model.save()
              editing = false
            }
          }
        }
    }
    .navigationViewStyle(.stack)
  }

  private var on: Bool {
    switch model.status {
    case .connected, .connecting, .reasserting: return true
    default: return false
    }
  }

  private var statusText: LocalizedStringKey {
    switch model.status {
    case .connected: return model.waiting ? "Reaching the exit …" : "On"
    case .connecting: return "Reaching the exit …"
    case .reasserting: return "Coming back …"
    case .disconnecting: return "Stopping …"
    default: return "Off"
    }
  }

  private func turn(_ on: Bool) {
    if on {
      Task { await model.connect() }
    } else {
      model.disconnect()
    }
  }

  private func move(to exit: String, lane: String? = nil) {
    Task { await model.move(to: exit, lane: lane) }
  }

  /// The nodes a lane can be set to: the configuration's, and the one it is
  /// set to even when the configuration no longer has it.
  private func choices(for lane: Lane) -> [String] {
    model.exits.contains(lane.exit) ? model.exits : model.exits + [lane.exit]
  }

  private func bytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .binary)
  }
}
