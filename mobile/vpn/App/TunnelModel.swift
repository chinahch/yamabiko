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

/// A node parsed from the local TOML config so nodes are visible and selectable
/// even before the tunnel starts.
struct NodeEntry: Identifiable, Equatable {
  let name: String
  let server: String
  let transport: String
  let look: String
  let isActive: Bool
  var id: String { name }
}

/// Latency probe result for a node from GET /nodes.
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

/// The VPN configuration the system keeps for this application, the
/// configuration text behind it, and what the running tunnel says of itself.
/// The tunnel runs in the extension's process: it is asked through provider
/// messages, which reach nobody but this application's own extension.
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
  // Those of the configuration that are machines of the network, and their names there.
  @Published private(set) var linked: [String: String] = [:]
  @Published private(set) var lanes: [Lane] = []
  @Published private(set) var bytesUp: Int64 = 0
  @Published private(set) var bytesDown: Int64 = 0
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
  @Published private(set) var switchingToNode: String?
  @Published var switchNotice: String?
  @Published private(set) var log: [String] = []
  @Published private(set) var network = Mesh(state: "none")
  @Published private(set) var things: [String: [Thing]] = [:]  // by the machine's name
  @Published var invitation: Invitation?  // what is asked about: a line that was opened, or none yet
  @Published private(set) var subscriptions: [SavedSubscription] = []
  @Published private(set) var activeSubscriptionID: UUID?
  @Published private(set) var updatingSubscriptionID: UUID?

  private let subscriptionsKey = "yamabiko.subscriptions.v1"
  private let activeSubscriptionKey = "yamabiko.activeSubscriptionID.v1"
  private let historyCount = 24

  private var manager: NETunnelProviderManager?
  private var observer: NSObjectProtocol?
  private var watching: [Task<Void, Never>] = []
  private var heard = false  // the extension has answered since it was connected
  private var asked: [String: Date] = [:]  // when each machine was asked what there is on it
  private var lastBytesSample: (up: Int64, down: Int64, time: Date)?

  var version: String { MobileVersion() }
  var connected: Bool { status == .connected }
  var changing: Bool { status == .connecting || status == .disconnecting }

  /// Every exit there is is a machine of the network, or there is none: the phone
  /// may go out by no exit, and is as its system has it then.
  var mayBeDirect: Bool { exits.allSatisfy { $0.hasSuffix(Mesh.suffix) } }

  /// The exit that a machine of the network is: the server of the configuration
  /// whose link goes to it, or itself. nil: it is none.
  func exit(at machine: String) -> String? {
    if let server = linked.first(where: { $0.value == machine })?.key { return server }
    let own = machine + Mesh.suffix
    return exits.contains(own) ? own : nil
  }

  /// The one of the exits that is in use, whichever way it is reached.
  var inUse: String {
    guard active.hasSuffix(Mesh.suffix) else { return active }
    let machine = active.dropLast(Mesh.suffix.count).split(separator: ">").last ?? ""
    return exit(at: String(machine)) ?? active
  }

  /// The currently selected node name whether connected or disconnected.
  var selectedNodeName: String {
    if connected { return inUse }
    if let activeNode = parsedNodes.first(where: { $0.isActive }) { return activeNode.name }
    return parsedNodes.first?.name ?? ""
  }

  /// Combined node list for display on the Home screen.
  var displayNodes: [NodeEntry] {
    let byName = Dictionary(parsedNodes.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    if connected && !exits.isEmpty {
      let current = inUse
      return exits.map { name in
        let meta = byName[name]
        return NodeEntry(
          name: name,
          server: meta?.server ?? "",
          transport: meta?.transport ?? "",
          look: meta?.look ?? "",
          isActive: name == current
        )
      }
    }
    return parsedNodes
  }

  // MARK: the configuration text

  private var configFile: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("yamabiko.toml")
  }

  /// Keeps the configuration text for the next launch, in a file only this
  /// application can read, and not while the phone is locked.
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

  /// Lightweight parser for yamabiko TOML formats (`nodes = [...]`, `exits = [...]`,
  /// or single `server = "..."`) so the app can render selectable nodes offline.
  func parseNodesFromConfig() {
    let text = config
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      parsedNodes = []
      return
    }
    let activeName = extractTOMLString(from: text, key: "active") ?? ""
    let defaultTransport = extractTOMLString(from: text, key: "transport") ?? "udp"
    let defaultLook = extractTOMLString(from: text, key: "look") ?? ""

    var result: [NodeEntry] = []
    let nodeURIs = extractTOMLStringArray(from: text, key: "nodes")
    if !nodeURIs.isEmpty {
      for uri in nodeURIs {
        if let entry = parseNodeURI(uri, defaultTransport: defaultTransport, defaultLook: defaultLook, activeName: activeName) {
          result.append(entry)
        }
      }
    } else {
      let exitSpecs = extractTOMLStringArray(from: text, key: "exits")
      if !exitSpecs.isEmpty {
        for spec in exitSpecs {
          guard let eq = spec.firstIndex(of: "=") else { continue }
          let name = spec[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
          let server = spec[spec.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty, !server.isEmpty else { continue }
          result.append(
            NodeEntry(
              name: name,
              server: server,
              transport: defaultTransport,
              look: defaultLook,
              isActive: name == activeName
            ))
        }
      } else if let server = extractTOMLString(from: text, key: "server"), !server.isEmpty {
        result.append(
          NodeEntry(
            name: server,
            server: server,
            transport: defaultTransport,
            look: defaultLook,
            isActive: true
          ))
      }
    }

    if !result.isEmpty && !result.contains(where: { $0.isActive }) {
      let first = result[0]
      result[0] = NodeEntry(
        name: first.name,
        server: first.server,
        transport: first.transport,
        look: first.look,
        isActive: true
      )
    }
    parsedNodes = result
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
    var transport = defaultTransport
    var look = defaultLook
    if let comps = URLComponents(string: withoutFragment) {
      if let host = comps.host, !host.isEmpty {
        let displayHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        server = comps.port.map { "\(displayHost):\($0)" } ?? displayHost
      }
      if let items = comps.queryItems {
        for item in items {
          let val = item.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          if val.isEmpty { continue }
          switch item.name.lowercased() {
          case "transport": transport = val
          case "look": look = val
          default: break
          }
        }
      }
    } else if let range = withoutFragment.range(of: "://") {
      let rest = withoutFragment[range.upperBound...]
      let hostPort = rest.split(separator: "?", maxSplits: 1).first ?? rest
      server = String(hostPort.split(separator: "/", maxSplits: 1).first ?? hostPort)
    }
    if name.isEmpty { name = server }
    guard !name.isEmpty else { return nil }
    return NodeEntry(
      name: name,
      server: server,
      transport: transport,
      look: look,
      isActive: !activeName.isEmpty && name == activeName
    )
  }

  private func extractTOMLString(from text: String, key: String) -> String? {
    var inSection = false
    for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("[") && !line.hasPrefix("[[") {
        inSection = true
        continue
      }
      if line.hasPrefix("[[") {
        inSection = true
        continue
      }
      if inSection || line.isEmpty || line.hasPrefix("#") { continue }
      guard let eq = line.firstIndex(of: "=") else { continue }
      let k = line[..<eq].trimmingCharacters(in: .whitespaces)
      guard k == key else { continue }
      let rhs = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
      return unquoteTOML(rhs)
    }
    return nil
  }

  private func extractTOMLStringArray(from text: String, key: String) -> [String] {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var inSection = false
    var collecting = false
    var buffer = ""
    for rawLine in lines {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      if !collecting {
        if trimmed.hasPrefix("[") {
          inSection = true
          continue
        }
        if inSection || trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
        guard let eq = trimmed.firstIndex(of: "=") else { continue }
        let k = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
        guard k == key else { continue }
        let rhs = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        guard rhs.hasPrefix("[") else { continue }
        buffer = rhs
        if rhs.contains("]") {
          break
        }
        collecting = true
      } else {
        buffer.append("\n")
        buffer.append(trimmed)
        if trimmed.contains("]") {
          break
        }
      }
    }
    guard let start = buffer.firstIndex(of: "["),
      let end = buffer.lastIndex(of: "]"),
      start < end
    else { return [] }
    let inner = buffer[buffer.index(after: start)..<end]
    var items: [String] = []
    var current = ""
    var quote: Character?
    var escape = false
    for ch in inner {
      if let q = quote {
        if escape {
          current.append(ch)
          escape = false
        } else if ch == "\\" && q == "\"" {
          escape = true
        } else if ch == q {
          items.append(current)
          current = ""
          quote = nil
        } else {
          current.append(ch)
        }
      } else {
        if ch == "\"" || ch == "'" {
          quote = ch
          current = ""
        } else if ch == "#" {
          // wait for newline comment end
          continue
        }
      }
    }
    return items
  }

  private func unquoteTOML(_ raw: String) -> String {
    if raw.hasPrefix("\"") {
      var out = ""
      var escape = false
      for ch in raw.dropFirst() {
        if escape {
          out.append(ch)
          escape = false
        } else if ch == "\\" {
          escape = true
        } else if ch == "\"" {
          break
        } else {
          out.append(ch)
        }
      }
      return out
    }
    if raw.hasPrefix("'") {
      if let end = raw.dropFirst().firstIndex(of: "'") {
        return String(raw[raw.index(after: raw.startIndex)..<end])
      }
    }
    return raw.split(separator: "#", maxSplits: 1).first.map {
      $0.trimmingCharacters(in: .whitespaces)
    } ?? raw
  }

  private func updateActiveInTOML(_ text: String, to name: String) -> String {
    let escapedName = name.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    let lineToWrite = "active = \"\(escapedName)\""
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var inSection = false
    for i in lines.indices {
      let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("[") {
        inSection = true
      }
      if !inSection, let eq = trimmed.firstIndex(of: "=") {
        let k = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
        if k == "active" {
          lines[i] = lineToWrite
          return lines.joined(separator: "\n")
        }
      }
    }
    return lineToWrite + "\n" + text
  }

  // MARK: the VPN configuration

  /// Reads what was kept, and the VPN configuration if the system has one.
  func load() async {
    loadSubscriptions()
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
      if connectedSince == nil {
        connectedSince = manager.connection.connectedDate ?? Date()
      }
      heard = false
      // Each question says which answer it has, and is answered once there is
      // another: nothing is asked while nothing changes.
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
      if status == .disconnected, was != .disconnected, was != .invalid { sayWhy(manager) }
    }
  }

  /// Asks again and again, each time with the mark of the last answer.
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

  /// Shows why the tunnel ended, or did not start, where a reason was given: by
  /// the extension or, for one that it ended itself, by the system. There is none
  /// where the person turned it off. (Asked of a configuration the system has not
  /// got yet, status .invalid, the system's call brings the application down.)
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
          if self?.status == .disconnected { self?.problem = text }  // and not on again since
        }
      }
    }
  }

  /// Turns the tunnel on with the configuration as it stands. The keys of its
  /// passwords are derived here: a derivation takes 64 MiB, which this
  /// process has and the extension has not. The system asks the person, the
  /// first time, whether this application may add a VPN configuration.
  func connect() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    problem = nil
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
    do {
      let manager = self.manager ?? NETunnelProviderManager()
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".tunnel"
      proto.serverAddress = "yamabiko"  // shown in Settings; the servers are in the configuration
      proto.providerConfiguration = [Shared.configKey: text, Shared.keysKey: derived.0]
      manager.protocolConfiguration = proto
      manager.localizedDescription = "Yamabiko"
      manager.isEnabled = true
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()  // the system's copy is the one that can be started
      self.manager = manager
      follow(manager)
      try manager.connection.startVPNTunnel()
    } catch {
      problem = error.localizedDescription
    }
  }

  func disconnect() {
    manager?.connection.stopVPNTunnel()
  }

  func clearLog() {
    log = []
  }

  // MARK: node selection & latency probing

  /// Selects a node both while connected (seamless switch) and while disconnected
  /// (persisted to config for the next start).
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
      config = updateActiveInTOML(config, to: name)
      save()
    }
  }

  static let cfTestURL = "http://cp.cloudflare.com/generate_204"
  static let cfTestHTTPSURL = "https://cp.cloudflare.com/generate_204"

  /// Probes a single node end-to-end against Cloudflare 204. When probing the
  /// currently active VPN node, routes through the live TUN via URLSession
  /// (HTTPS for iOS ATS) so we don't open a competing duplicate session.
  func probeSingleNode(_ name: String) async {
    let trimmed = config.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !trimmed.isEmpty, !probingNodeNames.contains(name) else { return }
    probingNodeNames.insert(name)
    defer { probingNodeNames.remove(name) }

    if connected && !inUse.isEmpty && name == inUse {
      guard let url = URL(string: Self.cfTestURL) else {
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
        // Request #1: warm up TUN DNS (names desk) and TCP handshake.
        let (_, response1) = try await session.data(for: req1)
        let code1 = (response1 as? HTTPURLResponse)?.statusCode ?? 0
        guard code1 >= 200 && code1 < 400 else {
          probeResults[name] = ProbeResult(ok: false, rttMs: 0)
          return
        }
        // Request #2: measure true 1x end-to-end RTT on the reused socket.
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
    let targetURL = Self.cfTestURL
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

  /// Probes all displayed nodes against Cloudflare 204 with bounded concurrency (3)
  /// so each node's latency pill updates immediately as it finishes.
  func probeAllNodes() async {
    guard !probingNodes else { return }
    let names = displayNodes.map(\.name)
    let configText = config
    guard !names.isEmpty, !configText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return
    }
    probingNodes = true
    defer { probingNodes = false }

    // Measure the active VPN node first in isolation so it never competes with
    // Argon2id key derivation CPU spikes or parallel UDP handshakes.
    let activeName = (connected && !inUse.isEmpty && names.contains(inUse)) ? inUse : nil
    if let activeName {
      await probeSingleNode(activeName)
    }

    let remaining = activeName == nil ? names : names.filter { $0 != activeName }
    guard !remaining.isEmpty else { return }

    // Warm the Go PSK derivation cache once before concurrent probing.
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

  // MARK: subscriptions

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

  /// Adds or updates a subscription URL, fetches it, and activates its configuration.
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

  /// Re-fetches a saved subscription URL and activates its updated configuration.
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

  /// Deletes a saved subscription. If it was active, clears the configuration and stops the tunnel.
  func deleteSubscription(_ sub: SavedSubscription) {
    subscriptions.removeAll { $0.id == sub.id }
    if activeSubscriptionID == sub.id {
      activeSubscriptionID = nil
      config = ""
      probeResults = [:]
      save()
      if status == .connected || status == .connecting || status == .reasserting {
        disconnect()
      }
    }
    saveSubscriptions()
  }

  /// Takes what was copied elsewhere: an invitation or a share, the links of servers,
  /// the address of a subscription, or a configuration.
  func take(pasted: String) async {
    let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
    problem = nil
    if text.isEmpty { return }
    if Invitation.isOne(text) {
      invitation = Invitation(line: text)
    } else if text.hasPrefix("https://") || text.hasPrefix("http://") {
      _ = await addSubscription(name: "", url: text)
    } else if text.hasPrefix("tsubasa://") {
      _ = await makeConfig(from: text)
    } else {
      activeSubscriptionID = nil
      saveSubscriptions()
      config = text
      save()
    }
  }

  /// Makes a configuration from servers' links or a subscription's address, which
  /// is fetched, or from nothing, for a phone that has no server.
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

  // MARK: the network of one's own machines

  /// Has this phone be one of its owner's machines, by an invitation, or takes what
  /// somebody else has shared. The tunnel is turned on for it, with a configuration
  /// that needs no server where there is none yet.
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

  /// Gives back what somebody else has shared.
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

  /// Waits for the tunnel that was just turned on; false if it ends instead, or
  /// takes half a minute.
  private func isUp() async -> Bool {
    for _ in 0..<150 {
      if connected { return true }
      if problem != nil { return false }
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return false
  }

  /// Reads the network, another than the one marked `since` if that is given, and
  /// asks what there is on each machine that was not asked just now; returns the
  /// mark of the new one.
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
      asked[name] = nil  // again with the next news of the network
      return
    }
    things[name] = read.things ?? []
  }

  // MARK: asking the tunnel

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

  /// A request to the core's control plane: the status code and the body.
  private func control(_ method: String, _ target: String, _ body: String = "") async
    -> TunnelAnswer?
  {
    guard
      let data = await send(
        TunnelRequest(op: "control", method: method, target: target, body: body))
    else { return nil }
    return try? JSONDecoder().decode(TunnelAnswer.self, from: data)
  }

  /// Reads the tunnel's status and what it has logged since last time. The
  /// status is another than the one marked `since`, if that is given, and
  /// waited for; returns the mark of the new one.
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

  /// Shows a status, and returns its mark.
  @discardableResult
  private func take(status body: String) -> String {
    guard let data = body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return "" }
    active = json["active"] as? String ?? ""
    waiting = json["waiting"] != nil
    exits = json["exits"] as? [String] ?? []
    linked = json["machines"] as? [String: String] ?? [:]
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

  /// Moves to another exit or node, or to none (""), or sets a lane to one.
  /// Full-exit switches pass `cut=1` so old TCP/UDP/QUIC connections drop
  /// immediately instead of lingering for up to 10 minutes on the previous node.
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
        config = updateActiveInTOML(config, to: exit)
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

  private func showSwitchNotice(_ message: String) {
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
