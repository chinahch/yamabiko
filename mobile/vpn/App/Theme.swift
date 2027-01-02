// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Persisted user preferences mirroring Shadowrocket's Settings & Appearance controls.
@MainActor
final class AppSettings: ObservableObject {
  enum Keys {
    static let appearanceMode = "yamabiko.appearanceMode"
    static let accentTheme = "yamabiko.accentTheme"
    static let showCountryFlags = "yamabiko.showCountryFlags"
    static let testURL = "yamabiko.testURL"
    static let autoSortByPing = "yamabiko.autoSortByPing"
    static let updateSubOnOpen = "yamabiko.updateSubOnOpen"
    static let onDemandEnabled = "yamabiko.onDemandEnabled"
    static let onDemandInterface = "yamabiko.onDemandInterface"
    static let nodeSortOrder = "yamabiko.nodeSortOrder"
  }

  static let defaultTestURL = "http://cp.cloudflare.com/generate_204"
  static let testURLPresets: [(label: String, url: String)] = [
    ("Cloudflare 204", "http://cp.cloudflare.com/generate_204"),
    ("Google 204", "http://www.gstatic.com/generate_204"),
    ("Apple Captive", "http://captive.apple.com/hotspot-detect.html"),
  ]

  static let accentOptions: [(id: String, name: String, color: Color)] = [
    ("blue", "Classic Blue", Color(red: 0.227, green: 0.478, blue: 0.996)),     // #3A7AFE
    ("teal", "Teal", Color(red: 0.055, green: 0.647, blue: 0.643)),             // #0EA5A4
    ("indigo", "Indigo", Color(red: 0.345, green: 0.337, blue: 0.839)),         // #5856D6
    ("emerald", "Emerald", Color(red: 0.204, green: 0.780, blue: 0.349)),       // #34C759
    ("orange", "Orange", Color(red: 1.000, green: 0.584, blue: 0.000)),         // #FF9500
  ]

  @Published var appearanceMode: Int {
    didSet { UserDefaults.standard.set(appearanceMode, forKey: Keys.appearanceMode) }
  }
  @Published var accentTheme: String {
    didSet { UserDefaults.standard.set(accentTheme, forKey: Keys.accentTheme) }
  }
  @Published var showCountryFlags: Bool {
    didSet { UserDefaults.standard.set(showCountryFlags, forKey: Keys.showCountryFlags) }
  }
  @Published var testURL: String {
    didSet { UserDefaults.standard.set(testURL, forKey: Keys.testURL) }
  }
  @Published var autoSortByPing: Bool {
    didSet { UserDefaults.standard.set(autoSortByPing, forKey: Keys.autoSortByPing) }
  }
  @Published var updateSubOnOpen: Bool {
    didSet { UserDefaults.standard.set(updateSubOnOpen, forKey: Keys.updateSubOnOpen) }
  }
  @Published var onDemandEnabled: Bool {
    didSet { UserDefaults.standard.set(onDemandEnabled, forKey: Keys.onDemandEnabled) }
  }
  @Published var onDemandInterface: String {
    didSet { UserDefaults.standard.set(onDemandInterface, forKey: Keys.onDemandInterface) }
  }
  @Published var nodeSortOrder: String {
    didSet { UserDefaults.standard.set(nodeSortOrder, forKey: Keys.nodeSortOrder) }
  }

  init() {
    let defaults = UserDefaults.standard
    self.appearanceMode = defaults.object(forKey: Keys.appearanceMode) as? Int ?? 0
    self.accentTheme = defaults.string(forKey: Keys.accentTheme) ?? "blue"
    self.showCountryFlags = defaults.object(forKey: Keys.showCountryFlags) as? Bool ?? true
    let savedURL = defaults.string(forKey: Keys.testURL)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.testURL = savedURL.isEmpty ? Self.defaultTestURL : savedURL
    self.autoSortByPing = defaults.bool(forKey: Keys.autoSortByPing)
    self.updateSubOnOpen = defaults.bool(forKey: Keys.updateSubOnOpen)
    self.onDemandEnabled = defaults.bool(forKey: Keys.onDemandEnabled)
    self.onDemandInterface = defaults.string(forKey: Keys.onDemandInterface) ?? "any"
    self.nodeSortOrder = defaults.string(forKey: Keys.nodeSortOrder) ?? "default"
  }

  var colorScheme: ColorScheme? {
    switch appearanceMode {
    case 1: return .light
    case 2: return .dark
    default: return nil
    }
  }

  var accentColor: Color {
    Self.accentOptions.first(where: { $0.id == accentTheme })?.color
      ?? Color(red: 0.227, green: 0.478, blue: 0.996)
  }
}

/// Detects country/region flags from node remarks without duplicating existing flag emoji.
enum CountryFlagHelper {
  private struct Rule {
    let flag: String
    let code: String
    let keywords: [String]
  }

  private static let rules: [Rule] = [
    Rule(flag: "🇭🇰", code: "HK", keywords: ["香港", "hong kong", "hongkong", "hk"]),
    Rule(flag: "🇹🇼", code: "TW", keywords: ["台湾", "台灣", "taiwan", "台北", "taipei", "tw"]),
    Rule(flag: "🇯🇵", code: "JP", keywords: ["日本", "japan", "东京", "大阪", "tokyo", "osaka", "jp"]),
    Rule(flag: "🇸🇬", code: "SG", keywords: ["新加坡", "狮城", "singapore", "sg"]),
    Rule(
      flag: "🇺🇸", code: "US",
      keywords: [
        "美国", "美國", "美-", "united states", "usa", "los angeles", "洛杉矶",
        "san jose", "圣何塞", "seattle", "西雅图", "new york", "纽约", "dallas",
        "chicago", "silicon", "att", "住宅", "us",
      ]
    ),
    Rule(flag: "🇬🇧", code: "GB", keywords: ["英国", "英國", "伦敦", "london", "united kingdom", "uk", "gb"]),
    Rule(flag: "🇩🇪", code: "DE", keywords: ["德国", "德國", "法兰克福", "frankfurt", "germany", "de"]),
    Rule(flag: "🇰🇷", code: "KR", keywords: ["韩国", "韓國", "首尔", "seoul", "korea", "kr"]),
    Rule(flag: "🇫🇷", code: "FR", keywords: ["法国", "法國", "巴黎", "paris", "france", "fr"]),
    Rule(flag: "🇳🇱", code: "NL", keywords: ["荷兰", "荷蘭", "阿姆斯特丹", "amsterdam", "netherlands", "nl"]),
    Rule(flag: "🇨🇦", code: "CA", keywords: ["加拿大", "多伦多", "温哥华", "canada", "toronto", "vancouver", "ca"]),
    Rule(flag: "🇦🇺", code: "AU", keywords: ["澳大利亚", "澳洲", "悉尼", "sydney", "australia", "au"]),
    Rule(flag: "🇮🇳", code: "IN", keywords: ["印度", "孟买", "india", "mumbai", "in"]),
    Rule(flag: "🇷🇺", code: "RU", keywords: ["俄罗斯", "俄羅斯", "莫斯科", "russia", "moscow", "ru"]),
    Rule(flag: "🇹🇷", code: "TR", keywords: ["土耳其", "伊斯坦布尔", "turkey", "istanbul", "tr"]),
    Rule(flag: "🇹🇭", code: "TH", keywords: ["泰国", "泰國", "曼谷", "thailand", "bangkok", "th"]),
    Rule(flag: "🇻🇳", code: "VN", keywords: ["越南", "vietnam", "vn"]),
    Rule(flag: "🇲🇾", code: "MY", keywords: ["马来西亚", "馬來西亞", "吉隆坡", "malaysia", "my"]),
    Rule(flag: "🇵🇭", code: "PH", keywords: ["菲律宾", "菲律賓", "马尼拉", "philippines", "ph"]),
    Rule(flag: "🇮🇩", code: "ID", keywords: ["印尼", "印度尼西亚", "雅加达", "indonesia", "id"]),
    Rule(flag: "🇧🇷", code: "BR", keywords: ["巴西", "brazil", "br"]),
    Rule(flag: "🇦🇷", code: "AR", keywords: ["阿根廷", "argentina", "ar"]),
    Rule(flag: "🇨🇭", code: "CH", keywords: ["瑞士", "苏黎世", "switzerland", "zurich", "ch"]),
    Rule(flag: "🇸🇪", code: "SE", keywords: ["瑞典", "sweden", "se"]),
    Rule(flag: "🇫🇮", code: "FI", keywords: ["芬兰", "finland", "fi"]),
    Rule(flag: "🇳🇴", code: "NO", keywords: ["挪威", "norway", "no"]),
    Rule(flag: "🇮🇹", code: "IT", keywords: ["意大利", "米兰", "italy", "milan", "it"]),
    Rule(flag: "🇪🇸", code: "ES", keywords: ["西班牙", "马德里", "spain", "madrid", "es"]),
    Rule(flag: "🇵🇱", code: "PL", keywords: ["波兰", "poland", "pl"]),
  ]

  /// Returns a flag emoji prefix, or `""` when the node name already begins with a flag emoji.
  static func flag(for nodeName: String) -> String {
    let trimmed = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
    if startsWithFlagEmoji(trimmed) { return "" }
    if let match = matchRule(for: trimmed) { return match.flag }
    return "🌐"
  }

  /// Region code key used for country-based node sorting.
  static func countrySortKey(for nodeName: String) -> String {
    let trimmed = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
    if let existing = leadingFlagCode(trimmed) { return existing }
    if let match = matchRule(for: trimmed) { return match.code }
    return "ZZ"
  }

  private static func startsWithFlagEmoji(_ text: String) -> Bool {
    leadingFlagCode(text) != nil
  }

  private static func leadingFlagCode(_ text: String) -> String? {
    let scalars = Array(text.unicodeScalars.prefix(2))
    guard scalars.count == 2,
      isRegionalIndicator(scalars[0]),
      isRegionalIndicator(scalars[1]),
      let a = UnicodeScalar(scalars[0].value - 0x1F1E6 + 65),
      let b = UnicodeScalar(scalars[1].value - 0x1F1E6 + 65)
    else { return nil }
    return "\(a)\(b)"
  }

  private static func isRegionalIndicator(_ scalar: UnicodeScalar) -> Bool {
    scalar.value >= 0x1F1E6 && scalar.value <= 0x1F1FF
  }

  private static func matchRule(for text: String) -> Rule? {
    let lower = text.lowercased()
    for rule in rules {
      for kw in rule.keywords {
        if kw.unicodeScalars.allSatisfy({ $0.isASCII }) && kw.count <= 3 {
          if containsToken(lower, token: kw) { return rule }
        } else if lower.contains(kw) {
          return rule
        }
      }
    }
    return nil
  }

  private static func containsToken(_ text: String, token: String) -> Bool {
    var searchStart = text.startIndex
    while let range = text.range(of: token, range: searchStart..<text.endIndex) {
      let leftOK =
        range.lowerBound == text.startIndex
        || !text[text.index(before: range.lowerBound)].isASCII
        || !text[text.index(before: range.lowerBound)].isLetter
      let rightOK =
        range.upperBound == text.endIndex
        || !text[range.upperBound].isASCII
        || !text[range.upperBound].isLetter
      if leftOK && rightOK { return true }
      searchStart = range.upperBound
    }
    return false
  }
}

enum BrandTheme {
  static let accent = Color(red: 0.227, green: 0.478, blue: 0.996)       // #3A7AFE classic blue
  static let connected = Color(red: 0.204, green: 0.780, blue: 0.349)    // #34C759 iOS green
  static let connecting = Color(red: 1.000, green: 0.584, blue: 0.000)   // #FF9500 iOS amber
  static let danger = Color(red: 1.000, green: 0.231, blue: 0.188)       // #FF3B30 iOS red

  static let background = Color(UIColor.systemGroupedBackground)
  static let card = Color(UIColor.secondarySystemGroupedBackground)
  static let subtleSurface = Color(UIColor.tertiarySystemGroupedBackground)
  static let border = Color(UIColor.separator).opacity(0.35)

  static func rttColor(_ ms: Int64) -> Color {
    if ms < 120 { return connected }
    if ms < 300 { return connecting }
    return danger
  }

  static func rttColor(_ ms: Double) -> Color {
    rttColor(Int64(ms.rounded()))
  }

  static func formatBytes(_ count: Int64) -> String {
    let clamped = max(0, count)
    return ByteCountFormatter.string(fromByteCount: clamped, countStyle: .binary)
  }

  static func formatSpeed(_ bytesPerSecond: Int64) -> String {
    let value = Double(max(0, bytesPerSecond))
    if value < 1024 {
      return "\(Int64(value)) B/s"
    } else if value < 1024 * 1024 {
      return String(format: "%.1f KB/s", value / 1024.0)
    } else if value < 1024 * 1024 * 1024 {
      return String(format: "%.2f MB/s", value / (1024.0 * 1024.0))
    } else {
      return String(format: "%.2f GB/s", value / (1024.0 * 1024.0 * 1024.0))
    }
  }

  static func formatDuration(from start: Date, to now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(start)))
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    return String(format: "%02d:%02d:%02d", h, m, s)
  }

  static func hapticTap() {
    let generator = UIImpactFeedbackGenerator(style: .light)
    generator.impactOccurred()
  }

  static func hapticSuccess() {
    let generator = UINotificationFeedbackGenerator()
    generator.notificationOccurred(.success)
  }
}

/// Elevated rounded card container compatible with iOS 15+.
struct SurfaceCard<Content: View>: View {
  var padding: CGFloat = 16
  @ViewBuilder var content: () -> Content

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(BrandTheme.card)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .stroke(BrandTheme.border, lineWidth: 0.6)
      )
  }
}

/// Pure SwiftUI area sparkline for real-time upload/download throughput (iOS 15+).
struct TrafficSparklineView: View {
  let down: [Double]
  let up: [Double]
  var accent: Color = BrandTheme.accent

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let peak = max(1024.0, (down.max() ?? 0), (up.max() ?? 0))

      ZStack {
        Path { path in
          path.move(to: CGPoint(x: 0, y: h * 0.5))
          path.addLine(to: CGPoint(x: w, y: h * 0.5))
          path.move(to: CGPoint(x: 0, y: h - 1))
          path.addLine(to: CGPoint(x: w, y: h - 1))
        }
        .stroke(BrandTheme.border.opacity(0.6), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))

        if down.count > 1 {
          areaPath(values: down, width: w, height: h, peak: peak)
            .fill(
              LinearGradient(
                colors: [accent.opacity(0.28), accent.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
              )
            )
          linePath(values: down, width: w, height: h, peak: peak)
            .stroke(accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }

        if up.count > 1 {
          linePath(values: up, width: w, height: h, peak: peak)
            .stroke(BrandTheme.connecting.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
      }
    }
  }

  private func linePath(values: [Double], width: CGFloat, height: CGFloat, peak: Double) -> Path {
    Path { path in
      let step = width / CGFloat(max(1, values.count - 1))
      for (idx, val) in values.enumerated() {
        let ratio = min(1.0, max(0.0, val / peak))
        let x = CGFloat(idx) * step
        let y = (height - 3) * (1.0 - CGFloat(ratio)) + 1.5
        if idx == 0 {
          path.move(to: CGPoint(x: x, y: y))
        } else {
          path.addLine(to: CGPoint(x: x, y: y))
        }
      }
    }
  }

  private func areaPath(values: [Double], width: CGFloat, height: CGFloat, peak: Double) -> Path {
    var path = linePath(values: values, width: width, height: height, peak: peak)
    path.addLine(to: CGPoint(x: width, y: height))
    path.addLine(to: CGPoint(x: 0, y: height))
    path.closeSubpath()
    return path
  }
}

/// Compact pill badge used for RTT, transport, loss, and status labels.
struct MetricPill: View {
  let text: String
  var color: Color = BrandTheme.accent
  var filled: Bool = false

  var body: some View {
    Text(verbatim: text)
      .font(.system(size: 11, weight: .semibold))
      .monospacedDigit()
      .foregroundColor(filled ? .white : color)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(
        Capsule()
          .fill(filled ? color : color.opacity(0.14))
      )
      .lineLimit(1)
  }
}

/// Floating capsule toast for clipboard / quick action feedback.
struct ToastBanner: View {
  let message: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "checkmark.circle.fill")
        .foregroundColor(BrandTheme.connected)
        .font(.system(size: 13, weight: .semibold))
      Text(verbatim: message)
        .font(.system(size: 13, weight: .medium))
        .lineLimit(1)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
    .background(.thinMaterial, in: Capsule())
    .overlay(Capsule().stroke(BrandTheme.border, lineWidth: 0.6))
    .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 4)
  }
}

/// UIKit share sheet wrapper for iOS 15 compatibility (replaces iOS 16 ShareLink).
struct ActivityShareSheet: UIViewControllerRepresentable {
  let items: [Any]

  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: items, applicationActivities: nil)
  }

  func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
