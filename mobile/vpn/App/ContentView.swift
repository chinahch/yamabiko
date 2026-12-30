// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import NetworkExtension
import SwiftUI
import UIKit

struct ContentView: View {
  @EnvironmentObject private var model: TunnelModel
  @State private var selectedTab = 0

  var body: some View {
    TabView(selection: $selectedTab) {
      HomeView(selectedTab: $selectedTab)
        .tabItem { Label("Home", systemImage: "bolt.shield.fill") }
        .tag(0)
      ConfigView()
        .tabItem { Label("Config", systemImage: "square.stack.3d.up.fill") }
        .tag(1)
      MachinesView()
        .tabItem { Label("Machines", systemImage: "network") }
        .tag(2)
      LogsView()
        .tabItem { Label("Log", systemImage: "terminal.fill") }
        .tag(3)
    }
    .accentColor(BrandTheme.accent)
    // The line of an invitation is an address of this application's: the camera
    // opens it from the code on another machine.
    .onOpenURL { model.invitation = Invitation(line: $0.absoluteString) }
    .sheet(item: $model.invitation) { JoinView(line: $0.line) }
  }
}

/// Main dashboard: hero connection card, live speed & traffic sparkline, inline node
/// switcher with latency probing, and lane routing overrides.
struct HomeView: View {
  @EnvironmentObject private var model: TunnelModel
  @Binding var selectedTab: Int
  @State private var addingSub = false

  private var isOn: Bool {
    switch model.status {
    case .connected, .connecting, .reasserting: return true
    default: return false
    }
  }

  private var isTransitioning: Bool {
    model.status == .connecting || model.status == .disconnecting || model.status == .reasserting || model.busy
  }

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(spacing: 16) {
          heroCard
          if let problem = model.problem {
            warningCard(problem, icon: "exclamationmark.triangle.fill", color: BrandTheme.danger)
          } else if model.connected && model.silent {
            warningCard(
              NSLocalizedString(
                "The tunnel does not answer the application: nothing of it can be shown here.",
                comment: ""
              ),
              icon: "antenna.radiowaves.left.and.right.slash",
              color: BrandTheme.danger
            )
          }
          trafficCard
          nodesSection
          if model.connected && !model.lanes.isEmpty {
            lanesSection
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 24)
      }
      .background(BrandTheme.background)
      .navigationTitle("Yamabiko")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button {
            addingSub = true
          } label: {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 18, weight: .semibold))
              .foregroundColor(BrandTheme.accent)
          }
          .accessibilityLabel(Text("Add subscription"))
        }
      }
      .sheet(isPresented: $addingSub) { AddSubscriptionSheet() }
      .safeAreaInset(edge: .bottom) {
        if let notice = model.switchNotice {
          ToastBanner(message: notice)
            .padding(.bottom, 10)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  // MARK: - Hero Status & Power Card

  private var heroCard: some View {
    let connected = model.connected && !model.waiting
    let connecting = model.status == .connecting || model.status == .reasserting || (model.connected && model.waiting)

    return ZStack {
      if connected {
        BrandTheme.heroConnectedGradient
      } else if connecting {
        BrandTheme.heroConnectingGradient
      } else {
        BrandTheme.card
      }

      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 14) {
          VStack(alignment: .leading, spacing: 6) {
            // Status Pill
            HStack(spacing: 6) {
              Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
              Text(statusLabel)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isOn ? .white : .secondary)
              if connected, let start = model.connectedSince {
                Text(verbatim: "·")
                  .foregroundColor(Color.white.opacity(0.5))
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                  Text(verbatim: BrandTheme.formatDuration(from: start, to: ctx.date))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(Color.white.opacity(0.85))
                }
              }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
              Capsule().fill(isOn ? Color.white.opacity(0.14) : BrandTheme.subtleSurface)
            )

            // Active Node Title
            Text(verbatim: heroTitle)
              .font(.system(size: 20, weight: .bold))
              .foregroundColor(isOn ? .white : .primary)
              .lineLimit(1)
              .minimumScaleFactor(0.8)

            // Host / Subtitle
            Text(verbatim: heroSubtitle)
              .font(.system(size: 12))
              .foregroundColor(isOn ? Color.white.opacity(0.75) : .secondary)
              .lineLimit(1)
          }

          Spacer(minLength: 4)

          // Tactile Power Ring Button
          Button {
            BrandTheme.hapticTap()
            toggleTunnel()
          } label: {
            ZStack {
              Circle()
                .fill(powerHaloColor)
                .frame(width: 72, height: 72)
              Circle()
                .fill(powerCoreColor)
                .frame(width: 58, height: 58)
                .shadow(color: powerShadowColor, radius: 10, x: 0, y: 4)
              if isTransitioning {
                ProgressView()
                  .progressViewStyle(CircularProgressViewStyle(tint: .white))
              } else {
                Image(systemName: "power")
                  .font(.system(size: 24, weight: .bold))
                  .foregroundColor(isOn ? .white : BrandTheme.accent)
              }
            }
          }
          .buttonStyle(.plain)
          .disabled(model.busy || model.config.isEmpty || model.changing)
          .opacity(model.config.isEmpty ? 0.45 : 1)
          .accessibilityLabel(Text(isOn ? "Disconnect" : "Connect"))
        }

        // Bottom live telemetry strip when connected
        if model.connected, let tel = model.telemetry {
          HStack(spacing: 8) {
            if tel.rttMs > 0 {
              heroMetricChip(label: NSLocalizedString("RTT", comment: ""), value: "\(tel.rttMs) ms")
            }
            heroMetricChip(
              label: NSLocalizedString("Loss", comment: ""),
              value: String(format: "%.1f%%", tel.loss * 100.0)
            )
            if tel.totalPaths > 0 {
              heroMetricChip(
                label: NSLocalizedString("Paths", comment: ""),
                value: "\(tel.activePaths)/\(tel.totalPaths)"
              )
            }
            if tel.connections > 0 {
              heroMetricChip(
                label: NSLocalizedString("Conns", comment: ""),
                value: "\(tel.connections)"
              )
            }
            Spacer(minLength: 0)
          }
        }
      }
      .padding(18)
    }
    .frame(maxWidth: .infinity)
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .stroke(isOn ? Color.white.opacity(0.16) : BrandTheme.border, lineWidth: 0.8)
    )
    .shadow(color: isOn ? BrandTheme.accent.opacity(0.22) : Color.black.opacity(0.04), radius: 14, x: 0, y: 6)
  }

  private func heroMetricChip(label: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(verbatim: label)
        .font(.system(size: 10, weight: .medium))
        .foregroundColor(Color.white.opacity(0.65))
      Text(verbatim: value)
        .font(.system(size: 12, weight: .bold))
        .monospacedDigit()
        .foregroundColor(.white)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 5)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.white.opacity(0.12))
    )
  }

  private var statusDotColor: Color {
    switch model.status {
    case .connected: return model.waiting ? BrandTheme.connecting : BrandTheme.connected
    case .connecting, .reasserting: return BrandTheme.connecting
    default: return Color.secondary.opacity(0.6)
    }
  }

  private var statusLabel: LocalizedStringKey {
    switch model.status {
    case .connected: return model.waiting ? "Reaching the exit …" : "Protected"
    case .connecting: return "Reaching the exit …"
    case .reasserting: return "Coming back …"
    case .disconnecting: return "Stopping …"
    default: return "Disconnected"
    }
  }

  private var heroTitle: String {
    let selected = model.selectedNodeName
    if !selected.isEmpty { return selected }
    if model.connected && model.active.isEmpty { return NSLocalizedString("Direct", comment: "") }
    return model.config.isEmpty
      ? NSLocalizedString("No node configured", comment: "")
      : NSLocalizedString("Ready to connect", comment: "")
  }

  private var heroSubtitle: String {
    let selected = model.selectedNodeName
    if let meta = model.parsedNodes.first(where: { $0.name == selected }), !meta.server.isEmpty {
      var parts = [meta.server]
      if !meta.transport.isEmpty { parts.append(meta.transport.uppercased()) }
      if !meta.look.isEmpty { parts.append(meta.look.uppercased()) }
      return parts.joined(separator: " · ")
    }
    if let activeSub = model.subscriptions.first(where: { $0.id == model.activeSubscriptionID }) {
      return activeSub.name
    }
    return model.config.isEmpty
      ? NSLocalizedString("Tap + to add a subscription", comment: "")
      : NSLocalizedString("Tap power to start tunnel", comment: "")
  }

  private var powerHaloColor: Color {
    if model.connected && !model.waiting { return BrandTheme.connected.opacity(0.24) }
    if model.status == .connecting || model.status == .reasserting || model.waiting {
      return BrandTheme.connecting.opacity(0.22)
    }
    return BrandTheme.accent.opacity(0.10)
  }

  private var powerCoreColor: Color {
    if model.connected && !model.waiting { return BrandTheme.connected }
    if model.status == .connecting || model.status == .reasserting || model.waiting {
      return BrandTheme.connecting
    }
    return BrandTheme.subtleSurface
  }

  private var powerShadowColor: Color {
    if model.connected && !model.waiting { return BrandTheme.connected.opacity(0.45) }
    if model.status == .connecting || model.status == .reasserting {
      return BrandTheme.connecting.opacity(0.40)
    }
    return Color.clear
  }

  // MARK: - Live Throughput & Traffic Card

  private var trafficCard: some View {
    SurfaceCard(padding: 14) {
      VStack(spacing: 10) {
        HStack(spacing: 12) {
          trafficStat(
            symbol: "arrow.down.circle.fill",
            tint: BrandTheme.accent,
            label: "Download",
            speed: model.connected ? BrandTheme.formatSpeed(model.speedDown) : "0 B/s",
            total: BrandTheme.formatBytes(model.bytesDown)
          )
          Divider().frame(height: 36)
          trafficStat(
            symbol: "arrow.up.circle.fill",
            tint: BrandTheme.connecting,
            label: "Upload",
            speed: model.connected ? BrandTheme.formatSpeed(model.speedUp) : "0 B/s",
            total: BrandTheme.formatBytes(model.bytesUp)
          )
        }

        if model.connected {
          TrafficSparklineView(down: model.speedHistoryDown, up: model.speedHistoryUp)
            .frame(height: 44)
        }
      }
    }
  }

  private func trafficStat(symbol: String, tint: Color, label: LocalizedStringKey, speed: String, total: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .font(.system(size: 20))
        .foregroundColor(tint)
      VStack(alignment: .leading, spacing: 2) {
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .foregroundColor(.secondary)
        Text(verbatim: speed)
          .font(.system(size: 14, weight: .bold))
          .monospacedDigit()
          .lineLimit(1)
        Text(verbatim: total)
          .font(.system(size: 11))
          .monospacedDigit()
          .foregroundColor(.secondary)
      }
      Spacer(minLength: 0)
    }
  }

  // MARK: - Nodes Section

  private var nodesSection: some View {
    let nodes = model.displayNodes
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Nodes")
          .font(.system(size: 13, weight: .semibold))
          .foregroundColor(.secondary)
          .padding(.leading, 4)
        if !nodes.isEmpty {
          MetricPill(text: "\(nodes.count)", color: BrandTheme.accent)
        }
        Spacer()
        if !nodes.isEmpty {
          Button {
            BrandTheme.hapticTap()
            Task { await model.probeAllNodes() }
          } label: {
            HStack(spacing: 5) {
              if model.probingNodes {
                ProgressView()
                  .scaleEffect(0.75)
                  .frame(width: 12, height: 12)
              } else {
                Image(systemName: "speedometer")
                  .font(.system(size: 12, weight: .semibold))
              }
              Text("Test Latency")
                .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(BrandTheme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(BrandTheme.accent.opacity(0.14)))
          }
          .disabled(model.probingNodes)
        }
      }

      if nodes.isEmpty {
        SurfaceCard {
          VStack(spacing: 12) {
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
                addingSub = true
              } label: {
                Label("Add subscription", systemImage: "plus")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundColor(.white)
                  .padding(.horizontal, 14)
                  .padding(.vertical, 8)
                  .background(Capsule().fill(BrandTheme.accent))
              }
              Button {
                if let text = UIPasteboard.general.string {
                  Task { await model.take(pasted: text) }
                }
              } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundColor(BrandTheme.accent)
                  .padding(.horizontal, 14)
                  .padding(.vertical, 8)
                  .background(Capsule().fill(BrandTheme.accent.opacity(0.14)))
              }
            }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 6)
        }
      } else {
        SurfaceCard(padding: 0) {
          VStack(spacing: 0) {
            if model.connected && model.mayBeDirect {
              directRow
              Divider().padding(.leading, 46)
            }
            ForEach(Array(nodes.enumerated()), id: \.element.id) { idx, node in
              nodeRow(node)
              if idx < nodes.count - 1 {
                Divider().padding(.leading, 46)
              }
            }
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
      HStack(spacing: 12) {
        if model.switchingToNode == "" {
          ProgressView()
            .scaleEffect(0.8)
            .frame(width: 24, height: 24)
        } else {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19))
            .foregroundColor(selected ? BrandTheme.connected : Color.secondary.opacity(0.45))
            .frame(width: 24)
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
        if selected {
          MetricPill(text: NSLocalizedString("Active", comment: ""), color: BrandTheme.connected)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(model.busy)
  }

  private func nodeRow(_ node: NodeEntry) -> some View {
    let probe = model.probeResults[node.name]
    let selected = node.isActive
    return Button {
      BrandTheme.hapticTap()
      Task { await model.selectNode(node.name) }
    } label: {
      HStack(spacing: 12) {
        if model.switchingToNode == node.name {
          ProgressView()
            .scaleEffect(0.8)
            .frame(width: 24, height: 24)
        } else {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19))
            .foregroundColor(selected ? BrandTheme.connected : Color.secondary.opacity(0.45))
            .frame(width: 24)
        }

        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: node.name)
            .font(.system(size: 15, weight: selected ? .semibold : .regular))
            .foregroundColor(.primary)
            .lineLimit(1)
          HStack(spacing: 6) {
            if !node.server.isEmpty {
              Text(verbatim: node.server)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }
            if !node.transport.isEmpty {
              Text(verbatim: node.transport.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(BrandTheme.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(BrandTheme.accent.opacity(0.12)))
            }
            if !node.look.isEmpty {
              Text(verbatim: node.look.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(BrandTheme.subtleSurface))
            }
          }
        }

        Spacer(minLength: 6)

        if model.probingNodeNames.contains(node.name) {
          ProgressView()
            .scaleEffect(0.75)
            .frame(width: 24, height: 24)
        } else if let probe {
          Button {
            BrandTheme.hapticTap()
            Task { await model.probeSingleNode(node.name) }
          } label: {
            if probe.ok {
              MetricPill(text: "\(max(1, probe.rttMs)) ms", color: BrandTheme.rttColor(probe.rttMs))
            } else {
              MetricPill(text: NSLocalizedString("Timeout", comment: ""), color: BrandTheme.danger)
            }
          }
          .buttonStyle(.plain)
        } else if selected && model.connected {
          Button {
            BrandTheme.hapticTap()
            Task { await model.probeSingleNode(node.name) }
          } label: {
            MetricPill(text: NSLocalizedString("Active", comment: ""), color: BrandTheme.connected)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(selected ? BrandTheme.connected.opacity(0.05) : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(model.busy)
  }

  // MARK: - Lanes Section

  private var lanesSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Lanes")
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(.secondary)
        .padding(.leading, 4)

      SurfaceCard(padding: 0) {
        VStack(spacing: 0) {
          ForEach(Array(model.lanes.enumerated()), id: \.element.id) { idx, lane in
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
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if idx < model.lanes.count - 1 {
              Divider().padding(.leading, 14)
            }
          }
        }
      }
    }
  }

  private func warningCard(_ message: String, icon: String, color: Color) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon)
        .foregroundColor(color)
        .font(.system(size: 15))
      Text(verbatim: message)
        .font(.system(size: 13))
        .foregroundColor(color)
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(color.opacity(0.10))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(color.opacity(0.25), lineWidth: 0.6)
    )
  }

  private func toggleTunnel() {
    if isOn {
      model.disconnect()
    } else {
      Task { await model.connect() }
    }
  }

  private func choices(for lane: Lane) -> [String] {
    model.exits.contains(lane.exit) ? model.exits : model.exits + [lane.exit]
  }
}
