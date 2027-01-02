// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Dedicated dark monospace console viewer for tunnel runtime logs (pushed inside DataView).
struct LogsView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var filterMode = 0  // 0: All, 1: Errors/Warnings
  @State private var searchText = ""
  @State private var toast: String?

  private var filteredLines: [String] {
    var list = model.log
    if filterMode == 1 {
      list = list.filter { line in
        let low = line.lowercased()
        return low.contains("err") || low.contains("fail") || low.contains("warn")
          || low.contains("refused") || low.contains("timeout") || low.contains("closed")
          || low.contains("panic") || low.contains("fatal")
      }
    }
    let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !q.isEmpty {
      list = list.filter { $0.lowercased().contains(q) }
    }
    return list
  }

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 12) {
        Picker("Filter", selection: $filterMode) {
          Text("All").tag(0)
          Text("Issues").tag(1)
        }
        .pickerStyle(.segmented)
        MetricPill(
          text: "\(filteredLines.count)",
          color: filterMode == 1 && !filteredLines.isEmpty ? BrandTheme.danger : settings.accentColor
        )
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)

      if filteredLines.isEmpty {
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: "terminal")
            .font(.system(size: 32))
            .foregroundColor(.secondary)
          Text(model.log.isEmpty ? "No logs yet" : "No matching log entries")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.secondary)
          Text(model.connected ? "Logs will appear as tunnel activity occurs." : "Start the tunnel to view live runtime logs.")
            .font(.system(size: 12))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
          Spacer()
        }
        .padding(.horizontal, 28)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
              ForEach(Array(filteredLines.enumerated()), id: \.offset) { idx, line in
                Text(verbatim: line)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundColor(lineColor(for: line))
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .id(idx)
              }
            }
            .padding(12)
          }
          .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(Color(red: 0.06, green: 0.08, blue: 0.12))
          )
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
          )
          .padding(.horizontal, 16)
          .padding(.bottom, 12)
          .onChange(of: filteredLines.count) { count in
            if count > 0 {
              withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(count - 1, anchor: .bottom)
              }
            }
          }
        }
      }
    }
    .background(BrandTheme.background)
    .searchable(text: $searchText, prompt: Text("Search logs"))
    .navigationTitle("Proxy Log")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .navigationBarTrailing) {
        Button {
          UIPasteboard.general.string = model.log.joined(separator: "\n")
          BrandTheme.hapticTap()
          showToast(NSLocalizedString("Copied log", comment: ""))
        } label: {
          Image(systemName: "doc.on.doc")
        }
        .disabled(model.log.isEmpty)
        .accessibilityLabel(Text("Copy all"))

        Button {
          model.clearLog()
          BrandTheme.hapticTap()
        } label: {
          Image(systemName: "trash")
        }
        .disabled(model.log.isEmpty)
        .accessibilityLabel(Text("Clear"))
      }
    }
    .safeAreaInset(edge: .bottom) {
      if let toast {
        ToastBanner(message: toast)
          .padding(.bottom, 10)
      }
    }
  }

  private func lineColor(for line: String) -> Color {
    let low = line.lowercased()
    if low.contains("err") || low.contains("fail") || low.contains("panic") || low.contains("fatal")
      || low.contains("refused")
    {
      return Color(red: 1.0, green: 0.45, blue: 0.45)
    }
    if low.contains("warn") || low.contains("timeout") || low.contains("closed") {
      return Color(red: 1.0, green: 0.78, blue: 0.35)
    }
    if low.contains("on \"") || low.contains("listening") || low.contains("ready") {
      return Color(red: 0.38, green: 0.90, blue: 0.68)
    }
    return Color(white: 0.86)
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      if toast == text { toast = nil }
    }
  }
}
