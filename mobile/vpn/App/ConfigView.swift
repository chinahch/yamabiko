// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Subscriptions, raw TOML configuration, and core version info.
struct ConfigView: View {
  @EnvironmentObject private var model: TunnelModel
  @State private var editing = false
  @State private var addingSub = false
  @State private var toast: String?
  @State private var subToDelete: SavedSubscription?

  var body: some View {
    NavigationView {
      ZStack {
        BrandTheme.background.ignoresSafeArea()
        ScrollView {
          VStack(spacing: 16) {
            if let problem = model.problem {
              errorCard(problem)
            }
            subscriptionsSection
            configurationSection
            aboutSection
          }
          .padding(.horizontal, 16)
          .padding(.top, 8)
          .padding(.bottom, 24)
        }
      }
      .navigationTitle("Configuration")
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button {
            addingSub = true
          } label: {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 18, weight: .semibold))
              .foregroundColor(BrandTheme.accent)
          }
          .disabled(model.updatingSubscriptionID != nil)
          .accessibilityLabel(Text("Add subscription"))
        }
      }
      .sheet(isPresented: $editing) { ConfigEditorSheet() }
      .sheet(isPresented: $addingSub) { AddSubscriptionSheet() }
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
            .transition(.opacity)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func errorCard(_ message: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundColor(BrandTheme.danger)
        .font(.system(size: 15))
      Text(verbatim: message)
        .font(.system(size: 13))
        .foregroundColor(BrandTheme.danger)
      Spacer(minLength: 0)
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(BrandTheme.danger.opacity(0.10))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(BrandTheme.danger.opacity(0.25), lineWidth: 0.6)
    )
  }

  private var subscriptionsSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Subscriptions")
          .font(.system(size: 13, weight: .semibold))
          .foregroundColor(.secondary)
          .padding(.leading, 4)
        Spacer()
        if !model.subscriptions.isEmpty {
          MetricPill(text: "\(model.subscriptions.count)", color: BrandTheme.accent)
        }
      }

      if model.subscriptions.isEmpty {
        SurfaceCard {
          VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
              .font(.system(size: 28))
              .foregroundColor(.secondary)
            Text("No subscriptions yet")
              .font(.system(size: 15, weight: .semibold))
            Text("Add a subscription URL or paste it from clipboard to import nodes.")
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
                pasteFromClipboard()
              } label: {
                Label("Paste from clipboard", systemImage: "doc.on.clipboard")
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
        ForEach(model.subscriptions) { sub in
          subscriptionCard(sub)
        }
        Button {
          addingSub = true
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 16))
            Text("Add subscription")
              .font(.system(size: 14, weight: .semibold))
            Spacer()
          }
          .foregroundColor(BrandTheme.accent)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(BrandTheme.card)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .stroke(BrandTheme.border, lineWidth: 0.6)
          )
        }
        .disabled(model.updatingSubscriptionID != nil)
      }

      Text("Add, refresh, or delete subscription links. Updates take effect the next time the tunnel is turned on.")
        .font(.system(size: 12))
        .foregroundColor(.secondary)
        .padding(.horizontal, 4)
    }
  }

  private func subscriptionCard(_ sub: SavedSubscription) -> some View {
    let isActive = model.activeSubscriptionID == sub.id
    let isUpdating = model.updatingSubscriptionID == sub.id
    return SurfaceCard(padding: 14) {
      HStack(spacing: 12) {
        ZStack {
          Circle()
            .fill((isActive ? BrandTheme.connected : BrandTheme.accent).opacity(0.15))
            .frame(width: 38, height: 38)
          Image(systemName: isActive ? "checkmark.shield.fill" : "link")
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(isActive ? BrandTheme.connected : BrandTheme.accent)
        }

        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(verbatim: sub.name)
              .font(.system(size: 15, weight: .semibold))
              .lineLimit(1)
            if isActive {
              MetricPill(text: NSLocalizedString("Active", comment: ""), color: BrandTheme.connected)
            }
          }
          Text(verbatim: subSubtitle(sub))
            .font(.system(size: 12))
            .foregroundColor(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if isUpdating {
          ProgressView()
            .frame(width: 32, height: 32)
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
              .foregroundColor(BrandTheme.accent)
              .frame(width: 32, height: 32)
              .background(Circle().fill(BrandTheme.accent.opacity(0.12)))
          }
          .buttonStyle(.plain)
          .disabled(model.updatingSubscriptionID != nil)
        }

        Button {
          subToDelete = sub
        } label: {
          Image(systemName: "trash")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(BrandTheme.danger)
            .frame(width: 32, height: 32)
            .background(Circle().fill(BrandTheme.danger.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .disabled(isUpdating)
      }
    }
  }

  private var configurationSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Configuration File")
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(.secondary)
        .padding(.leading, 4)

      SurfaceCard(padding: 0) {
        VStack(spacing: 0) {
          Button {
            editing = true
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "doc.text.fill")
                .font(.system(size: 16))
                .foregroundColor(BrandTheme.accent)
                .frame(width: 28)
              VStack(alignment: .leading, spacing: 2) {
                Text("Edit the configuration")
                  .font(.system(size: 15, weight: .medium))
                  .foregroundColor(.primary)
                Text(String(format: NSLocalizedString("TOML · %lld nodes", comment: ""), model.parsedNodes.count))
                  .font(.system(size: 12))
                  .foregroundColor(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
          }

          Divider().padding(.leading, 56)

          Button {
            pasteFromClipboard()
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 16))
                .foregroundColor(BrandTheme.connecting)
                .frame(width: 28)
              Text("Paste a configuration")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.primary)
              Spacer()
              Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
          }
        }
      }

      Text("Servers' links, the address of a subscription, or yamabiko's own configuration for the adapter mode. A change takes effect the next time the tunnel is turned on.")
        .font(.system(size: 12))
        .foregroundColor(.secondary)
        .padding(.horizontal, 4)
    }
  }

  private var aboutSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("About")
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(.secondary)
        .padding(.leading, 4)

      SurfaceCard(padding: 14) {
        HStack {
          Image(systemName: "cpu")
            .font(.system(size: 15))
            .foregroundColor(.secondary)
          Text("Core Version")
            .font(.system(size: 14))
          Spacer()
          Text(verbatim: model.version)
            .font(.system(size: 12, design: .monospaced))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
      }
    }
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
          Button("Add") {
            submit()
          }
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

/// Full-screen monospace TOML configuration editor sheet.
struct ConfigEditorSheet: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationView {
      TextEditor(text: $model.config)
        .font(.system(.footnote, design: .monospaced))
        .disableAutocorrection(true)
        .textInputAutocapitalization(.never)
        .padding(.horizontal, 8)
        .navigationTitle("Configuration")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .navigationBarLeading) {
            Button {
              UIPasteboard.general.string = model.config
              BrandTheme.hapticTap()
            } label: {
              Image(systemName: "doc.on.doc")
            }
            .accessibilityLabel(Text("Copy all"))
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              model.save()
              dismiss()
            }
          }
        }
    }
    .navigationViewStyle(.stack)
  }
}
