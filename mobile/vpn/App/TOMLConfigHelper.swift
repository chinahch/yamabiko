// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// Pure-Swift section-aware TOML utilities matching Yamabiko's Go `conf.Doc` layout.
enum TOMLConfigHelper {
  // MARK: - Reading

  static func getString(text: String, section: String? = nil, key: String) -> String? {
    guard let rhs = findValue(text: text, section: section, key: key) else { return nil }
    return unquote(rhs)
  }

  static func getBool(text: String, section: String? = nil, key: String) -> Bool? {
    guard let rhs = findValue(text: text, section: section, key: key) else { return nil }
    let clean = stripInlineComment(rhs).trimmingCharacters(in: .whitespaces).lowercased()
    if clean == "true" { return true }
    if clean == "false" { return false }
    return nil
  }

  static func getInt(text: String, section: String? = nil, key: String) -> Int? {
    guard let rhs = findValue(text: text, section: section, key: key) else { return nil }
    let clean = stripInlineComment(rhs).trimmingCharacters(in: .whitespaces)
    return Int(clean)
  }

  static func getStringArray(text: String, section: String? = nil, key: String) -> [String] {
    let lines = splitLines(text)
    guard let range = findArrayLineRange(lines: lines, section: section, key: key) else { return [] }
    let combined = lines[range].joined(separator: "\n")
    guard let eq = combined.firstIndex(of: "=") else { return [] }
    let rhs = combined[combined.index(after: eq)...]
    return parseStringArray(String(rhs))
  }

  // MARK: - Writing

  static func setString(text: String, section: String? = nil, key: String, value: String) -> String {
    setRawValue(text: text, section: section, key: key, rawValue: "\"\(escapeString(value))\"")
  }

  static func setBool(text: String, section: String? = nil, key: String, value: Bool) -> String {
    setRawValue(text: text, section: section, key: key, rawValue: value ? "true" : "false")
  }

  static func setInt(text: String, section: String? = nil, key: String, value: Int) -> String {
    setRawValue(text: text, section: section, key: key, rawValue: "\(value)")
  }

  static func setStringArray(text: String, section: String? = nil, key: String, values: [String]) -> String {
    let rendered: String
    if values.isEmpty {
      rendered = "[]"
    } else if values.count <= 2 && values.reduce(0, { $0 + $1.count }) < 60 {
      let body = values.map { "\"\(escapeString($0))\"" }.joined(separator: ", ")
      rendered = "[\(body)]"
    } else {
      let body = values.map { "  \"\(escapeString($0))\"," }.joined(separator: "\n")
      rendered = "[\n\(body)\n]"
    }
    var lines = splitLines(text)
    if let range = findArrayLineRange(lines: lines, section: section, key: key) {
      let newLines = splitLines("\(key) = \(rendered)")
      lines.replaceSubrange(range, with: newLines)
      return lines.joined(separator: "\n")
    }
    return setRawValue(text: text, section: section, key: key, rawValue: rendered)
  }

  static func setRawValue(text: String, section: String?, key: String, rawValue: String) -> String {
    var lines = splitLines(text)
    let assignmentLines = splitLines("\(key) = \(rawValue)")
    var currentSection: String? = nil
    var sectionHeaderIndex: Int? = nil
    var sectionEndIndex: Int = lines.count

    for i in lines.indices {
      let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
      if let header = parseSectionHeader(trimmed) {
        if currentSection == section && section != nil {
          sectionEndIndex = i
          break
        }
        currentSection = header
        if header == section {
          sectionHeaderIndex = i
        }
        continue
      }
      if currentSection == section {
        if let lineKey = parseKey(trimmed), lineKey == key {
          if let arrRange = findArrayLineRange(lines: lines, section: section, key: key), arrRange.lowerBound == i {
            lines.replaceSubrange(arrRange, with: assignmentLines)
          } else {
            lines.replaceSubrange(i...i, with: assignmentLines)
          }
          return lines.joined(separator: "\n")
        }
      }
    }

    if let section {
      if let headerIdx = sectionHeaderIndex {
        var insertAt = sectionEndIndex
        while insertAt > (headerIdx + 1)
          && lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty
        {
          insertAt -= 1
        }
        lines.insert(contentsOf: assignmentLines, at: insertAt)
      } else {
        if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty {
          lines.append("")
        }
        lines.append("[\(section)]")
        lines.append(contentsOf: assignmentLines)
      }
    } else {
      var insertAt = lines.count
      for i in lines.indices {
        if parseSectionHeader(lines[i].trimmingCharacters(in: .whitespaces)) != nil {
          insertAt = i
          break
        }
      }
      while insertAt > 0 && lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
        insertAt -= 1
      }
      lines.insert(contentsOf: assignmentLines, at: insertAt)
    }
    return lines.joined(separator: "\n")
  }

  // MARK: - Node URI Helpers

  static func buildTsubasaURI(
    name: String,
    host: String,
    port: String,
    password: String = "",
    transport: String = "udp",
    look: String = "",
    sni: String = ""
  ) -> String {
    let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
    let formattedHost: String
    if trimmedHost.contains(":") && !trimmedHost.hasPrefix("[") {
      formattedHost = "[\(trimmedHost)]"
    } else {
      formattedHost = trimmedHost
    }
    let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
    let endpoint = trimmedPort.isEmpty ? formattedHost : "\(formattedHost):\(trimmedPort)"

    var userInfo = ""
    let trimmedPass = password.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedPass.isEmpty {
      var allowed = CharacterSet.urlUserAllowed
      allowed.remove(charactersIn: "@:/?#[]")
      let encoded = trimmedPass.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmedPass
      userInfo = "\(encoded)@"
    }

    var params: [String] = []
    let t = transport.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !t.isEmpty && t != "udp" {
      params.append("transport=\(queryEncode(t))")
    }
    let l = look.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !l.isEmpty && l != "none" {
      params.append("look=\(queryEncode(l))")
    }
    let s = sni.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.isEmpty {
      params.append("sni=\(queryEncode(s))")
    }

    let query = params.isEmpty ? "" : "?" + params.joined(separator: "&")
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let fragment = trimmedName.isEmpty ? "" : "#" + fragmentEncode(trimmedName)
    return "tsubasa://\(userInfo)\(endpoint)\(query)\(fragment)"
  }

  static func nodeName(fromURI raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let hash = trimmed.firstIndex(of: "#") {
      let frag = String(trimmed[trimmed.index(after: hash)...])
      let decoded = frag.removingPercentEncoding ?? frag
      if !decoded.isEmpty { return decoded }
    }
    if let comps = URLComponents(string: trimmed), let host = comps.host, !host.isEmpty {
      let h = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
      return comps.port.map { "\(h):\($0)" } ?? h
    }
    return trimmed
  }

  static func addNodeURI(_ uri: String, to config: String) -> String {
    let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return config }
    var nodes = getStringArray(text: config, section: nil, key: "nodes")
    if nodes.isEmpty {
      // Preserve an existing single server entry when converting to nodes = [...]
      if let server = getString(text: config, section: nil, key: "server"), !server.isEmpty {
        let transport = getString(text: config, section: nil, key: "transport") ?? "udp"
        let look = getString(text: config, section: nil, key: "look") ?? ""
        let parts = server.split(separator: ":")
        let host = parts.dropLast().joined(separator: ":")
        let port = parts.last.map(String.init) ?? ""
        if !host.isEmpty && !port.isEmpty {
          nodes.append(buildTsubasaURI(name: server, host: host, port: port, transport: transport, look: look))
        }
      }
    }
    nodes.append(trimmed)
    var updated = setStringArray(text: config, section: nil, key: "nodes", values: nodes)
    if (getString(text: updated, section: nil, key: "active") ?? "").isEmpty {
      updated = setString(text: updated, section: nil, key: "active", value: nodeName(fromURI: trimmed))
    }
    return updated
  }

  static func removeNode(named name: String, from config: String) -> String {
    var updated = config
    let nodes = getStringArray(text: updated, section: nil, key: "nodes")
    if !nodes.isEmpty {
      let filtered = nodes.filter { nodeName(fromURI: $0) != name }
      if filtered.count != nodes.count {
        updated = setStringArray(text: updated, section: nil, key: "nodes", values: filtered)
        if getString(text: updated, section: nil, key: "active") == name {
          let next = filtered.first.map(nodeName(fromURI:)) ?? ""
          updated = setString(text: updated, section: nil, key: "active", value: next)
        }
        return updated
      }
    }
    let exits = getStringArray(text: updated, section: nil, key: "exits")
    if !exits.isEmpty {
      let filtered = exits.filter { spec in
        let left = spec.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) ?? ""
        return left != name
      }
      if filtered.count != exits.count {
        updated = setStringArray(text: updated, section: nil, key: "exits", values: filtered)
        if getString(text: updated, section: nil, key: "active") == name {
          let next = filtered.first.flatMap { spec in
            spec.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
          } ?? ""
          updated = setString(text: updated, section: nil, key: "active", value: next)
        }
      }
    }
    return updated
  }

  static func updateNodeURI(oldName: String, newURI: String, in config: String) -> String {
    let nodes = getStringArray(text: config, section: nil, key: "nodes")
    guard !nodes.isEmpty else { return config }
    var replaced = false
    let updatedNodes = nodes.map { uri -> String in
      if !replaced && nodeName(fromURI: uri) == oldName {
        replaced = true
        return newURI
      }
      return uri
    }
    guard replaced else { return config }
    var updated = setStringArray(text: config, section: nil, key: "nodes", values: updatedNodes)
    if getString(text: updated, section: nil, key: "active") == oldName {
      updated = setString(text: updated, section: nil, key: "active", value: nodeName(fromURI: newURI))
    }
    return updated
  }

  // MARK: - Internal Helpers

  private static func findValue(text: String, section: String?, key: String) -> String? {
    var currentSection: String? = nil
    for rawLine in splitLines(text) {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      if let header = parseSectionHeader(trimmed) {
        currentSection = header
        continue
      }
      if currentSection != section || trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
      guard let eq = trimmed.firstIndex(of: "=") else { continue }
      let k = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
      guard k == key else { continue }
      return trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
    }
    return nil
  }

  private static func findArrayLineRange(lines: [String], section: String?, key: String) -> ClosedRange<Int>? {
    var currentSection: String? = nil
    var startIndex: Int? = nil
    for i in lines.indices {
      let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
      if let start = startIndex {
        if containsClosingBracketOutsideQuotes(trimmed) {
          return start...i
        }
        continue
      }
      if let header = parseSectionHeader(trimmed) {
        currentSection = header
        continue
      }
      if currentSection != section || trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
      guard let eq = trimmed.firstIndex(of: "=") else { continue }
      let k = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
      guard k == key else { continue }
      let rhs = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
      guard rhs.hasPrefix("[") else { return nil }
      if containsClosingBracketOutsideQuotes(rhs) {
        return i...i
      }
      startIndex = i
    }
    return nil
  }

  private static func containsClosingBracketOutsideQuotes(_ line: String) -> Bool {
    var quote: Character?
    var escape = false
    for ch in line {
      if let q = quote {
        if escape {
          escape = false
        } else if ch == "\\" && q == "\"" {
          escape = true
        } else if ch == q {
          quote = nil
        }
      } else {
        if ch == "\"" || ch == "'" {
          quote = ch
        } else if ch == "#" {
          break
        } else if ch == "]" {
          return true
        }
      }
    }
    return false
  }

  private static func parseSectionHeader(_ trimmed: String) -> String? {
    if trimmed.hasPrefix("[[") {
      if let end = trimmed.range(of: "]]") {
        let start = trimmed.index(trimmed.startIndex, offsetBy: 2)
        return String(trimmed[start..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
      }
      return nil
    }
    if trimmed.hasPrefix("[") {
      if let end = trimmed.firstIndex(of: "]") {
        return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
          .trimmingCharacters(in: .whitespaces)
      }
    }
    return nil
  }

  private static func parseKey(_ trimmed: String) -> String? {
    if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("[") { return nil }
    guard let eq = trimmed.firstIndex(of: "=") else { return nil }
    return trimmed[..<eq].trimmingCharacters(in: .whitespaces)
  }

  private static func parseStringArray(_ rhs: String) -> [String] {
    guard let start = rhs.firstIndex(of: "[") else { return [] }
    var items: [String] = []
    var current = ""
    var quote: Character?
    var escape = false
    var inComment = false
    for ch in rhs[rhs.index(after: start)...] {
      if inComment {
        if ch == "\n" { inComment = false }
        continue
      }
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
          inComment = true
        } else if ch == "]" {
          break
        }
      }
    }
    return items
  }

  private static func unquote(_ raw: String) -> String {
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
    return stripInlineComment(raw).trimmingCharacters(in: .whitespaces)
  }

  private static func stripInlineComment(_ raw: String) -> String {
    var quote: Character?
    var escape = false
    for idx in raw.indices {
      let ch = raw[idx]
      if let q = quote {
        if escape {
          escape = false
        } else if ch == "\\" && q == "\"" {
          escape = true
        } else if ch == q {
          quote = nil
        }
      } else {
        if ch == "\"" || ch == "'" {
          quote = ch
        } else if ch == "#" {
          return String(raw[..<idx])
        }
      }
    }
    return raw
  }

  private static func splitLines(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
  }

  private static func escapeString(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
  }

  private static func queryEncode(_ value: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=+#?")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }

  private static func fragmentEncode(_ value: String) -> String {
    var allowed = CharacterSet.urlFragmentAllowed
    allowed.remove(charactersIn: "#")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }
}
