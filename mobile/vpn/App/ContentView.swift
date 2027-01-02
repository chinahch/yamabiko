// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import NetworkExtension
import SwiftUI
import UIKit

struct ContentView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings
  @State private var selectedTab = 0

  var body: some View {
    TabView(selection: $selectedTab) {
      HomeView()
        .tabItem { Label("Home", systemImage: "house.fill") }
        .tag(0)
      ConfigView()
        .tabItem { Label("Config", systemImage: "doc.text.fill") }
        .tag(1)
      DataView()
        .tabItem { Label("Data", systemImage: "chart.bar.fill") }
        .tag(2)
      SettingsView()
        .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        .tag(3)
    }
    .accentColor(settings.accentColor)
    .onOpenURL { url in
      let str = url.absoluteString
      if Invitation.isOne(str) {
        model.invitation = Invitation(line: str)
      } else if str.lowercased().hasPrefix("tsubasa://") {
        Task { await model.addSingleNode(uri: str) }
      }
    }
    .sheet(item: $model.invitation) { JoinView(line: $0.line) }
  }
}

private struct QRShareItem: Identifiable {
  let id = UUID()
  let title: String
  let content: String
}

/// Shadowrocket-inspired Home screen (`DLWHomeViewController` layout):
/// top control group (master toggle, global routing, connectivity test),
/// searchable & collapsible server list with flags, latency, and `(i)` detail inspector.
struct HomeView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var searchText = ""
  @State private var groupExpanded = true
  @State private var showingScanner = false
  @State private var showingAddSub = false
  @State private var showingAddNode = false
  @State private var detailNode: NodeEntry?
  @State private var shareItem: QRShareItem?
  @State private var showingRemoveTimeoutConfirm = false
  @State private var toast: String?

  private var isOn: Bool {
    switch model.status {
    case .connected, .connecting, .reasserting: return true
    default: return false
    }
  }

  private var isTransitioning: Bool {
    model.status == .connecting || model.status == .disconnecting || model.status == .reasserting || model.busy
  }

  private var routingLabel: LocalizedStringKey {
    switch model.globalRoutingMode {
    case "global": return "Proxy"
    case "direct": return "Direct"
    default: return "Config"
    }
  }

  private var filteredAndSortedNodes: [NodeEntry] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var list = model.displayNodes
    if !query.isEmpty {
      list = list.filter {
        $0.name.lowercased().contains(query) || $0.server.lowercased().contains(query)
      }
    }
    switch settings.nodeSortOrder {
    case "ping":
      list.sort { a, b in
        let pa = model.probeResults[a.name]
        let pb = model.probeResults[b.name]
        let ra: Int64 = (pa?.ok == true) ? (pa?.rttMs ?? Int64.max) : (pa == nil ? Int64.max - 1 : Int64.max)
        let rb: Int64 = (pb?.ok == true) ? (pb?.rttMs ?? Int64.max) : (pb == nil ? Int64.max - 1 : Int64.max)
        if ra != rb { return ra < rb }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
      }
    case "name":
      list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    case "country":
      list.sort { a, b in
        let ka = CountryFlagHelper.countrySortKey(for: a.name)
        let kb = CountryFlagHelper.countrySortKey(for: b.name)
        if ka != kb { return ka < kb }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
      }
    default:
      break
    }
    return list
  }

  private var timeoutCount: Int {
    model.displayNodes.filter { model.probeResults[$0.name]?.ok == false }.count
  }

  private var groupTitle: String {
    if let sub = model.activeSubscription { return sub.name }
    return NSLocalizedString("Local Servers", comment: "")
  }

  var body: some View {
    NavigationView {
      ZStack {
        List {
          controlSection

          if let problem = model.problem {
            Section {
              warningRow(problem, icon: "exclamationmark.triangle.fill", color: BrandTheme.danger)
            }
          } else if model.connected && model.silent {
            Section {
              warningRow(
                NSLocalizedString(
                  "The tunnel does not answer the application: nothing of it can be shown here.",
                  comment: ""
                ),
                icon: "antenna.radiowaves.left.and.right.slash",
                color: BrandTheme.danger
              )
            }
          }

          nodesSection

          if model.connected && !model.lanes.isEmpty {
            lanesSection
          }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: Text("Search nodes"))

        if let node = detailNode {
          NavigationLink(
            destination: NodeDetailView(node: node),
            isActive: Binding(
              get: { detailNode != nil },
              set: { if !$0 { detailNode = nil } }
            )
          ) { EmptyView() }
          .hidden()
        }
      }
      .navigationTitle("Yamabiko")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          Button {
            showingScanner = true
          } label: {
            Image(systemName: "qrcode.viewfinder")
          }
          .accessibilityLabel(Text("Scan QR Code"))
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          Menu {
            Button {
              showingAddSub = true
            } label: {
              Label("Add subscription", systemImage: "tray.and.arrow.down")
            }
            Button {
              showingAddNode = true
            } label: {
              Label("Add Server", systemImage: "server.rack")
            }
            Button {
              showingScanner = true
            } label: {
              Label("Scan QR Code", systemImage: "qrcode.viewfinder")
            }
            Button {
              pasteImport()
            } label: {
              Label("Paste from clipboard", systemImage: "doc.on.clipboard")
            }
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 17, weight: .semibold))
          }
          .accessibilityLabel(Text("Add"))
        }
      }
      .sheet(isPresented: $showingScanner) {
        QRScannerSheet { scanned in
          Task {
            await model.take(pasted: scanned)
            if model.problem == nil {
              showToast(NSLocalizedString("Imported", comment: ""))
            }
          }
        }
      }
      .sheet(isPresented: $showingAddSub) { AddSubscriptionSheet() }
      .sheet(isPresented: $showingAddNode) { AddNodeSheet() }
      .sheet(item: $shareItem) { item in
        QRCodeSheet(title: item.title, content: item.content)
      }
      .confirmationDialog(
        "Remove timed out nodes?",
        isPresented: $showingRemoveTimeoutConfirm,
        titleVisibility: .visible
      ) {
        Button("Remove Timeout Nodes", role: .destructive) {
          let removed = model.removeTimeoutNodes()
          showToast(String(format: NSLocalizedString("Removed %lld nodes", comment: ""), removed))
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(String(format: NSLocalizedString("%lld timed out nodes will be removed from the configuration.", comment: ""), timeoutCount))
      }
      .safeAreaInset(edge: .bottom) {
        if let notice = model.switchNotice ?? toast {
          ToastBanner(message: notice)
            .padding(.bottom, 10)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  // MARK: - Top Control Group (Master Switch / Global Routing / Connectivity Test)

  private var controlSection: some View {
    Section {
      // Row 1: Classic Shadowrocket master connection toggle
      HStack(spacing: 12) {
        Circle()
          .fill(statusDotColor)
          .frame(width: 9, height: 9)

        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(statusLabel)
              .font(.system(size: 15, weight: .semibold))
              .foregroundColor(.primary)
            if model.connected && !model.waiting, let start = model.connectedSince {
              TimelineView(.periodic(from: start, by: 1)) { ctx in
                Text(verbatim: BrandTheme.formatDuration(from: start, to: ctx.date))
                  .font(.system(size: 12, design: .monospaced))
                  .monospacedDigit()
                  .foregroundColor(.secondary)
              }
            }
          }
          if model.connected {
            Text(verbatim: "\(activeSummaryTitle) · ↓ \(BrandTheme.formatSpeed(model.speedDown)) ↑ \(BrandTheme.formatSpeed(model.speedUp))")
              .font(.system(size: 11))
              .foregroundColor(.secondary)
              .lineLimit(1)
          } else {
            Text(verbatim: activeSummaryTitle)
              .font(.system(size: 12))
              .foregroundColor(.secondary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 8)

        if isTransitioning {
          ProgressView()
            .padding(.trailing, 8)
        }
        Toggle("", isOn: Binding(
          get: { isOn },
          set: { next in
            BrandTheme.hapticTap()
            if next {
              Task { await model.connect(onDemandEnabled: settings.onDemandEnabled, interface: settings.onDemandInterface) }
            } else {
              Task { await model.disconnect() }
            }
          }
        ))
        .labelsHidden()
        .tint(BrandTheme.connected)
        .disabled(model.busy || model.changing || (model.config.isEmpty && !isOn))
      }
      .padding(.vertical, 4)

      // Row 2: Global Routing
      NavigationLink(destination: GlobalRoutingView()) {
        HStack {
          Image(systemName: "arrow.triangle.branch")
            .foregroundColor(settings.accentColor)
            .frame(width: 22)
          Text("Global Routing")
          Spacer()
          Text(routingLabel)
            .foregroundColor(.secondary)
        }
      }

      // Row 3: Connectivity Test
      Button {
        BrandTheme.hapticTap()
        Task {
          await model.probeAllNodes()
          if settings.autoSortByPing {
            settings.nodeSortOrder = "ping"
          }
        }
      } label: {
        HStack {
          Image(systemName: "speedometer")
            .foregroundColor(settings.accentColor)
            .frame(width: 22)
          Text("Connectivity Test")
            .foregroundColor(.primary)
          Spacer()
          if model.probingNodes {
            HStack(spacing: 6) {
              ProgressView()
                .scaleEffect(0.8)
              Text(verbatim: "\(model.probedCount)/\(model.probeTotalCount)")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundColor(.secondary)
            }
          } else {
            Text(verbatim: testMethodLabel)
              .font(.system(size: 13))
              .foregroundColor(.secondary)
          }
        }
      }
      .disabled(model.probingNodes || model.displayNodes.isEmpty)
    }
  }

  private var statusDotColor: Color {
    switch model.status {
    case .connected: return model.waiting ? BrandTheme.connecting : BrandTheme.connected
    case .connecting, .reasserting: return BrandTheme.connecting
    default: return Color.secondary.opacity(0.45)
    }
  }

  private var statusLabel: LocalizedStringKey {
    switch model.status {
    case .connected: return model.waiting ? "Reaching the exit …" : "Connected"
    case .connecting: return "Connecting"
    case .reasserting: return "Coming back …"
    case .disconnecting: return "Stopping …"
    default: return "Not Connected"
    }
  }

  private var activeSummaryTitle: String {
    let selected = model.selectedNodeName
    if !selected.isEmpty { return selected }
    return model.config.isEmpty
      ? NSLocalizedString("No node configured", comment: "")
      : NSLocalizedString("Ready to connect", comment: "")
  }

  private var testMethodLabel: String {
    if let host = URL(string: settings.testURL)?.host { return host }
    return "HTTP"
  }

  // MARK: - Nodes List Section

  private var nodesSection: some View {
    let nodes = filteredAndSortedNodes
    return Section {
      if model.displayNodes.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "server.rack")
            .font(.system(size: 28))
            .foregroundColor(.secondary)
          Text("No nodes yet")
            .font(.system(size: 15, weight: .semibold))
          Text("Add a subscription URL or import from clipboard to get started.")
            .font(.system(size: 12))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
          HStack(spacing: 10) {
            Button {
              showingAddSub = true
            } label: {
              Text("Add subscription")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(settings.accentColor))
            }
            .buttonStyle(.plain)
            Button {
              pasteImport()
            } label: {
              Text("Paste")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(settings.accentColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(settings.accentColor.opacity(0.14)))
            }
            .buttonStyle(.plain)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
      } else if groupExpanded {
        if model.connected && model.mayBeDirect && searchText.isEmpty {
          directRow
        }
        if nodes.isEmpty {
          Text("No matching nodes")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        } else {
          ForEach(nodes) { node in
            nodeRow(node)
          }
        }
      }
    } header: {
      HStack(spacing: 8) {
        Button {
          withAnimation(.easeInOut(duration: 0.2)) {
            groupExpanded.toggle()
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: groupExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 11, weight: .bold))
            Text(verbatim: groupTitle)
              .font(.system(size: 13, weight: .semibold))
              .lineLimit(1)
            Text(verbatim: "(\(model.displayNodes.count))")
              .font(.system(size: 12))
              .foregroundColor(.secondary)
          }
          .foregroundColor(.secondary)
          .textCase(nil)
        }
        .buttonStyle(.plain)

        Spacer()

        if let sub = model.activeSubscription {
          if model.updatingSubscriptionID == sub.id {
            ProgressView().scaleEffect(0.7)
          } else {
            Button {
              BrandTheme.hapticTap()
              Task {
                let ok = await model.refreshSubscription(sub)
                if ok {
                  BrandTheme.hapticSuccess()
                  showToast(NSLocalizedString("Subscription updated", comment: ""))
                }
              }
            } label: {
              Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(settings.accentColor)
            }
            .buttonStyle(.plain)
          }
        }

        if !model.displayNodes.isEmpty {
          Menu {
            Picker("Sort", selection: $settings.nodeSortOrder) {
              Text("Default").tag("default")
              Text("Ping").tag("ping")
              Text("Name").tag("name")
              Text("Country").tag("country")
            }
            if timeoutCount > 0 {
              Divider()
              Button(role: .destructive) {
                showingRemoveTimeoutConfirm = true
              } label: {
                Label(
                  String(format: NSLocalizedString("Remove Timeout (%lld)", comment: ""), timeoutCount),
                  systemImage: "trash"
                )
              }
            }
          } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
              .font(.system(size: 14, weight: .medium))
              .foregroundColor(settings.accentColor)
          }
        }
      }
    }
  }

  private var directRow: some View {
    let selected = model.inUse.isEmpty
    return Button {
      BrandTheme.hapticTap()
      Task { await model.move(to: "") }
    } label: {
      HStack(spacing: 10) {
        if model.switchingToNode == "" {
          ProgressView().scaleEffect(0.75).frame(width: 14, height: 14)
        } else {
          Circle()
            .fill(selected ? settings.accentColor : Color.clear)
            .overlay(
              Circle().stroke(selected ? settings.accentColor : Color.secondary.opacity(0.35), lineWidth: 1.2)
            )
            .frame(width: 10, height: 10)
            .frame(width: 14)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text("Direct")
            .font(.system(size: 15, weight: selected ? .semibold : .regular))
            .foregroundColor(.primary)
          Text("Bypass tunnel exit")
            .font(.system(size: 11))
            .foregroundColor(.secondary)
        }
        Spacer()
      }
      .padding(.vertical, 3)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(model.busy)
  }

  private func nodeRow(_ node: NodeEntry) -> some View {
    let probe = model.probeResults[node.name]
    let selected = node.isActive
    let flag = settings.showCountryFlags ? CountryFlagHelper.flag(for: node.name) : ""

    return HStack(spacing: 10) {
      Button {
        BrandTheme.hapticTap()
        Task { await model.selectNode(node.name) }
      } label: {
        HStack(spacing: 10) {
          if model.switchingToNode == node.name {
            ProgressView()
              .scaleEffect(0.7)
              .frame(width: 14, height: 14)
          } else {
            Circle()
              .fill(selected ? settings.accentColor : Color.clear)
              .overlay(
                Circle()
                  .stroke(selected ? settings.accentColor : Color.clear, lineWidth: 1)
              )
              .frame(width: 9, height: 9)
              .frame(width: 14)
          }

          if !flag.isEmpty {
            Text(verbatim: flag)
              .font(.system(size: 19))
          }

          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: node.name)
              .font(.system(size: 15, weight: selected ? .semibold : .regular))
              .foregroundColor(.primary)
              .lineLimit(1)
            HStack(spacing: 6) {
              Text(verbatim: protocolTag(for: node))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
              if !node.server.isEmpty {
                Text(verbatim: node.server)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundColor(.secondary)
                  .lineLimit(1)
              }
            }
          }

          Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(model.busy)

      // Right-aligned latency readout (tap to re-probe single node)
      if model.probingNodeNames.contains(node.name) {
        ProgressView()
          .scaleEffect(0.72)
          .frame(width: 44)
      } else if let probe {
        Button {
          BrandTheme.hapticTap()
          Task { await model.probeSingleNode(node.name) }
        } label: {
          Text(verbatim: probe.ok ? "\(max(1, probe.rttMs)) ms" : NSLocalizedString("Timeout", comment: ""))
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
            .foregroundColor(probe.ok ? BrandTheme.rttColor(probe.rttMs) : BrandTheme.danger)
            .frame(minWidth: 44, alignment: .trailing)
        }
        .buttonStyle(.plain)
      }

      // Shadowrocket (i) detail inspector button
      Button {
        detailNode = node
      } label: {
        Image(systemName: "info.circle")
          .font(.system(size: 17))
          .foregroundColor(settings.accentColor)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Node Details"))
    }
    .padding(.vertical, 3)
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      Button(role: .destructive) {
        model.deleteNode(named: node.name)
      } label: {
        Label("Delete", systemImage: "trash")
      }
      if !node.rawURI.isEmpty {
        Button {
          shareItem = QRShareItem(title: node.name, content: node.rawURI)
        } label: {
          Label("Share", systemImage: "qrcode")
        }
        .tint(settings.accentColor)
      }
      Button {
        Task { await model.probeSingleNode(node.name) }
      } label: {
        Label("Test", systemImage: "speedometer")
      }
      .tint(.teal)
    }
  }

  private func protocolTag(for node: NodeEntry) -> String {
    var parts = ["TSUBASA"]
    if !node.transport.isEmpty { parts.append(node.transport.uppercased()) }
    if !node.look.isEmpty && node.look.lowercased() != "none" { parts.append(node.look.uppercased()) }
    return parts.joined(separator: "·")
  }

  // MARK: - Lanes Section

  private var lanesSection: some View {
    Section("Lanes") {
      ForEach(model.lanes) { lane in
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: lane.name)
              .font(.system(size: 15, weight: .medium))
            if lane.closed {
              Text("Closed: its node has not answered")
                .font(.system(size: 11))
                .foregroundColor(BrandTheme.danger)
            }
          }
          Spacer()
          Picker(
            selection: Binding(
              get: { lane.exit },
              set: { next in Task { await model.move(to: next, lane: lane.name) } }
            )
          ) {
            ForEach(choices(for: lane), id: \.self) { choice in
              Text(verbatim: choice).tag(choice)
            }
          } label: {
            Text(verbatim: lane.exit)
          }
          .pickerStyle(.menu)
          .disabled(model.busy)
        }
      }
    }
  }

  private func warningRow(_ message: String, icon: String, color: Color) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon)
        .foregroundColor(color)
        .font(.system(size: 15))
      Text(verbatim: message)
        .font(.system(size: 13))
        .foregroundColor(color)
      Spacer(minLength: 0)
    }
    .padding(.vertical, 2)
  }

  private func pasteImport() {
    guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty
    else { return }
    BrandTheme.hapticTap()
    Task {
      await model.take(pasted: text)
      if model.problem == nil {
        BrandTheme.hapticSuccess()
        showToast(NSLocalizedString("Imported", comment: ""))
      }
    }
  }

  private func choices(for lane: Lane) -> [String] {
    model.exits.contains(lane.exit) ? model.exits : model.exits + [lane.exit]
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      if toast == text { toast = nil }
    }
  }
}
