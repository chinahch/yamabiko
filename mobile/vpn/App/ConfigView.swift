// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Shadowrocket-inspired Config tab:
/// Local files (`yamabiko.toml` editor, import, export), Routing & Rules,
/// Smart DNS, and Subscription Management.
struct ConfigView: View {
  @EnvironmentObject private var model: TunnelModel
  @EnvironmentObject private var settings: AppSettings

  @State private var editing = false
  @State private var addingSub = false
  @State private var showingExport = false
  @State private var toast: String?
  @State private var subToDelete: SavedSubscription?

  private let domesticOptions: [(code: String, label: String)] = [
    ("cn", "CN"),
    ("none", "Off"),
    ("hk", "HK"),
    ("tw", "TW"),
    ("jp", "JP"),
    ("us", "US"),
  ]

  private var domesticBinding: Binding<String> {
    Binding(
      get: {
        let raw = TOMLConfigHelper.getString(text: model.config, section: "route", key: "domestic") ?? "cn"
        let clean = raw.lowercased()
        return clean.isEmpty ? "cn" : clean
      },
      set: { next in
        guard !model.config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.config = TOMLConfigHelper.setString(text: model.config, section: "route", key: "domestic", value: next)
        model.save()
        if model.connected {
          Task {
            _ = await model.hotApplyConfig()
            showToast(NSLocalizedString("Applied", comment: ""))
          }
        }
      }
    )
  }

  private var smartDNSBinding: Binding<Bool> {
    Binding(
      get: {
        TOMLConfigHelper.getBool(text: model.config, section: "names", key: "enabled") ?? true
      },
      set: { next in
        guard !model.config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.config = TOMLConfigHelper.setBool(text: model.config, section: "names", key: "enabled", value: next)
        model.save()
        if model.connected {
          Task {
            _ = await model.hotApplyConfig()
            showToast(NSLocalizedString("Applied", comment: ""))
          }
        }
      }
    )
  }

  private var exportItems: [Any] {
    if let file = model.configFile, FileManager.default.fileExists(atPath: file.path) {
      return [file]
    }
    return [model.config]
  }

  var body: some View {
    NavigationView {
      List {
        if let problem = model.problem {
          Section {
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(BrandTheme.danger)
              Text(verbatim: problem)
                .font(.system(size: 13))
                .foregroundColor(BrandTheme.danger)
            }
          }
        }

        // Section 1: Local Files
        Section("Local Files") {
          Button {
            editing = true
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "checkmark.circle.fill")
                .foregroundColor(BrandTheme.connected)
                .font(.system(size: 18))
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "yamabiko.toml")
                  .font(.system(size: 15, weight: .semibold))
                  .foregroundColor(.primary)
                Text(verbatim: "\(model.parsedNodes.count) nodes · \(BrandTheme.formatBytes(Int64(model.configByteCount)))")
                  .font(.system(size: 12))
                  .foregroundColor(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)
            }
            .padding(.vertical, 2)
          }

          Button {
            pasteFromClipboard()
          } label: {
            Label {
              Text("Paste from clipboard")
                .foregroundColor(.primary)
            } icon: {
              Image(systemName: "doc.on.clipboard")
                .foregroundColor(settings.accentColor)
            }
          }

          Button {
            showingExport = true
          } label: {
            Label {
              Text("Export Configuration")
                .foregroundColor(.primary)
            } icon: {
              Image(systemName: "square.and.arrow.up")
                .foregroundColor(settings.accentColor)
            }
          }
          .disabled(model.config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        // Section 2: Routing & Rules
        Section("Routing & Rules") {
          NavigationLink(destination: TestRuleView()) {
            Label {
              Text("Test Rule")
            } icon: {
              Image(systemName: "magnifyingglass")
                .foregroundColor(settings.accentColor)
            }
          }

          NavigationLink(destination: RulesManagerView()) {
            HStack {
              Label {
                Text("Rules Management")
              } icon: {
                Image(systemName: "list.bullet.rectangle")
                  .foregroundColor(settings.accentColor)
              }
              Spacer()
              let count =
                TOMLConfigHelper.getStringArray(text: model.config, section: "route", key: "direct").count
                + TOMLConfigHelper.getStringArray(text: model.config, section: "route", key: "rules").count
              if count > 0 {
                Text(verbatim: "\(count)")
                  .foregroundColor(.secondary)
                  .monospacedDigit()
              }
            }
          }

          Picker(selection: domesticBinding) {
            ForEach(domesticOptions, id: \.code) { opt in
              Text(verbatim: opt.code == "none" ? NSLocalizedString("Off", comment: "") : opt.label)
                .tag(opt.code)
            }
          } label: {
            Label {
              Text("Domestic Direct")
            } icon: {
              Image(systemName: "flag")
                .foregroundColor(settings.accentColor)
            }
          }
          .disabled(model.config.isEmpty)

          Toggle(isOn: smartDNSBinding) {
            Label {
              Text("Smart DNS")
            } icon: {
              Image(systemName: "server.rack")
                .foregroundColor(settings.accentColor)
            }
          }
          .disabled(model.config.isEmpty)

          NavigationLink(destination: DNSRecordsView()) {
            Label {
              Text("DNS Records")
            } icon: {
              Image(systemName: "globe")
                .foregroundColor(settings.accentColor)
            }
          }
        }

        // Section 3: Subscriptions
        Section {
          if model.subscriptions.isEmpty {
            Text("No subscriptions yet")
              .font(.system(size: 14))
              .foregroundColor(.secondary)
          } else {
            ForEach(model.subscriptions) { sub in
              subscriptionRow(sub)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                  Button(role: .destructive) {
                    subToDelete = sub
                  } label: {
                    Label("Delete", systemImage: "trash")
                  }
                }
            }
          }
          Button {
            addingSub = true
          } label: {
            Label("Add subscription", systemImage: "plus.circle.fill")
              .foregroundColor(settings.accentColor)
          }
          .disabled(model.updatingSubscriptionID != nil)
        } header: {
          Text("Subscriptions")
        } footer: {
          Text("Add, refresh, or delete subscription links. Updates take effect on next connect.")
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Config")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button {
            addingSub = true
          } label: {
            Image(systemName: "plus")
              .font(.system(size: 17, weight: .semibold))
          }
          .disabled(model.updatingSubscriptionID != nil)
          .accessibilityLabel(Text("Add subscription"))
        }
      }
      .sheet(isPresented: $editing) { ConfigEditorSheet() }
      .sheet(isPresented: $addingSub) { AddSubscriptionSheet() }
      .sheet(isPresented: $showingExport) { ActivityShareSheet(items: exportItems) }
      .confirmationDialog(
        "Delete subscription?",
        isPresented: Binding(
          get: { subToDelete != nil },
          set: { if !$0 { subToDelete = nil } }
        ),
        titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive) {
          if let sub = subToDelete {
            model.deleteSubscription(sub)
            showToast(NSLocalizedString("Deleted", comment: ""))
          }
          subToDelete = nil
        }
        Button("Cancel", role: .cancel) { subToDelete = nil }
      } message: {
        Text(verbatim: subToDelete?.name ?? "")
      }
      .safeAreaInset(edge: .bottom) {
        if let toast {
          ToastBanner(message: toast)
            .padding(.bottom, 10)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func subscriptionRow(_ sub: SavedSubscription) -> some View {
    let isActive = model.activeSubscriptionID == sub.id
    let isUpdating = model.updatingSubscriptionID == sub.id
    return HStack(spacing: 12) {
      Image(systemName: isActive ? "checkmark.circle.fill" : "link.circle")
        .font(.system(size: 18))
        .foregroundColor(isActive ? BrandTheme.connected : settings.accentColor)

      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: sub.name)
          .font(.system(size: 15, weight: isActive ? .semibold : .regular))
          .lineLimit(1)
        Text(verbatim: subSubtitle(sub))
          .font(.system(size: 12))
          .foregroundColor(.secondary)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      if isUpdating {
        ProgressView().scaleEffect(0.8)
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
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(settings.accentColor)
            .padding(6)
        }
        .buttonStyle(.plain)
        .disabled(model.updatingSubscriptionID != nil)
      }
    }
    .padding(.vertical, 2)
  }

  private func pasteFromClipboard() {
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

  private func subSubtitle(_ sub: SavedSubscription) -> String {
    let host = URL(string: sub.url)?.host ?? sub.url
    guard let updated = sub.updatedAt else { return host }
    let rel = RelativeDateTimeFormatter()
    rel.unitsStyle = .short
    let ago = rel.localizedString(for: updated, relativeTo: Date())
    return "\(host) · \(ago)"
  }

  private func showToast(_ text: String) {
    toast = text
    Task {
      try? await Task.sleep(nanoseconds: 2_500_000_000)
      if toast == text { toast = nil }
    }
  }
}

/// Shared sheet for adding a subscription link.
struct AddSubscriptionSheet: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var url = ""
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    NavigationView {
      Form {
        Section {
          TextField("Name (optional)", text: $name)
            .disableAutocorrection(true)
          TextField("https://...", text: $url)
            .disableAutocorrection(true)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
          Button {
            if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
            {
              url = text
              error = nil
            }
          } label: {
            Label("Paste URL from clipboard", systemImage: "doc.on.clipboard")
          }
        } header: {
          Text("Subscription")
        }
        if let error {
          Section {
            Text(verbatim: error)
              .font(.footnote)
              .foregroundColor(BrandTheme.danger)
          }
        }
        if busy {
          Section {
            HStack(spacing: 10) {
              ProgressView()
              Text("Updating …").foregroundColor(.secondary)
            }
          }
        }
      }
      .navigationTitle("Add subscription")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItemGroup(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
            .disabled(busy)
        }
        ToolbarItemGroup(placement: .confirmationAction) {
          Button("Add") { submit() }
            .disabled(busy || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func submit() {
    busy = true
    error = nil
    Task {
      let ok = await model.addSubscription(name: name, url: url)
      busy = false
      if ok {
        BrandTheme.hapticSuccess()
        dismiss()
      } else {
        error = model.problem
      }
    }
  }
}

/// Full-screen monospace TOML configuration editor with Validate and Hot-Apply actions.
struct ConfigEditorSheet: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.dismiss) private var dismiss

  @State private var draft = ""
  @State private var validating = false
  @State private var applying = false
  @State private var banner: (text: String, isError: Bool)?

  var body: some View {
    NavigationView {
      VStack(spacing: 0) {
        if let banner {
          HStack(spacing: 8) {
            Image(systemName: banner.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
              .foregroundColor(banner.isError ? BrandTheme.danger : BrandTheme.connected)
            Text(verbatim: banner.text)
              .font(.system(size: 12))
              .foregroundColor(banner.isError ? BrandTheme.danger : .primary)
              .lineLimit(3)
            Spacer()
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background((banner.isError ? BrandTheme.danger : BrandTheme.connected).opacity(0.12))
        }

        TextEditor(text: $draft)
          .font(.system(.footnote, design: .monospaced))
          .disableAutocorrection(true)
          .textInputAutocapitalization(.never)
          .padding(.horizontal, 8)
      }
      .navigationTitle("yamabiko.toml")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
          Button {
            UIPasteboard.general.string = draft
            BrandTheme.hapticTap()
            banner = (NSLocalizedString("Copied", comment: ""), false)
          } label: {
            Image(systemName: "doc.on.doc")
          }
          .accessibilityLabel(Text("Copy all"))

          Button {
            Task { await validate() }
          } label: {
            if validating {
              ProgressView().scaleEffect(0.75)
            } else {
              Image(systemName: "checkmark.shield")
            }
          }
          .disabled(validating)
          .accessibilityLabel(Text("Validate"))

          if model.connected {
            Button {
              Task { await saveAndApply(close: false) }
            } label: {
              if applying {
                ProgressView().scaleEffect(0.75)
              } else {
                Text("Apply")
              }
            }
            .disabled(applying)
          }

          Button("Save") {
            model.config = draft
            model.save()
            dismiss()
          }
          .font(.system(size: 15, weight: .semibold))
        }
      }
      .onAppear {
        draft = model.config
      }
    }
    .navigationViewStyle(.stack)
  }

  private func validate() async {
    validating = true
    defer { validating = false }
    if let err = await model.validateConfig(draft) {
      banner = (err, true)
    } else {
      BrandTheme.hapticSuccess()
      banner = (NSLocalizedString("Configuration is valid", comment: ""), false)
    }
  }

  private func saveAndApply(close: Bool) async {
    applying = true
    defer { applying = false }
    if let err = await model.validateConfig(draft) {
      banner = (err, true)
      return
    }
    model.config = draft
    model.save()
    if let note = await model.hotApplyConfig() {
      banner = (note, false)
      BrandTheme.hapticSuccess()
    }
    if close { dismiss() }
  }
}
