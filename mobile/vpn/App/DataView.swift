// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

/// Shadowrocket-inspired Data tab: Live Speed & Sparkline, Session & Cumulative
/// Traffic Statistics, Tunnel Quality, Active Connections, DNS Records, and Logs.
struct DataView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var showingResetConfirm = false

  var body: some View {
    NavigationView {
      List {
        // Section 1: Live Speed & Sparkline
        Section("Live Speed") {
          VStack(spacing: 12) {
            HStack(spacing: 12) {
              speedColumn(
                icon: "arrow.down.circle.fill",
                color: settings.accentColor,
                label: "Download",
                speed: model.connected ? BrandTheme.formatSpeed(model.speedDown) : "0 B/s"
              )
              Divider().frame(height: 32)
              speedColumn(
                icon: "arrow.up.circle.fill",
                color: BrandTheme.connecting,
                label: "Upload",
                speed: model.connected ? BrandTheme.formatSpeed(model.speedUp) : "0 B/s"
              )
            }
            TrafficSparklineView(
              down: model.speedHistoryDown,
              up: model.speedHistoryUp,
              accent: settings.accentColor
            )
            .frame(height: 54)
            if model.connected, let start = model.connectedSince {
              HStack {
                Text(verbatim: model.selectedNodeName)
                  .font(.system(size: 12))
                  .foregroundColor(.secondary)
                  .lineLimit(1)
                Spacer()
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                  Text(verbatim: BrandTheme.formatDuration(from: start, to: ctx.date))
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                }
              }
            }
          }
          .padding(.vertical, 6)
        }

        // Section 2: Traffic Statistics
        Section("Statistics") {
          statRow(label: "Session Download", value: BrandTheme.formatBytes(model.bytesDown))
          statRow(label: "Session Upload", value: BrandTheme.formatBytes(model.bytesUp))
          statRow(label: "Session Total", value: BrandTheme.formatBytes(model.bytesDown + model.bytesUp))
          statRow(label: "Total Download", value: BrandTheme.formatBytes(model.totalBytesDown))
          statRow(label: "Total Upload", value: BrandTheme.formatBytes(model.totalBytesUp))
          statRow(label: "Cumulative Total", value: BrandTheme.formatBytes(model.totalBytesDown + model.totalBytesUp))

          Button(role: .destructive) {
            showingResetConfirm = true
          } label: {
            Text("Reset Statistics")
          }
        }

        // Section 3: Tunnel Quality
        if model.connected, let tel = model.telemetry {
          Section("Tunnel Telemetry") {
            if tel.rttMs > 0 {
              statRow(label: "RTT", value: "\(tel.rttMs) ms", valueColor: BrandTheme.rttColor(tel.rttMs))
            }
            statRow(label: "Loss", value: String(format: "%.1f%%", tel.loss * 100.0))
            if tel.totalPaths > 0 {
              statRow(label: "Paths", value: "\(tel.activePaths)/\(tel.totalPaths)")
            }
            statRow(label: "Connections", value: "\(tel.connections)")
            if let score = tel.score {
              statRow(label: "Score", value: "\(score)")
            }
          }
        }

        // Section 4: Diagnostics & Logs
        Section("Diagnostics & Logs") {
          NavigationLink(destination: FlowsView()) {
            Label {
              Text("Active Connections")
            } icon: {
              Image(systemName: "arrow.left.arrow.right")
                .foregroundColor(settings.accentColor)
            }
          }

          NavigationLink(destination: DNSRecordsView()) {
            Label {
              Text("DNS Records")
            } icon: {
              Image(systemName: "globe")
                .foregroundColor(settings.accentColor)
            }
          }

          NavigationLink(destination: LogsView()) {
            HStack {
              Label {
                Text("Proxy Log")
              } icon: {
                Image(systemName: "terminal")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              if !model.log.isEmpty {
                Text(verbatim: "\(model.log.count)")
                  .foregroundColor(.secondary)
                  .monospacedDigit()
              }
            }
          }
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Data")
      .navigationBarTitleDisplayMode(.inline)
      .confirmationDialog("Reset traffic statistics?", isPresented: $showingResetConfirm, titleVisibility: .visible) {
        Button("Reset Statistics", role: .destructive) {
          model.resetTrafficStats()
          BrandTheme.hapticTap()
        }
        Button("Cancel", role: .cancel) {}
      }
    }
    .navigationViewStyle(.stack)
  }

  private func speedColumn(icon: String, color: Color, label: LocalizedStringKey, speed: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: icon)
        .font(.system(size: 20))
        .foregroundColor(color)
      VStack(alignment: .leading, spacing: 2) {
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .foregroundColor(.secondary)
        Text(verbatim: speed)
          .font(.system(size: 15, weight: .bold))
          .monospacedDigit()
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
  }

  private func statRow(label: LocalizedStringKey, value: String, valueColor: Color = .secondary) -> some View {
    HStack {
      Text(label)
      Spacer()
      Text(verbatim: value)
        .monospacedDigit()
        .foregroundColor(valueColor)
    }
  }
}

/// Live active tunnel flows viewer backed by `GET /flows` and `POST /flows/cut`.
struct FlowsView: View {
  @EnvironmentObject private var model: TunnelModel
  @State private var flows: [FlowEntry] = []
  @State private var loading = false
  @State private var searchText = ""

  private var filtered: [FlowEntry] {
    let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return flows }
    return flows.filter {
      $0.name.lowercased().contains(q)
        || $0.dest.lowercased().contains(q)
        || $0.exit.lowercased().contains(q)
    }
  }

  var body: some View {
    List {
      if !model.connected {
        Text("Start the tunnel to inspect active connections.")
          .font(.system(size: 14))
          .foregroundColor(.secondary)
      } else if loading && flows.isEmpty {
        HStack(spacing: 10) {
          ProgressView()
          Text("Loading …").foregroundColor(.secondary)
        }
      } else if filtered.isEmpty {
        Text("No active connections")
          .font(.system(size: 14))
          .foregroundColor(.secondary)
      } else {
        ForEach(filtered) { flow in
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text(verbatim: flow.name)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
              Spacer()
              Text(verbatim: flow.proto)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(BrandTheme.subtleSurface))
            }
            HStack(spacing: 8) {
              if !flow.exit.isEmpty {
                Text(verbatim: flow.exit)
                  .font(.system(size: 11))
                  .foregroundColor(.secondary)
              }
              if !flow.lane.isEmpty {
                Text(verbatim: "[\(flow.lane)]")
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundColor(.secondary)
              }
              Spacer()
              if flow.bytesDown > 0 || flow.bytesUp > 0 {
                Text(verbatim: "↓\(BrandTheme.formatBytes(flow.bytesDown)) ↑\(BrandTheme.formatBytes(flow.bytesUp))")
                  .font(.system(size: 11))
                  .monospacedDigit()
                  .foregroundColor(.secondary)
              }
            }
          }
          .padding(.vertical, 2)
          .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
              Task {
                _ = await model.cutFlow(name: flow.name)
                await reload()
              }
            } label: {
              Label("Close", systemImage: "xmark.circle")
            }
          }
        }
      }
    }
    .listStyle(.insetGrouped)
    .searchable(text: $searchText, prompt: Text("Search connections"))
    .navigationTitle("Active Connections")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .navigationBarTrailing) {
        Button {
          Task { await reload() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .disabled(!model.connected || loading)
      }
    }
    .task { await reload() }
    .refreshable { await reload() }
  }

  private func reload() async {
    guard model.connected else {
      flows = []
      return
    }
    loading = true
    flows = await model.fetchFlows()
    loading = false
  }
}

/// Live Smart DNS counters and recent query history backed by `GET /names`.
struct DNSRecordsView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var summary: DNSSummary?
  @State private var records: [DNSRecordEntry] = []
  @State private var loading = false

  var body: some View {
    List {
      if !model.connected {
        Section {
          Text("Start the tunnel to view Smart DNS records.")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        }
      } else if let summary {
        Section("Summary") {
          HStack {
            Text("Status")
            Spacer()
            Text(summary.enabled ? "On" : "Off")
              .foregroundColor(summary.enabled ? BrandTheme.connected : .secondary)
          }
          HStack {
            Text("Total Queries")
            Spacer()
            Text(verbatim: "\(summary.total)").monospacedDigit().foregroundColor(.secondary)
          }
          HStack {
            Text("Domestic")
            Spacer()
            Text(verbatim: "\(summary.domestic)").monospacedDigit().foregroundColor(.secondary)
          }
          HStack {
            Text("Foreign")
            Spacer()
            Text(verbatim: "\(summary.foreign)").monospacedDigit().foregroundColor(.secondary)
          }
          HStack {
            Text("Cached")
            Spacer()
            Text(verbatim: "\(summary.cached)").monospacedDigit().foregroundColor(.secondary)
          }
          if summary.blocked > 0 {
            HStack {
              Text("Blocked")
              Spacer()
              Text(verbatim: "\(summary.blocked)").monospacedDigit().foregroundColor(BrandTheme.danger)
            }
          }
        }

        Section("Recent Queries") {
          if records.isEmpty {
            Text("No DNS queries recorded yet.")
              .font(.system(size: 14))
              .foregroundColor(.secondary)
          } else {
            ForEach(records) { rec in
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: rec.name)
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(1)
                  if !rec.by.isEmpty {
                    Text(verbatim: rec.by)
                      .font(.system(size: 11))
                      .foregroundColor(.secondary)
                  }
                }
                Spacer()
                if !rec.verdict.isEmpty {
                  MetricPill(text: rec.verdict, color: verdictColor(rec.verdict))
                }
              }
            }
          }
        }
      } else if loading {
        Section {
          HStack(spacing: 10) {
            ProgressView()
            Text("Loading …").foregroundColor(.secondary)
          }
        }
      } else {
        Section {
          Text("No DNS telemetry available.")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("DNS Records")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .navigationBarTrailing) {
        Button {
          Task { await reload() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        .disabled(!model.connected || loading)
      }
    }
    .task { await reload() }
    .refreshable { await reload() }
  }

  private func reload() async {
    guard model.connected else {
      summary = nil
      records = []
      return
    }
    loading = true
    if let res = await model.fetchDNSStatus() {
      summary = res.0
      records = res.1
    }
    loading = false
  }

  private func verdictColor(_ verdict: String) -> Color {
    let low = verdict.lowercased()
    if low.contains("domestic") || low.contains("direct") { return BrandTheme.connected }
    if low.contains("block") { return BrandTheme.danger }
    return settings.accentColor
  }
}
