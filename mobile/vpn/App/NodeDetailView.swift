// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Shadowrocket-style Global Routing selector (Config / Proxy / Direct).
struct GlobalRoutingView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  private let options: [(mode: String, title: LocalizedStringKey, desc: LocalizedStringKey, icon: String)] = [
    ("rules", "Config", "Forward traffic based on the config file rules.", "doc.text.magnifyingglass"),
    ("global", "Proxy", "Route all traffic through the selected node.", "globe"),
    ("direct", "Direct", "Bypass the proxy and connect directly.", "arrow.right.circle"),
  ]

  var body: some View {
    List {
      Section {
        ForEach(options, id: \.mode) { option in
          Button {
            BrandTheme.hapticTap()
            Task { await model.setGlobalRoutingMode(option.mode) }
          } label: {
            HStack(spacing: 12) {
              Image(systemName: option.icon)
                .font(.system(size: 17))
                .foregroundColor(settings.accentColor)
                .frame(width: 24)
              VStack(alignment: .leading, spacing: 2) {
                Text(option.title)
                  .font(.system(size: 15, weight: .medium))
                  .foregroundColor(.primary)
                Text(option.desc)
                  .font(.system(size: 12))
                  .foregroundColor(.secondary)
              }
              Spacer()
              if model.globalRoutingMode == option.mode {
                Image(systemName: "checkmark")
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundColor(settings.accentColor)
              }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } footer: {
        Text("Config uses Yamabiko routing rules and domestic bypass. Proxy forces all traffic through the active exit node. Direct pauses tunneling or routes directly.")
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Global Routing")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Shadowrocket-style server detail & editor view (`DLWServerViewController` equivalent).
struct NodeDetailView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings
  @Environment(\.dismiss) private var dismiss

  let node: NodeEntry

  @State private var name: String
  @State private var host: String
  @State private var port: String
  @State private var password: String
  @State private var transport: String
  @State private var look: String
  @State private var sni: String
  @State private var showingQR = false
  @State private var showingDeleteConfirm = false
  @State private var toast: String?

  private var canEdit: Bool { !node.rawURI.isEmpty }

  init(node: NodeEntry) {
    self.node = node
    _name = State(initialValue: node.name)
    _host = State(initialValue: node.host)
    _port = State(initialValue: node.port)
    _password = State(initialValue: node.password)
    _transport = State(initialValue: node.transport.isEmpty ? "udp" : node.transport.lowercased())
    _look = State(initialValue: node.look.isEmpty ? "none" : node.look.lowercased())
    _sni = State(initialValue: node.sni)
  }

  private var currentURI: String {
    if canEdit {
      return TOMLConfigHelper.buildTsubasaURI(
        name: name,
        host: host,
        port: port,
        password: password,
        transport: transport,
        look: look,
        sni: sni
      )
    }
    return node.rawURI
  }

  var body: some View {
    Form {
      Section("Server") {
        HStack {
          Text("Type")
          Spacer()
          Text(verbatim: "TSUBASA")
            .foregroundColor(.secondary)
            .font(.system(size: 14, design: .monospaced))
        }
        HStack {
          Text("Remarks")
          Spacer()
          TextField("Remarks", text: $name)
            .multilineTextAlignment(.trailing)
            .disabled(!canEdit)
        }
        HStack {
          Text("Address")
          Spacer()
          TextField("host.example.com", text: $host)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .font(.system(size: 14, design: .monospaced))
            .disabled(!canEdit)
        }
        HStack {
          Text("Port")
          Spacer()
          TextField("443", text: $port)
            .multilineTextAlignment(.trailing)
            .keyboardType(.numberPad)
            .font(.system(size: 14, design: .monospaced))
            .disabled(!canEdit)
        }
        if canEdit {
          HStack {
            Text("Password")
            Spacer()
            SecureField("Optional", text: $password)
              .multilineTextAlignment(.trailing)
              .textInputAutocapitalization(.never)
              .disableAutocorrection(true)
          }
        }
      }

      Section("Transport") {
        Picker("Protocol", selection: $transport) {
          Text(verbatim: "UDP").tag("udp")
          Text(verbatim: "FakeTCP").tag("faketcp")
        }
        .disabled(!canEdit)

        Picker("Obfuscation", selection: $look) {
          Text("None").tag("none")
          Text(verbatim: "TLS").tag("tls")
          Text(verbatim: "QUIC").tag("quic")
        }
        .disabled(!canEdit)

        HStack {
          Text(verbatim: "SNI")
          Spacer()
          TextField("Optional", text: $sni)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .font(.system(size: 14, design: .monospaced))
            .disabled(!canEdit)
        }
      }

      Section("Connectivity Test") {
        Button {
          BrandTheme.hapticTap()
          Task { await model.probeSingleNode(node.name) }
        } label: {
          HStack {
            Text("Test Latency")
              .foregroundColor(settings.accentColor)
            Spacer()
            if model.probingNodeNames.contains(node.name) {
              ProgressView()
            } else if let res = model.probeResults[node.name] {
              Text(verbatim: res.ok ? "\(max(1, res.rttMs)) ms" : NSLocalizedString("Timeout", comment: ""))
                .monospacedDigit()
                .foregroundColor(res.ok ? BrandTheme.rttColor(res.rttMs) : BrandTheme.danger)
            }
          }
        }
      }

      if !currentURI.isEmpty {
        Section("Share") {
          Button {
            UIPasteboard.general.string = currentURI
            BrandTheme.hapticSuccess()
            showToast(NSLocalizedString("Copied link", comment: ""))
          } label: {
            Label("Copy Link", systemImage: "doc.on.doc")
          }
          Button {
            showingQR = true
          } label: {
            Label("QR Code", systemImage: "qrcode")
          }
        }
      }

      Section {
        Button(role: .destructive) {
          showingDeleteConfirm = true
        } label: {
          HStack {
            Spacer()
            Text("Delete Node")
            Spacer()
          }
        }
      }
    }
    .navigationTitle("Node Details")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if canEdit {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedHost.isEmpty else { return }
            model.updateNode(oldName: node.name, newURI: currentURI)
            BrandTheme.hapticSuccess()
            dismiss()
          }
          .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .sheet(isPresented: $showingQR) {
      QRCodeSheet(title: name.isEmpty ? node.name : name, content: currentURI)
    }
    .confirmationDialog("Delete this node?", isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
      Button("Delete", role: .destructive) {
        model.deleteNode(named: node.name)
        dismiss()
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(verbatim: node.name)
    }
    .safeAreaInset(edge: .bottom) {
      if let toast {
        ToastBanner(message: toast)
          .padding(.bottom, 10)
      }
    }
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      if toast == text { toast = nil }
    }
  }
}

/// Sheet for adding a single Tsubasa node either by URI paste or manual form entry.
struct AddNodeSheet: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.dismiss) private var dismiss

  @State private var inputMode = 0  // 0: Paste URI, 1: Manual
  @State private var rawURI = ""
  @State private var name = ""
  @State private var host = ""
  @State private var port = "443"
  @State private var password = ""
  @State private var transport = "udp"
  @State private var look = "none"
  @State private var sni = ""
  @State private var busy = false
  @State private var error: String?

  private var canSubmit: Bool {
    if inputMode == 0 {
      return !rawURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    return !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationView {
      Form {
        Section {
          Picker("Input Mode", selection: $inputMode) {
            Text("Link").tag(0)
            Text("Manual").tag(1)
          }
          .pickerStyle(.segmented)
        }

        if inputMode == 0 {
          Section {
            TextEditor(text: $rawURI)
              .frame(minHeight: 88)
              .font(.system(.footnote, design: .monospaced))
              .textInputAutocapitalization(.never)
              .disableAutocorrection(true)
            Button {
              if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
              {
                rawURI = text
                error = nil
              }
            } label: {
              Label("Paste from clipboard", systemImage: "doc.on.clipboard")
            }
          } header: {
            Text(verbatim: "tsubasa://")
          } footer: {
            Text("Paste a tsubasa:// share link.")
          }
        } else {
          Section("Server") {
            TextField("Remarks", text: $name)
            TextField("Address", text: $host)
              .textInputAutocapitalization(.never)
              .disableAutocorrection(true)
            TextField("Port", text: $port)
              .keyboardType(.numberPad)
            SecureField("Password", text: $password)
              .textInputAutocapitalization(.never)
              .disableAutocorrection(true)
          }
          Section("Transport") {
            Picker("Protocol", selection: $transport) {
              Text(verbatim: "UDP").tag("udp")
              Text(verbatim: "FakeTCP").tag("faketcp")
            }
            Picker("Obfuscation", selection: $look) {
              Text("None").tag("none")
              Text(verbatim: "TLS").tag("tls")
              Text(verbatim: "QUIC").tag("quic")
            }
            TextField("SNI (optional)", text: $sni)
              .textInputAutocapitalization(.never)
              .disableAutocorrection(true)
          }
        }

        if let error {
          Section {
            Text(verbatim: error)
              .font(.footnote)
              .foregroundColor(BrandTheme.danger)
          }
        }
      }
      .navigationTitle("Add Server")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
            .disabled(busy)
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            ProgressView()
          } else {
            Button("Add") { submit() }
              .disabled(!canSubmit)
          }
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func submit() {
    busy = true
    error = nil
    let uri: String
    if inputMode == 0 {
      uri = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
      uri = TOMLConfigHelper.buildTsubasaURI(
        name: name,
        host: host,
        port: port,
        password: password,
        transport: transport,
        look: look,
        sni: sni
      )
    }
    Task {
      let ok = await model.addSingleNode(uri: uri)
      busy = false
      if ok {
        BrandTheme.hapticSuccess()
        dismiss()
      } else {
        error = model.problem
      }
    }
  }
}
