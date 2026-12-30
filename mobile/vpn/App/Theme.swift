// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

enum BrandTheme {
  static let accent = Color(red: 0.055, green: 0.647, blue: 0.643)       // #0EA5A4 teal
  static let connected = Color(red: 0.063, green: 0.725, blue: 0.506)    // #10B981 emerald
  static let connecting = Color(red: 0.961, green: 0.620, blue: 0.043)   // #F59E0B amber
  static let danger = Color(red: 0.937, green: 0.267, blue: 0.267)       // #EF4444 rose

  static let background = Color(UIColor.systemGroupedBackground)
  static let card = Color(UIColor.secondarySystemGroupedBackground)
  static let subtleSurface = Color(UIColor.tertiarySystemGroupedBackground)
  static let border = Color(UIColor.separator).opacity(0.35)

  static let heroConnectedGradient = LinearGradient(
    colors: [
      Color(red: 0.039, green: 0.090, blue: 0.173),
      Color(red: 0.055, green: 0.239, blue: 0.349),
      Color(red: 0.055, green: 0.455, blue: 0.467),
    ],
    startPoint: .topLeading,
    endPoint: .bottomTrailing
  )

  static let heroConnectingGradient = LinearGradient(
    colors: [
      Color(red: 0.118, green: 0.110, blue: 0.180),
      Color(red: 0.275, green: 0.208, blue: 0.075),
    ],
    startPoint: .topLeading,
    endPoint: .bottomTrailing
  )

  static func rttColor(_ ms: Int64) -> Color {
    if ms < 100 { return connected }
    if ms < 250 { return connecting }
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

/// Elevated rounded card container matching modern iOS proxy apps (iOS 15+).
struct SurfaceCard<Content: View>: View {
  var padding: CGFloat = 16
  @ViewBuilder var content: () -> Content

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(BrandTheme.card)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .stroke(BrandTheme.border, lineWidth: 0.6)
      )
  }
}

/// Pure SwiftUI area sparkline for real-time upload/download throughput (iOS 15+).
struct TrafficSparklineView: View {
  let down: [Double]
  let up: [Double]

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let peak = max(1024.0, (down.max() ?? 0), (up.max() ?? 0))

      ZStack {
        // Subtle horizontal guide lines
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
                colors: [BrandTheme.accent.opacity(0.28), BrandTheme.accent.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
              )
            )
          linePath(values: down, width: w, height: h, peak: peak)
            .stroke(BrandTheme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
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
