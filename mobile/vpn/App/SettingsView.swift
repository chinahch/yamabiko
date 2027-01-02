// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Shadowrocket-inspired Settings tab with On Demand, Latency Test, Subscribe,
/// Tunnel parameters, Mesh (`MachinesView`), Appearance, Diagnostics, and About.
struct SettingsView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var toast: String?

  private var routingLabel: LocalizedStringKey {
    switch model.globalRoutingMode {
    case "global": return "Proxy"
    case "direct": return "Direct"
    default: return "Config"
    }
  }

  private var testURLShort: String {
    if let match = AppSettings.testURLPresets.first(where: { $0.url == settings.testURL }) {
      return match.label
    }
    return URL(string: settings.testURL)?.host ?? settings.testURL
  }

  private var meshBadge: String {
    if model.network.state == "in" {
      let count = model.network.machines.count
      return count > 0 ? "\(count)" : NSLocalizedString("On", comment: "")
    }
    return model.connected ? NSLocalizedString("Ready", comment: "") : NSLocalizedString("Off", comment: "")
  }

  var body: some View {
    NavigationView {
      List {
        // Section 1: Proxy & Connection
        Section("Proxy") {
          NavigationLink(destination: OnDemandSettingsView()) {
            HStack {
              Label {
                Text("On Demand")
              } icon: {
                Image(systemName: "bolt.fill")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              Text(settings.onDemandEnabled ? "On" : "Off")
                .foregroundColor(.secondary)
            }
          }

          NavigationLink(destination: GlobalRoutingView()) {
            HStack {
              Label {
                Text("Global Routing")
              } icon: {
                Image(systemName: "arrow.triangle.branch")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              Text(routingLabel)
                .foregroundColor(.secondary)
            }
          }
        }

        // Section 2: Latency Test
        Section("Latency Test") {
          NavigationLink(destination: LatencyTestSettingsView()) {
            HStack {
              Label {
                Text("Test URL")
              } icon: {
                Image(systemName: "speedometer")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              Text(verbatim: testURLShort)
                .foregroundColor(.secondary)
                .lineLimit(1)
            }
          }

          Toggle(isOn: $settings.autoSortByPing) {
            Label {
              Text("Sort by Ping")
            } icon: {
              Image(systemName: "arrow.up.arrow.down")
                .foregroundColor(settings.accentColor)
            }
          }
        }

        // Section 3: Subscribe
        Section("Subscribe") {
          Toggle(isOn: $settings.updateSubOnOpen) {
            Label {
              Text("Update on Open")
            } icon: {
              Image(systemName: "arrow.clockwise")
                .foregroundColor(settings.accentColor)
            }
          }
        }

        // Section 4: Tunnel Parameters
        Section("Tunnel") {
          NavigationLink(destination: TunnelParamsView()) {
            Label {
              Text("Tunnel Parameters")
            } icon: {
              Image(systemName: "slider.horizontal.3")
                .foregroundColor(settings.accentColor)
            }
          }
        }

        // Section 5: Mesh Network
        Section("Mesh") {
          NavigationLink(destination: MachinesView()) {
            HStack {
              Label {
                Text("Machines")
              } icon: {
                Image(systemName: "network")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              Text(verbatim: meshBadge)
                .foregroundColor(.secondary)
            }
          }
        }

        // Section 6: Appearance
        Section("Appearance") {
          NavigationLink(destination: AppearanceSettingsView()) {
            Label {
              Text("Appearance")
            } icon: {
              Image(systemName: "paintbrush.fill")
                .foregroundColor(settings.accentColor)
            }
          }
        }

        // Section 7: Diagnostics & About
        Section("About") {
          Button {
            UIPasteboard.general.string = model.diagnosticsReport()
            BrandTheme.hapticSuccess()
            showToast(NSLocalizedString("Copied diagnostics", comment: ""))
          } label: {
            Label {
              Text("Copy Diagnostics")
                .foregroundColor(.primary)
            } icon: {
              Image(systemName: "stethoscope")
                .foregroundColor(settings.accentColor)
            }
          }

          HStack {
            Label {
              Text("Core Version")
            } icon: {
              Image(systemName: "cpu")
                .foregroundColor(.secondary)
            }
            Spacer()
            Text(verbatim: model.version)
              .font(.system(size: 12, design: .monospaced))
              .foregroundColor(.secondary)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
          }
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) {
        if let toast {
          ToastBanner(message: toast)
            .padding(.bottom, 10)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      if toast == text { toast = nil }
    }
  }
}

/// Real iOS `NEOnDemandRuleConnect` settings.
struct OnDemandSettingsView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  var body: some View {
    List {
      Section {
        Toggle("Connect On Demand", isOn: $settings.onDemandEnabled)
          .onChange(of: settings.onDemandEnabled) { enabled in
            Task { await model.applyOnDemand(enabled: enabled, interface: settings.onDemandInterface) }
          }
      } footer: {
        Text("Automatically connect Yamabiko when matching network conditions are active. Turning the main switch off disables On Demand for that session.")
      }

      if settings.onDemandEnabled {
        Section("Interface Type") {
          Picker("Network", selection: $settings.onDemandInterface) {
            Text("Any").tag("any")
            Text(verbatim: "Wi-Fi").tag("wifi")
            Text("Cellular").tag("cellular")
          }
          .pickerStyle(.inline)
          .labelsHidden()
          .onChange(of: settings.onDemandInterface) { iface in
            Task { await model.applyOnDemand(enabled: settings.onDemandEnabled, interface: iface) }
          }
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("On Demand")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Latency test URL selector and custom endpoint editor.
struct LatencyTestSettingsView: View {
  @EnvironmentObject private var settings: AppSettings
  @State private var customURL = ""

  var body: some View {
    List {
      Section("Presets") {
        ForEach(AppSettings.testURLPresets, id: \.url) { preset in
          Button {
            BrandTheme.hapticTap()
            settings.testURL = preset.url
            customURL = preset.url
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: preset.label)
                  .foregroundColor(.primary)
                Text(verbatim: preset.url)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundColor(.secondary)
                  .lineLimit(1)
              }
              Spacer()
              if settings.testURL == preset.url {
                Image(systemName: "checkmark")
                  .foregroundColor(settings.accentColor)
              }
            }
          }
        }
      }

      Section("Custom URL") {
        TextField("http://cp.cloudflare.com/generate_204", text: $customURL)
          .textInputAutocapitalization(.never)
          .disableAutocorrection(true)
          .keyboardType(.URL)
          .font(.system(size: 13, design: .monospaced))
        Button("Apply Custom URL") {
          let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty, URL(string: trimmed) != nil else { return }
          settings.testURL = trimmed
          BrandTheme.hapticSuccess()
        }
        .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Test URL")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { customURL = settings.testURL }
  }
}

/// Low-level Yamabiko TOML tunnel parameter editor.
struct TunnelParamsView: View {
  @EnvironmentObject private var model: TunnelModel
  @State private var showingResetConfirm = false
  @State private var toast: String?

  private var ipv6Binding: Binding<String> {
    Binding(
      get: { TOMLConfigHelper.getString(text: model.config, section: "route", key: "ipv6") ?? "block" },
      set: { val in writeConfig { TOMLConfigHelper.setString(text: $0, section: "route", key: "ipv6", value: val) } }
    )
  }

  private var pathsBinding: Binding<Int> {
    Binding(
      get: { max(1, min(8, TOMLConfigHelper.getInt(text: model.config, section: nil, key: "paths") ?? 1)) },
      set: { val in writeConfig { TOMLConfigHelper.setInt(text: $0, section: nil, key: "paths", value: val) } }
    )
  }

  private var fecBinding: Binding<Bool> {
    Binding(
      get: { TOMLConfigHelper.getBool(text: model.config, section: "fec", key: "enabled") ?? false },
      set: { val in writeConfig { TOMLConfigHelper.setBool(text: $0, section: "fec", key: "enabled", value: val) } }
    )
  }

  private var reorderBinding: Binding<Bool> {
    Binding(
      get: { TOMLConfigHelper.getBool(text: model.config, section: nil, key: "reorder") ?? true },
      set: { val in writeConfig { TOMLConfigHelper.setBool(text: $0, section: nil, key: "reorder", value: val) } }
    )
  }

  private var streamsTCPBinding: Binding<Bool> {
    Binding(
      get: { TOMLConfigHelper.getBool(text: model.config, section: "streams", key: "tcp") ?? true },
      set: { val in writeConfig { TOMLConfigHelper.setBool(text: $0, section: "streams", key: "tcp", value: val) } }
    )
  }

  private var streamsUDPBinding: Binding<Bool> {
    Binding(
      get: { TOMLConfigHelper.getBool(text: model.config, section: "streams", key: "udp") ?? true },
      set: { val in writeConfig { TOMLConfigHelper.setBool(text: $0, section: "streams", key: "udp", value: val) } }
    )
  }

  private var streamsH3Binding: Binding<Bool> {
    Binding(
      get: { TOMLConfigHelper.getBool(text: model.config, section: "streams", key: "http3") ?? false },
      set: { val in writeConfig { TOMLConfigHelper.setBool(text: $0, section: "streams", key: "http3", value: val) } }
    )
  }

  var body: some View {
    List {
      Section {
        Picker("IPv6 Mode", selection: ipv6Binding) {
          Text("Block").tag("block")
          Text("Direct").tag("direct")
          Text("Tunnel").tag("tunnel")
        }
        Stepper(value: pathsBinding, in: 1...8) {
          HStack {
            Text("Paths")
            Spacer()
            Text(verbatim: "\(pathsBinding.wrappedValue)")
              .foregroundColor(.secondary)
              .monospacedDigit()
          }
        }
        Toggle("FEC", isOn: fecBinding)
        Toggle("Reorder", isOn: reorderBinding)
      } header: {
        Text("Transport")
      } footer: {
        Text("Changes take effect on next connect (or hot-applied where supported).")
      }
      .disabled(model.config.isEmpty)

      Section("Streams") {
        Toggle(isOn: streamsTCPBinding) { Text(verbatim: "TCP") }
        Toggle(isOn: streamsUDPBinding) { Text(verbatim: "UDP") }
        Toggle(isOn: streamsH3Binding) { Text(verbatim: "HTTP/3") }
      }
      .disabled(model.config.isEmpty)

      Section {
        Button(role: .destructive) {
          showingResetConfirm = true
        } label: {
          HStack {
            Spacer()
            Text("Reset VPN Profile")
            Spacer()
          }
        }
      } footer: {
        Text("Removes Yamabiko's NetworkExtension profile from iOS Settings. Your saved nodes and subscriptions remain intact.")
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Tunnel Parameters")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Reset VPN Profile?", isPresented: $showingResetConfirm, titleVisibility: .visible) {
      Button("Reset VPN Profile", role: .destructive) {
        Task { await model.resetVPNProfile() }
      }
      Button("Cancel", role: .cancel) {}
    }
    .safeAreaInset(edge: .bottom) {
      if let toast {
        ToastBanner(message: toast)
          .padding(.bottom, 10)
      }
    }
  }

  private func writeConfig(_ transform: (String) -> String) {
    guard !model.config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    model.config = transform(model.config)
    model.save()
    toast = NSLocalizedString("Saved", comment: "")
    Task {
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      toast = nil
    }
  }
}

/// Appearance, Accent Color swatches, and Country Flags settings.
struct AppearanceSettingsView: View {
  @EnvironmentObject private var settings: AppSettings

  var body: some View {
    List {
      Section("Theme") {
        Picker("Theme", selection: $settings.appearanceMode) {
          Text("System").tag(0)
          Text("Light").tag(1)
          Text("Dark").tag(2)
        }
        .pickerStyle(.inline)
        .labelsHidden()
      }

      Section("Accent Color") {
        ForEach(AppSettings.accentOptions, id: \.id) { option in
          Button {
            BrandTheme.hapticTap()
            settings.accentTheme = option.id
          } label: {
            HStack(spacing: 12) {
              Circle()
                .fill(option.color)
                .frame(width: 22, height: 22)
              Text(LocalizedStringKey(option.name))
                .foregroundColor(.primary)
              Spacer()
              if settings.accentTheme == option.id {
                Image(systemName: "checkmark")
                  .foregroundColor(option.color)
              }
            }
          }
        }
      }

      Section("Nodes") {
        Toggle("Show Country Flags", isOn: $settings.showCountryFlags)
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Appearance")
    .navigationBarTitleDisplayMode(.inline)
  }
}
