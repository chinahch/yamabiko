// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import NetworkExtension
import Yamabiko

/// A lane, as the core reports it: a name for a choice of exit.
struct Lane: Identifiable, Equatable {
  let name: String
  let exit: String  // the node it is set to
  let on: String  // the node that has its new connections; empty: closed
  let closed: Bool
  var id: String { name }
}

/// A saved subscription URL managed in the app.
struct SavedSubscription: Identifiable, Codable, Equatable {
  var id: UUID = UUID()
  var name: String
  var url: String
  var updatedAt: Date?
}

/// A node parsed from the local TOML config so nodes are visible, selectable,
/// inspectable, and editable even before the tunnel starts.
struct NodeEntry: Identifiable, Equatable {
  let name: String
  let server: String
  let host: String
  let port: String
  let transport: String
  let look: String
  let sni: String
  let password: String
  let rawURI: String
  let isActive: Bool
  var id: String { name }
}

/// Latency probe result for a node.
struct ProbeResult: Equatable {
  let ok: Bool
  let rttMs: Int64
}

/// Live telemetry for the active server session from GET /status.
struct ActiveTelemetry: Equatable {
  let rttMs: Int64
  let loss: Double
  let connections: Int
  let score: Int?
  let activePaths: Int
  let totalPaths: Int
}

/// Result from GET /route/try or GET /names/try.
struct RuleTestResult: Equatable {
  let way: String
  let by: String
  let exit: String
  let problem: String
}

/// Live tunnel flow entry from GET /flows.
struct FlowEntry: Identifiable, Equatable {
  let id: String
  let name: String
  let proto: String
  let dest: String
  let exit: String
  let lane: String
  let bytesUp: Int64
  let bytesDown: Int64
  let age: String
}

/// Summary counters from GET /names.
struct DNSSummary: Equatable {
  let enabled: Bool
  let domestic: Int
  let foreign: Int
  let blocked: Int
  let cached: Int
  let total: Int
}

/// Recent DNS query record from GET /names.
struct DNSRecordEntry: Identifiable, Equatable {
  let id: String
  let name: String
  let verdict: String
  let by: String
}

/// The VPN configuration the system keeps for this application, the
/// configuration text behind it, and what the running tunnel says of itself.
@MainActor
final class TunnelModel: ObservableObject {
  @Published var config: String = ""
  @Published private(set) var status: NEVPNStatus = .invalid
  @Published private(set) var busy = false
  @Published var problem: String?
  @Published private(set) var active = ""
  @Published private(set) var waiting = false  // for the exit's first answer
  @Published private(set) var silent = false  // the extension answers nothing it is asked
  @Published private(set) var exits: [String] = []
  @Published private(set) var linked: [String: String] = [:]
  @Published private(set) var lanes: [Lane] = []
  @Published var globalRoutingMode: String = "rules"  // "rules" | "global" | "direct"
  @Published private(set) var bytesUp: Int64 = 0
  @Published private(set) var bytesDown: Int64 = 0
  @Published private(set) var totalBytesUp: Int64 = 0
  @Published private(set) var totalBytesDown: Int64 = 0
  @Published private(set) var speedUp: Int64 = 0
  @Published private(set) var speedDown: Int64 = 0
  @Published private(set) var speedHistoryDown: [Double] = Array(repeating: 0, count: 24)
  @Published private(set) var speedHistoryUp: [Double] = Array(repeating: 0, count: 24)
  @Published private(set) var connectedSince: Date?
  @Published private(set) var telemetry: ActiveTelemetry?
  @Published private(set) var parsedNodes: [NodeEntry] = []
  @Published private(set) var probeResults: [String: ProbeResult] = [:]
  @Published private(set) var probingNodeNames: Set<String> = []
  @Published private(set) var probingNodes = false
  @Published private(set) var probedCount = 0
  @Published private(set) var probeTotalCount = 0
  @Published private(set) var switchingToNode: String?
  @Published var switchNotice: String?
  @Published private(set) var log: [String] = []
  @Published private(set) var network = Mesh(state: "none")
  @Published private(set) var things: [String: [Thing]] = [:]
  @Published var invitation: Invitation?
  @Published private(set) var subscriptions: [SavedSubscription] = []
  @Published private(set) var activeSubscriptionID: UUID?
  @Published private(set) var updatingSubscriptionID: UUID?

  /// Latency test target URL synced from AppSettings.
  var testURL: String = AppSettings.defaultTestURL

  private let subscriptionsKey = "yamabiko.subscriptions.v1"
  private let activeSubscriptionKey = "yamabiko.activeSubscriptionID.v1"
  private let totalUpKey = "yamabiko.stats.totalUp.v1"
  private let totalDownKey = "yamabiko.stats.totalDown.v1"
  private let historyCount = 24

  private var manager: NETunnelProviderManager?
  private var observer: NSObjectProtocol?
  private var watching: [Task<Void, Never>] = []
  private var heard = false
  private var asked: [String: Date] = [:]
  private var lastBytesSample: (up: Int64, down: Int64, time: Date)?
  private var lastStatsSave: Date = .distantPast
  private var directBypassActive = false

  static let cfTestURL = "http://cp.cloudflare.com/generate_204"

  var version: String { MobileVersion() }
  var connected: Bool { status == .connected }
  var changing: Bool { status == .connecting || status == .disconnecting }

  var mayBeDirect: Bool { exits.allSatisfy { $0.hasSuffix(Mesh.suffix) } }

  func exit(at machine: String) -> String? {
    if let server = linked.first(where: { $0.value == machine })?.key { return server }
    let own = machine + Mesh.suffix
    return exits.contains(own) ? own : nil
  }

  var inUse: String {
    guard active.hasSuffix(Mesh.suffix) else { return active }
    let machine = active.dropLast(Mesh.suffix.count).split(separator: ">").last ?? ""
    return exit(at: String(machine)) ?? active
  }

  var selectedNodeName: String {
    if connected { return inUse }
    if let activeNode = parsedNodes.first(where: { $0.isActive }) { return activeNode.name }
    return parsedNodes.first?.name ?? ""
  }

  var displayNodes: [NodeEntry] {
    let byName = Dictionary(parsedNodes.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    if connected && !exits.isEmpty {
      let current = inUse
      return exits.map { name in
        let meta = byName[name]
        return NodeEntry(
          name: name,
          server: meta?.server ?? "",
          host: meta?.host ?? "",
          port: meta?.port ?? "",
          transport: meta?.transport ?? "",
          look: meta?.look ?? "",
          sni: meta?.sni ?? "",
          password: meta?.password ?? "",
          rawURI: meta?.rawURI ?? "",
          isActive: name == current
        )
      }
    }
    return parsedNodes
  }

  var activeSubscription: SavedSubscription? {
    guard let id = activeSubscriptionID else { return nil }
    return subscriptions.first(where: { $0.id == id })
  }

  var configByteCount: Int {
    config.utf8.count
  }

  // MARK: - Configuration Text & Parsing

  var configFile: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("yamabiko.toml")
  }

  func save() {
    parseNodesFromConfig()
    guard let file = configFile else { return }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try config.data(using: .utf8)?.write(to: file, options: [.atomic, .completeFileProtection])
    } catch {
      problem = error.localizedDescription
    }
  }

  /// Validates arbitrary TOML text using Go core's parser and key derivation without touching the saved file.
  func validateConfig(_ text: String) async -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return NSLocalizedString("Configuration is empty.", comment: "") }
    return await Task.detached(priority: .userInitiated) { () -> String? in
      var err: NSError?
      _ = MobileDeriveKeys(text, &err)
      if let err { return err.localizedDescription }
      let tmpURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("yamabiko-validate-\(UUID().uuidString).toml")
      defer { try? FileManager.default.removeItem(at: tmpURL) }
      try? "".data(using: .utf8)?.write(to: tmpURL)
      if let ans = MobileSettings(tmpURL.path, "POST", "/config", text), ans.status >= 400 {
        return ans.body.flatMap { String(data: $0, encoding: .utf8) }?
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
      return nil
    }.value
  }

  /// Hot-applies the current `config` to the running tunnel via `POST /take`.
  @discardableResult
  func hotApplyConfig() async -> String? {
    guard connected else { return nil }
    let text = config
    let derived = await Task.detached(priority: .userInitiated) { () -> (String, String?) in
      var error: NSError?
      let keys = MobileDeriveKeys(text, &error)
      return (keys, error?.localizedDescription)
    }.value
    if let err = derived.1 {
      problem = err
      return err
    }
    if let ans = await control("POST", "/take", text) {
      let body = ans.body.trimmingCharacters(in: .whitespacesAndNewlines)
      if ans.status == 200 {
        return body.isEmpty ? NSLocalizedString("Applied", comment: "") : body
      } else {
        problem = body
        return body
      }
    }
    return NSLocalizedString("The tunnel did not answer.", comment: "")
  }

  func parseNodesFromConfig() {
    let text = config
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      parsedNodes = []
      if !directBypassActive {
        globalRoutingMode = "rules"
      }
      return
    }
    if !directBypassActive {
      let mode = (TOMLConfigHelper.getString(text: text, section: "route", key: "mode") ?? "").lowercased()
      globalRoutingMode = (mode == "global") ? "global" : "rules"
    }

    let activeName = TOMLConfigHelper.getString(text: text, section: nil, key: "active") ?? ""
    let defaultTransport = TOMLConfigHelper.getString(text: text, section: nil, key: "transport") ?? "udp"
    let defaultLook = TOMLConfigHelper.getString(text: text, section: nil, key: "look") ?? ""

    var result: [NodeEntry] = []
    let nodeURIs = TOMLConfigHelper.getStringArray(text: text, section: nil, key: "nodes")
    if !nodeURIs.isEmpty {
      for uri in nodeURIs {
        if let entry = parseNodeURI(uri, defaultTransport: defaultTransport, defaultLook: defaultLook, activeName: activeName) {
          result.append(entry)
        }
      }
    } else {
      let exitSpecs = TOMLConfigHelper.getStringArray(text: text, section: nil, key: "exits")
      if !exitSpecs.isEmpty {
        for spec in exitSpecs {
          guard let eq = spec.firstIndex(of: "=") else { continue }
          let name = spec[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
          let server = spec[spec.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty, !server.isEmpty else { continue }
          let hp = splitHostPort(server)
          result.append(
            NodeEntry(
              name: name,
              server: server,
              host: hp.host,
              port: hp.port,
              transport: defaultTransport,
              look: defaultLook,
              sni: "",
              password: "",
              rawURI: "",
              isActive: name == activeName
            ))
        }
      } else if let server = TOMLConfigHelper.getString(text: text, section: nil, key: "server"), !server.isEmpty {
        let hp = splitHostPort(server)
        result.append(
          NodeEntry(
            name: server,
            server: server,
            host: hp.host,
            port: hp.port,
            transport: defaultTransport,
            look: defaultLook,
            sni: "",
            password: "",
            rawURI: "",
            isActive: true
          ))
      }
    }

    if !result.isEmpty && !result.contains(where: { $0.isActive }) {
      let first = result[0]
      result[0] = NodeEntry(
        name: first.name,
        server: first.server,
        host: first.host,
        port: first.port,
        transport: first.transport,
        look: first.look,
        sni: first.sni,
        password: first.password,
        rawURI: first.rawURI,
        isActive: true
      )
    }
    parsedNodes = result
  }

  private func splitHostPort(_ server: String) -> (host: String, port: String) {
    if server.hasPrefix("["), let close = server.firstIndex(of: "]") {
      let host = String(server[server.index(after: server.startIndex)..<close])
      let rest = server[server.index(after: close)...]
      let port = rest.hasPrefix(":") ? String(rest.dropFirst()) : ""
      return (host, port)
    }
    if let colon = server.lastIndex(of: ":") {
      return (String(server[..<colon]), String(server[server.index(after: colon)...]))
    }
    return (server, "")
  }

  private func parseNodeURI(
    _ raw: String, defaultTransport: String, defaultLook: String, activeName: String
  ) -> NodeEntry? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var withoutFragment = trimmed
    var name = ""
    if let hash = trimmed.firstIndex(of: "#") {
      withoutFragment = String(trimmed[..<hash])
      let frag = String(trimmed[trimmed.index(after: hash)...])
      name = frag.removingPercentEncoding ?? frag
    }
    var server = ""
    var host = ""
    var port = ""
    var transport = defaultTransport
    var look = defaultLook
    var sni = ""
    var password = ""
    if let comps = URLComponents(string: withoutFragment) {
      if let h = comps.host, !h.isEmpty {
        host = h
        let displayHost = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
        if let p = comps.port {
          port = "\(p)"
          server = "\(displayHost):\(p)"
        } else {
          server = displayHost
        }
      }
      if let user = comps.user {
        password = user
      }
      if let items = comps.queryItems {
        for item in items {
          let val = item.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          if val.isEmpty { continue }
          switch item.name.lowercased() {
          case "transport": transport = val
          case "look": look = val
          case "sni", "look-name", "servername": sni = val
          case "password", "key", "psk": if password.isEmpty { password = val }
          default: break
          }
        }
      }
    } else if let range = withoutFragment.range(of: "://") {
      let rest = withoutFragment[range.upperBound...]
      let hostPort = rest.split(separator: "?", maxSplits: 1).first ?? rest
      server = String(hostPort.split(separator: "/", maxSplits: 1).first ?? hostPort)
      let hp = splitHostPort(server)
      host = hp.host
      port = hp.port
    }
    if name.isEmpty { name = server }
    guard !name.isEmpty else { return nil }
    return NodeEntry(
      name: name,
      server: server,
      host: host,
      port: port,
      transport: transport,
      look: look,
      sni: sni,
      password: password,
      rawURI: trimmed,
      isActive: !activeName.isEmpty && name == activeName
    )
  }

  // MARK: - Global Routing Mode

  /// Sets global routing mode: "rules" (Config), "global" (Proxy), or "direct" (Direct).
  func setGlobalRoutingMode(_ mode: String) async {
    let normalized = mode.lowercased()
    if normalized == "direct" {
      directBypassActive = true
      globalRoutingMode = "direct"
      if connected {
        if mayBeDirect {
          await move(to: "")
        } else {
          await disconnect()
          showSwitchNotice(NSLocalizedString("Switched to Direct (tunnel paused)", comment: ""))
        }
      }
      return
    }

    directBypassActive = false
    let targetMode = (normalized == "global") ? "global" : "rules"
    globalRoutingMode = targetMode
    if !config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      config = TOMLConfigHelper.setString(text: config, section: "route", key: "mode", value: targetMode)
      save()
      if connected {
        _ = await hotApplyConfig()
      }
    }
  }

  // MARK: - Node CRUD

  /// Adds a single node URI (`tsubasa://...`). Initializes a full config via Go core when empty.
  @discardableResult
  func addSingleNode(uri: String) async -> Bool {
    let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    problem = nil
    if config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return await makeConfig(from: trimmed)
    }
    config = TOMLConfigHelper.addNodeURI(trimmed, to: config)
    save()
    if connected {
      _ = await hotApplyConfig()
    }
    return true
  }

  func deleteNode(named name: String) {
    config = TOMLConfigHelper.removeNode(named: name, from: config)
    probeResults.removeValue(forKey: name)
    save()
  }

  func updateNode(oldName: String, newURI: String) {
    config = TOMLConfigHelper.updateNodeURI(oldName: oldName, newURI: newURI, in: config)
    if let oldProbe = probeResults.removeValue(forKey: oldName) {
      let newName = TOMLConfigHelper.nodeName(fromURI: newURI)
      probeResults[newName] = oldProbe
    }
    save()
  }

  /// Removes all nodes whose latest connectivity probe failed/timed out. Returns count removed.
  @discardableResult
  func removeTimeoutNodes() -> Int {
    let timedOut = displayNodes.map(\.name).filter { name in
      if let res = probeResults[name] { return !res.ok }
      return false
    }
    guard !timedOut.isEmpty else { return 0 }
    var updated = config
    for name in timedOut {
      updated = TOMLConfigHelper.removeNode(named: name, from: updated)
      probeResults.removeValue(forKey: name)
    }
    config = updated
    save()
    return timedOut.count
  }

  // MARK: - VPN Configuration & On-Demand

  func load() async {
    loadSubscriptions()
    loadTrafficTotals()
    if let file = configFile, let text = try? String(contentsOf: file, encoding: .utf8) {
      config = text
    }
    parseNodesFromConfig()
    do {
      let all = try await NETunnelProviderManager.loadAllFromPreferences()
      manager = all.first
      if let manager { follow(manager) }
    } catch {
      problem = error.localizedDescription
    }
    // Auto-update active subscription on app open when enabled.
    if UserDefaults.standard.bool(forKey: AppSettings.Keys.updateSubOnOpen),
      let activeSub = activeSubscription
    {
      Task { _ = await refreshSubscription(activeSub) }
    }
  }

  private func follow(_ manager: NETunnelProviderManager) {
    status = manager.connection.status
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = NotificationCenter.default.addObserver(
      forName: .NEVPNStatusDidChange, object: manager.connection, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.statusChanged() }
    }
    statusChanged()
  }

  private func statusChanged() {
    guard let manager else { return }
    let was = status
    status = manager.connection.status
    watching.forEach { $0.cancel() }
    watching = []
    if status == .connected {
      directBypassActive = false
      if connectedSince == nil {
        connectedSince = manager.connection.connectedDate ?? Date()
      }
      heard = false
      watching = [
        keepAsking { model, since in await model.refresh(since: since) },
        keepAsking { model, since in await model.readNetwork(since: since) },
      ]
      Task { [weak self] in
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        guard let self, self.connected else { return }
        self.silent = !self.heard
      }
    } else if status == .disconnected || status == .invalid {
      active = ""
      waiting = false
      silent = false
      exits = []
      linked = [:]
      lanes = []
      telemetry = nil
      speedUp = 0
      speedDown = 0
      speedHistoryDown = Array(repeating: 0, count: historyCount)
      speedHistoryUp = Array(repeating: 0, count: historyCount)
      connectedSince = nil
      lastBytesSample = nil
      network = Mesh(state: "none")
      things = [:]
      asked = [:]
      saveTrafficTotals(force: true)
      if status == .disconnected, was != .disconnected, was != .invalid { sayWhy(manager) }
    }
  }

  private func keepAsking(
    _ ask: @escaping @MainActor (TunnelModel, String) async -> String
  ) -> Task<Void, Never> {
    Task { [weak self] in
      var since = ""
      while !Task.isCancelled {
        guard let self else { return }
        since = await ask(self, since)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
      }
    }
  }

  private func sayWhy(_ manager: NETunnelProviderManager) {
    if #available(iOS 16.0, *) {
      manager.connection.fetchLastDisconnectError { [weak self] error in
        guard let error = error as NSError? else { return }
        let ended =
          error.domain == NEVPNConnectionErrorDomain
          && error.code == NEVPNConnectionError.pluginFailed.rawValue
        let text =
          ended
          ? NSLocalizedString(
            "The system ended the tunnel: most likely it took more memory than it may.", comment: "")
          : error.localizedDescription
        Task { @MainActor in
          if self?.status == .disconnected { self?.problem = text }
        }
      }
    }
  }

  private func buildOnDemandRule(interface: String) -> NEOnDemandRuleConnect {
    let rule = NEOnDemandRuleConnect()
    switch interface {
    case "wifi": rule.interfaceTypeMatch = .wiFi
    case "cellular": rule.interfaceTypeMatch = .cellular
    default: rule.interfaceTypeMatch = .any
    }
    return rule
  }

  func applyOnDemand(enabled: Bool, interface: String) async {
    guard let manager else { return }
    do {
      if enabled {
        manager.onDemandRules = [buildOnDemandRule(interface: interface)]
        manager.isOnDemandEnabled = true
      } else {
        manager.isOnDemandEnabled = false
        manager.onDemandRules = nil
      }
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()
    } catch {
      problem = error.localizedDescription
    }
  }

  func connect(onDemandEnabled: Bool? = nil, interface: String? = nil) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    problem = nil
    directBypassActive = false
    if globalRoutingMode == "direct" {
      globalRoutingMode = "rules"
      config = TOMLConfigHelper.setString(text: config, section: "route", key: "mode", value: "rules")
    }
    save()
    let text = config
    let derived = await Task.detached(priority: .userInitiated) { () -> (String, String?) in
      var error: NSError?
      let keys = MobileDeriveKeys(text, &error)
      return (keys, error?.localizedDescription)
    }.value
    if let failed = derived.1 {
      problem = failed
      return
    }
    let wantOnDemand = onDemandEnabled ?? UserDefaults.standard.bool(forKey: AppSettings.Keys.onDemandEnabled)
    let wantInterface = interface ?? (UserDefaults.standard.string(forKey: AppSettings.Keys.onDemandInterface) ?? "any")
    do {
      let manager = self.manager ?? NETunnelProviderManager()
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".tunnel"
      proto.serverAddress = "yamabiko"
      proto.providerConfiguration = [Shared.configKey: text, Shared.keysKey: derived.0]
      manager.protocolConfiguration = proto
      manager.localizedDescription = "Yamabiko"
      manager.isEnabled = true
      if wantOnDemand {
        manager.onDemandRules = [buildOnDemandRule(interface: wantInterface)]
        manager.isOnDemandEnabled = true
      } else {
        manager.isOnDemandEnabled = false
        manager.onDemandRules = nil
      }
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()
      self.manager = manager
      follow(manager)
      try manager.connection.startVPNTunnel()
    } catch {
      problem = error.localizedDescription
    }
  }

  func disconnect() async {
    guard let manager else { return }
    // Disable On Demand before stopping so iOS does not immediately auto-reconnect.
    if manager.isOnDemandEnabled {
      manager.isOnDemandEnabled = false
      do {
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
      } catch {
        // Still attempt to stop the tunnel
      }
    }
    manager.connection.stopVPNTunnel()
  }

  func resetVPNProfile() async {
    guard let manager else { return }
    do {
      manager.isOnDemandEnabled = false
      manager.connection.stopVPNTunnel()
      try await manager.removeFromPreferences()
      self.manager = nil
      status = .invalid
      showSwitchNotice(NSLocalizedString("VPN profile reset", comment: ""))
    } catch {
      problem = error.localizedDescription
    }
  }

  func clearLog() {
    log = []
  }

  // MARK: - Traffic Persistence

  private func loadTrafficTotals() {
    totalBytesUp = (UserDefaults.standard.object(forKey: totalUpKey) as? NSNumber)?.int64Value ?? 0
    totalBytesDown = (UserDefaults.standard.object(forKey: totalDownKey) as? NSNumber)?.int64Value ?? 0
  }

  private func saveTrafficTotals(force: Bool = false) {
    let now = Date()
    guard force || now.timeIntervalSince(lastStatsSave) >= 5 else { return }
    lastStatsSave = now
    UserDefaults.standard.set(totalBytesUp, forKey: totalUpKey)
    UserDefaults.standard.set(totalBytesDown, forKey: totalDownKey)
  }

  func resetTrafficStats() {
    totalBytesUp = 0
    totalBytesDown = 0
    bytesUp = 0
    bytesDown = 0
    saveTrafficTotals(force: true)
  }

  // MARK: - Node Selection & Latency Probing

  func selectNode(_ name: String) async {
    if connected {
      await move(to: name)
      return
    }
    guard !busy else { return }
    busy = true
    defer { busy = false }
    problem = nil
    save()
    guard let file = configFile else { return }
    let path = file.path
    let target = "/switch?exit=" + escaped(name)
    let answer = await Task.detached(priority: .userInitiated) { () -> (Int, String)? in
      guard let ans = MobileSettings(path, "POST", target, "") else { return nil }
      let body = ans.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
      return (Int(ans.status), body)
    }.value
    if let answer, answer.0 == 200 || answer.0 == 202,
      let updated = try? String(contentsOf: file, encoding: .utf8)
    {
      config = updated
      parseNodesFromConfig()
    } else {
      config = TOMLConfigHelper.setString(text: config, section: nil, key: "active", value: name)
      save()
    }
  }

  private func resolvedActiveTestURL() -> URL? {
    let raw = testURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let chosen = raw.isEmpty ? Self.cfTestURL : raw
    guard var comps = URLComponents(string: chosen), let host = comps.host, !host.isEmpty else {
      return URL(string: Self.cfTestURL)
    }
    // Satisfy iOS ATS for non-exempt plain HTTP hosts when probing via URLSession.
    if comps.scheme?.lowercased() == "http" && host.lowercased() != "cp.cloudflare.com" {
      comps.scheme = "https"
    }
    return comps.url ?? URL(string: Self.cfTestURL)
  }

  func probeSingleNode(_ name: String) async {
    let trimmed = config.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !trimmed.isEmpty, !probingNodeNames.contains(name) else { return }
    probingNodeNames.insert(name)
    defer { probingNodeNames.remove(name) }

    if connected && !inUse.isEmpty && name == inUse {
      guard let url = resolvedActiveTestURL() else {
        probeResults[name] = ProbeResult(ok: false, rttMs: 0)
        return
      }
      let cfg = URLSessionConfiguration.ephemeral
      cfg.timeoutIntervalForRequest = 5
      cfg.timeoutIntervalForResource = 10
      cfg.httpMaximumConnectionsPerHost = 1
      cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
      let session = URLSession(configuration: cfg)
      defer { session.invalidateAndCancel() }
      var req1 = URLRequest(url: url)
      req1.httpMethod = "GET"
      req1.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
      req1.setValue("keep-alive", forHTTPHeaderField: "Connection")
      var req2 = URLRequest(url: url)
      req2.httpMethod = "GET"
      req2.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
      req2.setValue("keep-alive", forHTTPHeaderField: "Connection")
      do {
        let (_, response1) = try await session.data(for: req1)
        let code1 = (response1 as? HTTPURLResponse)?.statusCode ?? 0
        guard code1 >= 200 && code1 < 400 else {
          probeResults[name] = ProbeResult(ok: false, rttMs: 0)
          return
        }
        let t0 = Date()
        let (_, response2) = try await session.data(for: req2)
        let code2 = (response2 as? HTTPURLResponse)?.statusCode ?? 0
        if code2 >= 200 && code2 < 400 {
          let ms = max(Int64(1), Int64((Date().timeIntervalSince(t0) * 1000.0).rounded()))
          probeResults[name] = ProbeResult(ok: true, rttMs: ms)
        } else {
          probeResults[name] = ProbeResult(ok: false, rttMs: 0)
        }
      } catch {
        probeResults[name] = ProbeResult(ok: false, rttMs: 0)
      }
      return
    }

    let configText = config
    let rawTarget = testURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let targetURL = rawTarget.isEmpty ? Self.cfTestURL : rawTarget
    let rawJSON = await Task.detached(priority: .userInitiated) { () -> String in
      MobileProbeNodeURL(configText, name, targetURL)
    }.value
    guard let data = rawJSON.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      probeResults[name] = ProbeResult(ok: false, rttMs: 0)
      return
    }
    let ok = obj["ok"] as? Bool ?? false
    let rtt = (obj["rtt_ms"] as? NSNumber)?.int64Value ?? 0
    probeResults[name] = ProbeResult(ok: ok, rttMs: rtt)
  }

  func probeAllNodes() async {
    guard !probingNodes else { return }
    let names = displayNodes.map(\.name)
    let configText = config
    guard !names.isEmpty, !configText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return
    }
    probingNodes = true
    probedCount = 0
    probeTotalCount = names.count
    defer { probingNodes = false }

    let activeName = (connected && !inUse.isEmpty && names.contains(inUse)) ? inUse : nil
    if let activeName {
      await probeSingleNode(activeName)
      probedCount += 1
    }

    let remaining = activeName == nil ? names : names.filter { $0 != activeName }
    guard !remaining.isEmpty else { return }

    await Task.detached(priority: .userInitiated) {
      var err: NSError?
      _ = MobileDeriveKeys(configText, &err)
    }.value

    let maxConcurrent = 3
    var nextIndex = 0
    await withTaskGroup(of: Void.self) { group in
      while nextIndex < min(maxConcurrent, remaining.count) {
        let name = remaining[nextIndex]
        nextIndex += 1
        group.addTask {
          await self.probeSingleNode(name)
        }
      }
      while await group.next() != nil {
        probedCount += 1
        if nextIndex < remaining.count {
          let name = remaining[nextIndex]
          nextIndex += 1
          group.addTask {
            await self.probeSingleNode(name)
          }
        }
      }
    }
  }

  // MARK: - Live Diagnostics (Rule Test / Flows / DNS)

  func testRule(host: String) async -> RuleTestResult? {
    let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, connected else { return nil }
    if let ans = await control("GET", "/route/try?host=" + escaped(trimmed)),
      ans.status == 200,
      let data = ans.body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      return RuleTestResult(
        way: json["way"] as? String ?? "",
        by: json["by"] as? String ?? "",
        exit: json["exit"] as? String ?? "",
        problem: json["problem"] as? String ?? ""
      )
    }
    if let ans = await control("GET", "/names/try?name=" + escaped(trimmed)),
      ans.status == 200,
      let data = ans.body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      return RuleTestResult(
        way: json["verdict"] as? String ?? "",
        by: json["by"] as? String ?? "",
        exit: "",
        problem: ""
      )
    }
    return nil
  }

  func fetchFlows() async -> [FlowEntry] {
    guard connected,
      let ans = await control("GET", "/flows"),
      ans.status == 200,
      let data = ans.body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let rows = json["flows"] as? [[String: Any]]
    else { return [] }
    return rows.enumerated().map { idx, row in
      let name = row["name"] as? String ?? (row["host"] as? String ?? "")
      let dest = row["dest"] as? String ?? (row["addr"] as? String ?? "")
      let proto = row["proto"] as? String ?? "TCP"
      let exitName = row["exit"] as? String ?? (row["way"] as? String ?? "")
      let lane = row["lane"] as? String ?? ""
      let up = (row["bytes_up"] as? NSNumber)?.int64Value ?? ((row["up"] as? NSNumber)?.int64Value ?? 0)
      let down = (row["bytes_down"] as? NSNumber)?.int64Value ?? ((row["down"] as? NSNumber)?.int64Value ?? 0)
      let age = row["age"] as? String ?? ""
      return FlowEntry(
        id: "\(idx)-\(name)-\(dest)-\(proto)",
        name: name.isEmpty ? dest : name,
        proto: proto.uppercased(),
        dest: dest,
        exit: exitName,
        lane: lane,
        bytesUp: up,
        bytesDown: down,
        age: age
      )
    }
  }

  @discardableResult
  func cutFlow(name: String) async -> Int {
    guard connected,
      let ans = await control("POST", "/flows/cut?name=" + escaped(name)),
      ans.status == 200,
      let data = ans.body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return 0 }
    return (json["closed"] as? NSNumber)?.intValue ?? 0
  }

  func fetchDNSStatus() async -> (DNSSummary, [DNSRecordEntry])? {
    guard connected,
      let ans = await control("GET", "/names"),
      ans.status == 200,
      let data = ans.body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    let enabled = json["enabled"] as? Bool ?? false
    let stats = json["stats"] as? [String: Any] ?? [:]
    let summary = DNSSummary(
      enabled: enabled,
      domestic: (stats["domestic"] as? NSNumber)?.intValue ?? 0,
      foreign: (stats["foreign"] as? NSNumber)?.intValue ?? 0,
      blocked: (stats["blocked"] as? NSNumber)?.intValue ?? 0,
      cached: (stats["cached"] as? NSNumber)?.intValue ?? 0,
      total: (stats["queries"] as? NSNumber)?.intValue ?? ((stats["total"] as? NSNumber)?.intValue ?? 0)
    )
    let rawRecent = json["recent"] as? [[String: Any]] ?? []
    let records = rawRecent.enumerated().map { idx, row in
      DNSRecordEntry(
        id: "\(idx)-\(row["name"] as? String ?? "")",
        name: row["name"] as? String ?? "",
        verdict: row["verdict"] as? String ?? "",
        by: row["by"] as? String ?? ""
      )
    }
    return (summary, records)
  }

  func diagnosticsReport() -> String {
    var lines: [String] = []
    lines.append("Yamabiko iOS Diagnostics")
    lines.append("Core: \(version)")
    lines.append("Status: \(status.rawValue) (connected=\(connected))")
    lines.append("Active Node: \(selectedNodeName)")
    lines.append("Global Routing: \(globalRoutingMode)")
    lines.append("Nodes: \(displayNodes.count)")
    lines.append("Subscriptions: \(subscriptions.count)")
    lines.append("Session Traffic: ↓ \(BrandTheme.formatBytes(bytesDown)) / ↑ \(BrandTheme.formatBytes(bytesUp))")
    lines.append("Total Traffic: ↓ \(BrandTheme.formatBytes(totalBytesDown)) / ↑ \(BrandTheme.formatBytes(totalBytesUp))")
    if let tel = telemetry {
      lines.append("Telemetry: RTT=\(tel.rttMs)ms loss=\(String(format: "%.2f%%", tel.loss * 100)) paths=\(tel.activePaths)/\(tel.totalPaths) conns=\(tel.connections)")
    }
    if let problem {
      lines.append("Last Problem: \(problem)")
    }
    lines.append("--- Recent Logs ---")
    lines.append(contentsOf: log.suffix(40))
    return lines.joined(separator: "\n")
  }

  // MARK: - Subscriptions

  private func loadSubscriptions() {
    if let data = UserDefaults.standard.data(forKey: subscriptionsKey),
      let list = try? JSONDecoder().decode([SavedSubscription].self, from: data)
    {
      subscriptions = list
    }
    if let raw = UserDefaults.standard.string(forKey: activeSubscriptionKey),
      let id = UUID(uuidString: raw),
      subscriptions.contains(where: { $0.id == id })
    {
      activeSubscriptionID = id
    } else {
      activeSubscriptionID = nil
    }
  }

  private func saveSubscriptions() {
    if let data = try? JSONEncoder().encode(subscriptions) {
      UserDefaults.standard.set(data, forKey: subscriptionsKey)
    }
    if let id = activeSubscriptionID {
      UserDefaults.standard.set(id.uuidString, forKey: activeSubscriptionKey)
    } else {
      UserDefaults.standard.removeObject(forKey: activeSubscriptionKey)
    }
  }

  private func defaultSubscriptionName(for urlString: String) -> String {
    if let host = URL(string: urlString)?.host, !host.isEmpty {
      return host
    }
    return urlString
  }

  func addSubscription(name: String, url: String) async -> Bool {
    let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    problem = nil
    guard trimmedURL.hasPrefix("https://") || trimmedURL.hasPrefix("http://"),
      URL(string: trimmedURL) != nil
    else {
      problem = NSLocalizedString("Enter a valid http:// or https:// subscription URL.", comment: "")
      return false
    }
    if let existing = subscriptions.first(where: { $0.url == trimmedURL }) {
      var updated = existing
      if !trimmedName.isEmpty { updated.name = trimmedName }
      if let idx = subscriptions.firstIndex(where: { $0.id == existing.id }) {
        subscriptions[idx] = updated
        saveSubscriptions()
      }
      return await refreshSubscription(updated)
    }
    let sub = SavedSubscription(
      name: trimmedName.isEmpty ? defaultSubscriptionName(for: trimmedURL) : trimmedName,
      url: trimmedURL,
      updatedAt: nil
    )
    updatingSubscriptionID = sub.id
    defer { updatingSubscriptionID = nil }
    guard await makeConfig(from: trimmedURL) else { return false }
    var saved = sub
    saved.updatedAt = Date()
    subscriptions.append(saved)
    activeSubscriptionID = saved.id
    saveSubscriptions()
    return true
  }

  @discardableResult
  func refreshSubscription(_ sub: SavedSubscription) async -> Bool {
    problem = nil
    updatingSubscriptionID = sub.id
    defer { updatingSubscriptionID = nil }
    guard await makeConfig(from: sub.url) else { return false }
    if let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) {
      subscriptions[idx].updatedAt = Date()
    } else {
      var added = sub
      added.updatedAt = Date()
      subscriptions.append(added)
    }
    activeSubscriptionID = sub.id
    saveSubscriptions()
    return true
  }

  func deleteSubscription(_ sub: SavedSubscription) {
    subscriptions.removeAll { $0.id == sub.id }
    if activeSubscriptionID == sub.id {
      activeSubscriptionID = nil
      config = ""
      probeResults = [:]
      save()
      if status == .connected || status == .connecting || status == .reasserting {
        Task { await disconnect() }
      }
    }
    saveSubscriptions()
  }

  func take(pasted: String) async {
    let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
    problem = nil
    if text.isEmpty { return }
    if Invitation.isOne(text) {
      invitation = Invitation(line: text)
    } else if text.hasPrefix("https://") || text.hasPrefix("http://") {
      _ = await addSubscription(name: "", url: text)
    } else if text.hasPrefix("tsubasa://") {
      _ = await addSingleNode(uri: text)
    } else {
      activeSubscriptionID = nil
      saveSubscriptions()
      config = text
      save()
    }
  }

  private func makeConfig(from pasted: String) async -> Bool {
    let home = Locale.current.regionCode ?? ""
    let made = await Task.detached(priority: .userInitiated) { () -> (String, String?) in
      var error: NSError?
      let text = MobileFirstConfig(pasted, home, &error)
      return (text, error?.localizedDescription)
    }.value
    if let failed = made.1 {
      problem = failed
      return false
    }
    config = made.0
    save()
    return true
  }

  // MARK: - Mesh Network

  func join(_ line: String, as name: String) async -> Bool {
    problem = nil
    if config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      guard await makeConfig(from: "") else { return false }
    }
    if !connected {
      await connect()
      guard await isUp() else {
        if problem == nil { problem = String(localized: "The tunnel did not start.") }
        return false
      }
    }
    return await tell("/mesh/join", ["line": line, "name": name])
  }

  func leave() async {
    _ = await tell("/mesh/leave", [:])
  }

  func drop(share id: String) async {
    _ = await tell("/mesh/leave", ["shared": id])
  }

  private func tell(_ target: String, _ ask: [String: String]) async -> Bool {
    problem = nil
    guard let data = try? JSONEncoder().encode(ask),
      let answer = await control("POST", target, String(decoding: data, as: UTF8.self))
    else {
      problem = String(localized: "The tunnel did not answer.")
      return false
    }
    guard answer.status == 200 else {
      problem = answer.body.trimmingCharacters(in: .whitespacesAndNewlines)
      return false
    }
    _ = await readNetwork()
    return true
  }

  private func isUp() async -> Bool {
    for _ in 0..<150 {
      if connected { return true }
      if problem != nil { return false }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return false
  }

  private func readNetwork(since: String = "") async -> String {
    let target = since.isEmpty ? "/mesh" : "/mesh?since=" + escaped(since)
    guard let answer = await control("GET", target), answer.status == 200,
      let read = try? JSONDecoder().decode(Mesh.self, from: Data(answer.body.utf8))
    else { return "" }
    network = read
    for name in read.reached where Date().timeIntervalSince(asked[name] ?? .distantPast) > 60 {
      asked[name] = Date()
      Task { await readThings(of: name) }
    }
    return read.since ?? ""
  }

  private func readThings(of name: String) async {
    guard let answer = await control("GET", "/at/" + escaped(name) + "/things"),
      answer.status == 200,
      let read = try? JSONDecoder().decode(Things.self, from: Data(answer.body.utf8))
    else {
      asked[name] = nil
      return
    }
    things[name] = read.things ?? []
  }

  // MARK: - Asking the Tunnel

  private func send(_ request: TunnelRequest) async -> Data? {
    guard let session = manager?.connection as? NETunnelProviderSession,
      let data = try? JSONEncoder().encode(request)
    else { return nil }
    return await withCheckedContinuation { continuation in
      do {
        try session.sendProviderMessage(data) { continuation.resume(returning: $0) }
      } catch {
        continuation.resume(returning: nil)
      }
    }
  }

  private func control(_ method: String, _ target: String, _ body: String = "") async
    -> TunnelAnswer?
  {
    guard
      let data = await send(
        TunnelRequest(op: "control", method: method, target: target, body: body))
    else { return nil }
    return try? JSONDecoder().decode(TunnelAnswer.self, from: data)
  }

  @discardableResult
  func refresh(since: String = "") async -> String {
    var mark = ""
    let target = since.isEmpty ? "/status" : "/status?since=\(since)"
    if let answer = await control("GET", target), answer.status == 200 {
      mark = take(status: answer.body)
    }
    if let data = await send(TunnelRequest(op: "logs")),
      let text = String(data: data, encoding: .utf8), !text.isEmpty
    {
      log.append(contentsOf: text.split(separator: "\n").map(String.init))
      if log.count > 400 { log.removeFirst(log.count - 400) }
    }
    return mark
  }

  @discardableResult
  private func take(status body: String) -> String {
    guard let data = body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return "" }
    active = json["active"] as? String ?? ""
    waiting = json["waiting"] != nil
    exits = json["exits"] as? [String] ?? []
    linked = json["machines"] as? [String: String] ?? [:]
    if let mode = json["mode"] as? String, !directBypassActive {
      globalRoutingMode = (mode.lowercased() == "global") ? "global" : "rules"
    }
    heard = true
    silent = false
    let stats = json["stats"] as? [String: Any] ?? [:]
    let newUp = (stats["bytes_up"] as? NSNumber)?.int64Value ?? 0
    let newDown = (stats["bytes_down"] as? NSNumber)?.int64Value ?? 0
    let now = Date()
    if let last = lastBytesSample {
      let dt = now.timeIntervalSince(last.time)
      if dt >= 0.4 {
        let dUp = max(0, newUp - last.up)
        let dDown = max(0, newDown - last.down)
        speedUp = Int64(Double(dUp) / dt)
        speedDown = Int64(Double(dDown) / dt)
        totalBytesUp += dUp
        totalBytesDown += dDown
        saveTrafficTotals()
        speedHistoryDown.append(Double(speedDown))
        if speedHistoryDown.count > historyCount { speedHistoryDown.removeFirst() }
        speedHistoryUp.append(Double(speedUp))
        if speedHistoryUp.count > historyCount { speedHistoryUp.removeFirst() }
        lastBytesSample = (up: newUp, down: newDown, time: now)
      }
    } else {
      lastBytesSample = (up: newUp, down: newDown, time: now)
    }
    bytesUp = newUp
    bytesDown = newDown

    if let servers = json["servers"] as? [[String: Any]], !servers.isEmpty {
      let match =
        servers.first(where: { ($0["in_use"] as? Bool) == true })
        ?? servers.first(where: { ($0["name"] as? String) == active })
        ?? servers.first
      if let s = match {
        let rtt = (s["rtt_ms"] as? NSNumber)?.int64Value ?? 0
        let loss = (s["loss"] as? NSNumber)?.doubleValue ?? 0
        let conns = (s["connections"] as? NSNumber)?.intValue ?? 0
        let score = (s["score"] as? NSNumber)?.intValue
        let paths = s["paths"] as? [[String: Any]] ?? []
        let activePaths = paths.filter {
          ($0["active"] as? Bool) == true && ($0["dead"] as? Bool) != true
        }.count
        telemetry = ActiveTelemetry(
          rttMs: rtt,
          loss: loss,
          connections: conns,
          score: score,
          activePaths: activePaths,
          totalPaths: paths.count
        )
      }
    } else if let paths = json["paths"] as? [[String: Any]], !paths.isEmpty {
      let activePaths = paths.filter {
        ($0["active"] as? Bool) == true && ($0["dead"] as? Bool) != true
      }.count
      let rtts: [Int64] = paths.compactMap { path in
        guard let num = path["rtt_ms"] as? NSNumber else { return nil }
        let v = num.int64Value
        return v > 0 ? v : nil
      }
      let bestRTT: Int64 = rtts.min() ?? 0
      let losses: [Double] = paths.compactMap { path in
        (path["loss"] as? NSNumber)?.doubleValue
      }
      let loss: Double = losses.first ?? 0
      telemetry = ActiveTelemetry(
        rttMs: bestRTT,
        loss: loss,
        connections: 0,
        score: (json["score"] as? NSNumber)?.intValue,
        activePaths: activePaths,
        totalPaths: paths.count
      )
    }

    lanes = (json["lanes"] as? [[String: Any]] ?? []).map {
      Lane(
        name: $0["name"] as? String ?? "", exit: $0["exit"] as? String ?? "",
        on: $0["on"] as? String ?? "", closed: $0["closed"] as? Bool ?? false)
    }
    return json["since"] as? String ?? ""
  }

  func move(to exit: String, lane: String? = nil) async {
    guard !busy else { return }
    busy = true
    problem = nil
    if lane == nil {
      switchingToNode = exit
    }
    defer {
      busy = false
      switchingToNode = nil
    }
    var target = "/switch?exit=" + escaped(exit)
    if let lane {
      target += "&lane=" + escaped(lane)
    } else {
      target += "&cut=1"
    }
    guard let answer = await control("POST", target) else {
      let msg = String(localized: "The tunnel did not answer.")
      problem = msg
      showSwitchNotice(msg)
      return
    }
    if answer.status == 200 {
      take(status: answer.body)
      if lane == nil && !exit.isEmpty {
        config = TOMLConfigHelper.setString(text: config, section: nil, key: "active", value: exit)
        save()
      }
      if lane == nil {
        let display = exit.isEmpty ? NSLocalizedString("Direct", comment: "") : exit
        showSwitchNotice(String(format: NSLocalizedString("Switched to %@", comment: ""), display))
      }
    } else {
      let msg = answer.body.trimmingCharacters(in: .whitespacesAndNewlines)
      problem = msg
      showSwitchNotice(msg)
    }
  }

  func showSwitchNotice(_ message: String) {
    switchNotice = message
    Task {
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      if switchNotice == message { switchNotice = nil }
    }
  }

  private func escaped(_ text: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=+#?")
    return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
  }
}
