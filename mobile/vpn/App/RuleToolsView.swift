// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

/// Live rule-matching tester backed by Yamabiko's `/route/try` and `/names/try`.
struct TestRuleView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var host = ""
  @State private var testing = false
  @State private var result: RuleTestResult?
  @State private var error: String?

  private let presets = ["google.com", "baidu.com", "openai.com", "apple.com", "github.com"]

  var body: some View {
    List {
      Section {
        HStack {
          TextField("example.com", text: $host)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .keyboardType(.URL)
            .submitLabel(.go)
            .onSubmit { runTest() }

          Button {
            runTest()
          } label: {
            if testing {
              ProgressView()
            } else {
              Text("Test")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(settings.accentColor)
            }
          }
          .disabled(testing || !model.connected || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      } header: {
        Text("Domain / Host")
      } footer: {
        if !model.connected {
          Text("Start the tunnel to test rules against the live routing engine.")
        }
      }

      Section("Quick Presets") {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(presets, id: \.self) { domain in
              Button {
                host = domain
                runTest()
              } label: {
                Text(verbatim: domain)
                  .font(.system(size: 12, weight: .medium, design: .monospaced))
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(BrandTheme.subtleSurface))
              }
              .buttonStyle(.plain)
              .disabled(!model.connected)
            }
          }
          .padding(.vertical, 2)
        }
      }

      if let result {
        Section("Result") {
          HStack {
            Text("Action")
            Spacer()
            MetricPill(text: result.way.uppercased(), color: colorForWay(result.way), filled: true)
          }
          if !result.by.isEmpty {
            HStack {
              Text("Matched Rule")
              Spacer()
              Text(verbatim: result.by)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
            }
          }
          if !result.exit.isEmpty {
            HStack {
              Text("Exit")
              Spacer()
              Text(verbatim: result.exit)
                .foregroundColor(.secondary)
            }
          }
          if !result.problem.isEmpty {
            Text(verbatim: result.problem)
              .font(.system(size: 12))
              .foregroundColor(BrandTheme.danger)
          }
        }
      } else if let error {
        Section("Result") {
          Text(verbatim: error)
            .font(.system(size: 13))
            .foregroundColor(BrandTheme.danger)
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Test Rule")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func runTest() {
    let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !target.isEmpty, model.connected else { return }
    testing = true
    error = nil
    result = nil
    BrandTheme.hapticTap()
    Task {
      if let res = await model.testRule(host: target) {
        result = res
      } else {
        error = NSLocalizedString("Unable to evaluate rule for this host.", comment: "")
      }
      testing = false
    }
  }

  private func colorForWay(_ way: String) -> Color {
    let low = way.lowercased()
    if low.contains("direct") || low.contains("domestic") { return BrandTheme.connected }
    if low.contains("block") || low.contains("reject") { return BrandTheme.danger }
    return settings.accentColor
  }
}

/// Visual editor for TOML `[route] direct` and `[route] rules` arrays.
struct RulesManagerView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var directEntries: [String] = []
  @State private var ruleEntries: [String] = []
  @State private var showingAddSheet = false
  @State private var toast: String?

  var body: some View {
    List {
      Section {
        if directEntries.isEmpty {
          Text("No custom direct entries")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        } else {
          ForEach(Array(directEntries.enumerated()), id: \.offset) { idx, entry in
            Text(verbatim: entry)
              .font(.system(size: 13, design: .monospaced))
              .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                  directEntries.remove(at: idx)
                  persist()
                } label: {
                  Label("Delete", systemImage: "trash")
                }
              }
          }
        }
      } header: {
        Text("Direct List")
      } footer: {
        Text("Domains or CIDRs routed directly without passing through an exit node.")
      }

      Section {
        if ruleEntries.isEmpty {
          Text("No custom routing rules")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        } else {
          ForEach(Array(ruleEntries.enumerated()), id: \.offset) { idx, entry in
            Text(verbatim: entry)
              .font(.system(size: 13, design: .monospaced))
              .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                  ruleEntries.remove(at: idx)
                  persist()
                } label: {
                  Label("Delete", systemImage: "trash")
                }
              }
          }
        }
      } header: {
        Text("Custom Rules")
      } footer: {
        Text("Yamabiko routing rule lines evaluated in order.")
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle("Rules Management")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .navigationBarTrailing) {
        Button {
          showingAddSheet = true
        } label: {
          Image(systemName: "plus")
        }
        .disabled(model.config.isEmpty)
      }
    }
    .sheet(isPresented: $showingAddSheet) {
      AddRuleSheet { kind, value in
        if kind == 0 {
          directEntries.append(value)
        } else {
          ruleEntries.append(value)
        }
        persist()
      }
    }
    .safeAreaInset(edge: .bottom) {
      if let toast {
        ToastBanner(message: toast)
          .padding(.bottom, 10)
      }
    }
    .onAppear { reload() }
  }

  private func reload() {
    directEntries = TOMLConfigHelper.getStringArray(text: model.config, section: "route", key: "direct")
    ruleEntries = TOMLConfigHelper.getStringArray(text: model.config, section: "route", key: "rules")
  }

  private func persist() {
    var updated = TOMLConfigHelper.setStringArray(text: model.config, section: "route", key: "direct", values: directEntries)
    updated = TOMLConfigHelper.setStringArray(text: updated, section: "route", key: "rules", values: ruleEntries)
    model.config = updated
    model.save()
    if model.connected {
      Task {
        _ = await model.hotApplyConfig()
        showToast(NSLocalizedString("Applied", comment: ""))
      }
    } else {
      showToast(NSLocalizedString("Saved", comment: ""))
    }
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      if toast == text { toast = nil }
    }
  }
}

private struct AddRuleSheet: View {
  @Environment(\.dismiss) private var dismiss
  var onAdd: (Int, String) -> Void

  @State private var kind = 0  // 0: Direct, 1: Rule
  @State private var value = ""

  var body: some View {
    NavigationView {
      Form {
        Section {
          Picker("Type", selection: $kind) {
            Text("Direct").tag(0)
            Text("Rule").tag(1)
          }
          .pickerStyle(.segmented)
        }
        Section {
          TextField(kind == 0 ? "example.com or 192.168.1.0/24" : "domain:example.com -> direct", text: $value)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .font(.system(size: 14, design: .monospaced))
        } header: {
          Text(kind == 0 ? "Direct Entry" : "Rule Expression")
        }
      }
      .navigationTitle("Add Rule")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            onAdd(kind, trimmed)
            dismiss()
          }
          .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .navigationViewStyle(.stack)
  }
}
