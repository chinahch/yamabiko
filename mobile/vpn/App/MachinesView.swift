// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// One's own machines, and what others have shared: how far each is, and what
/// there is on it, a tap away.
struct MachinesView: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.openURL) private var openURL
  @State private var leaving = false
  @State private var copied: String?

  var body: some View {
    NavigationView {
      ZStack {
        BrandTheme.background.ignoresSafeArea()
        ScrollView {
          VStack(spacing: 16) {
            if let problem = model.problem {
              HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundColor(BrandTheme.danger)
                Text(verbatim: problem)
                  .font(.system(size: 13))
                  .foregroundColor(BrandTheme.danger)
                Spacer(minLength: 0)
              }
              .padding(12)
              .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .fill(BrandTheme.danger.opacity(0.10))
              )
            }

            if model.connected {
              own
              ForEach(model.network.shared ?? []) { share in
                shared(share)
              }
            } else {
              SurfaceCard {
                VStack(spacing: 12) {
                  ZStack {
                    Circle()
                      .fill(BrandTheme.accent.opacity(0.14))
                      .frame(width: 52, height: 52)
                    Image(systemName: "network")
                      .font(.system(size: 22, weight: .semibold))
                      .foregroundColor(BrandTheme.accent)
                  }
                  Text("The tunnel is off.")
                    .font(.system(size: 16, weight: .semibold))
                  Text("To add this phone, scan the code on another machine with the camera, or tap + and paste its line.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                  Button {
                    BrandTheme.hapticTap()
                    Task { await model.connect() }
                  } label: {
                    Text("Turn it on")
                      .font(.system(size: 14, weight: .semibold))
                      .foregroundColor(.white)
                      .padding(.horizontal, 22)
                      .padding(.vertical, 10)
                      .background(Capsule().fill(BrandTheme.accent))
                  }
                  .disabled(model.busy || model.config.isEmpty || model.changing)
                  .opacity((model.busy || model.config.isEmpty || model.changing) ? 0.5 : 1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
              }
            }
          }
          .padding(.horizontal, 16)
          .padding(.top, 8)
          .padding(.bottom, 24)
        }
      }
      .navigationTitle("Machines")
      .toolbar {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
          Button {
            model.invitation = Invitation(line: "")
          } label: {
            Image(systemName: "plus.circle.fill")
              .font(.system(size: 18, weight: .semibold))
              .foregroundColor(BrandTheme.accent)
          }
          .accessibilityLabel(Text("Join"))
          if model.network.state == "in" {
            Menu {
              Button("Leave network", role: .destructive) { leaving = true }
            } label: {
              Image(systemName: "ellipsis.circle")
                .foregroundColor(.primary)
            }
          }
        }
      }
      .confirmationDialog("Leave the network?", isPresented: $leaving, titleVisibility: .visible) {
        Button("Leave network", role: .destructive) { Task { await model.leave() } }
      } message: {
        Text("This phone will need a new invitation to return.")
      }
      .safeAreaInset(edge: .bottom) {
        if let copied {
          ToastBanner(message: String(format: NSLocalizedString("Copied: %@", comment: ""), copied))
            .padding(.bottom, 10)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  @ViewBuilder private var own: some View {
    switch model.network.state {
    case "in":
      if model.network.machines.isEmpty {
        SurfaceCard {
          HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
              .foregroundColor(.secondary)
            Text("No other machines yet.")
              .font(.system(size: 14))
              .foregroundColor(.secondary)
          }
        }
      } else {
        ForEach(model.network.machines) { machine in
          machineCard(machine)
        }
      }
    case "coming":
      SurfaceCard {
        HStack(spacing: 12) {
          ProgressView()
          VStack(alignment: .leading, spacing: 2) {
            Text("Joining …")
              .font(.system(size: 14, weight: .semibold))
            Text("An invitation is for one machine and valid for a day. If this one fails, request another.")
              .font(.system(size: 11))
              .foregroundColor(.secondary)
          }
          Spacer()
          Button("Cancel") { Task { await model.leave() } }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(BrandTheme.danger)
        }
      }
    case "none":  // not heard yet
      SurfaceCard {
        HStack(spacing: 10) {
          ProgressView()
          Text("Connecting …")
            .font(.system(size: 14))
            .foregroundColor(.secondary)
        }
      }
    case "out":
      SurfaceCard {
        VStack(alignment: .leading, spacing: 10) {
          Text("This phone was removed from the network.")
            .font(.system(size: 14))
          Button("Join again") { Task { await model.leave() } }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(BrandTheme.accent)
        }
      }
    case "late":
      SurfaceCard {
        VStack(alignment: .leading, spacing: 8) {
          Text("This invitation is no longer valid.")
            .font(.system(size: 14, weight: .semibold))
          Text("It was used, has expired or was withdrawn. Request another.")
            .font(.system(size: 12))
            .foregroundColor(.secondary)
          Button("Join again") { Task { await model.leave() } }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(BrandTheme.accent)
        }
      }
    default:
      if (model.network.shared ?? []).isEmpty {
        SurfaceCard {
          VStack(spacing: 10) {
            Image(systemName: "qrcode.viewfinder")
              .font(.system(size: 28))
              .foregroundColor(BrandTheme.accent)
            Text("Scan the code on another machine with the camera, or paste its line.")
              .font(.system(size: 12))
              .foregroundColor(.secondary)
              .multilineTextAlignment(.center)
            Button {
              model.invitation = Invitation(line: "")
            } label: {
              Text("Join")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .background(Capsule().fill(BrandTheme.accent))
            }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 6)
        }
      }
    }
  }

  private func machineCard(_ machine: Machine, footer: String? = nil, shareToRemove: Mesh.Share? = nil) -> some View {
    let online = machine.ms != nil
    let things = (model.things[machine.name] ?? []).filter { $0.known || !machine.own }
    return SurfaceCard(padding: 14) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          Circle()
            .fill(online ? BrandTheme.connected : Color.secondary.opacity(0.4))
            .frame(width: 9, height: 9)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: machine.name)
              .font(.system(size: 16, weight: .bold))
            if !machine.about.isEmpty {
              Text(verbatim: machine.about)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
            }
          }
          Spacer()
          if let ms = machine.ms, ms > 0 {
            MetricPill(text: "\(max(1, Int(ms.rounded()))) ms", color: BrandTheme.rttColor(ms))
          } else if !online {
            MetricPill(text: NSLocalizedString("Offline", comment: ""), color: .secondary)
          }
        }

        if online {
          if !things.isEmpty {
            Divider()
            ForEach(things) { thing in
              Button {
                open(thing, on: machine)
              } label: {
                HStack(spacing: 10) {
                  Image(systemName: thing.symbol)
                    .font(.system(size: 14))
                    .foregroundColor(BrandTheme.accent)
                    .frame(width: 24)
                  Text(verbatim: thing.name)
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                  Spacer()
                  Text(verbatim: String(thing.port))
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
              }
            }
          }
          if let exit = model.exit(at: machine.name) {
            Divider()
            Toggle(isOn: goesOut(by: exit)) {
              Label("Use as exit", systemImage: "arrow.up.right")
                .font(.system(size: 14, weight: .medium))
            }
            .tint(BrandTheme.connected)
            .disabled(model.busy || model.inUse == exit && !model.mayBeDirect)
          } else if things.isEmpty {
            Text("Nothing to open")
              .font(.system(size: 12))
              .foregroundColor(.secondary)
          }
        }

        if let footer {
          Text(verbatim: footer)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
        }
        if let shareToRemove {
          Divider()
          Button(role: .destructive) {
            Task { await model.drop(share: shareToRemove.id) }
          } label: {
            Text("Remove this share")
              .font(.system(size: 13, weight: .semibold))
              .foregroundColor(BrandTheme.danger)
          }
        }
      }
    }
  }

  @ViewBuilder private func shared(_ share: Mesh.Share) -> some View {
    let machines = (share.machines ?? []).map { Machine($0) }
    if share.state == "in" {
      ForEach(machines) { machine in
        machineCard(
          machine,
          footer: machine.id == machines.last?.id ? NSLocalizedString("Shared by others", comment: "") : nil,
          shareToRemove: machine.id == machines.last?.id ? share : nil
        )
      }
    } else {
      SurfaceCard(padding: 14) {
        VStack(alignment: .leading, spacing: 8) {
          switch share.state {
          case "out":
            Text("No longer shared").font(.system(size: 14)).foregroundColor(.secondary)
          case "late":
            Text("This share was used, has expired or was withdrawn.").font(.system(size: 13)).foregroundColor(.secondary)
          case "off":
            Text(verbatim: share.error ?? "").font(.system(size: 13)).foregroundColor(.secondary)
          default:
            HStack(spacing: 10) {
              ProgressView()
              Text("Connecting …").font(.system(size: 14))
            }
          }
          Button(role: .destructive) {
            Task { await model.drop(share: share.id) }
          } label: {
            Text("Remove this share")
              .font(.system(size: 13, weight: .semibold))
              .foregroundColor(BrandTheme.danger)
          }
        }
      }
    }
  }

  private func goesOut(by exit: String) -> Binding<Bool> {
    Binding(
      get: { model.inUse == exit },
      set: { on in Task { await model.move(to: on ? exit : "") } })
  }

  /// Opens it in the application the phone has for it; where there is none its
  /// address is copied.
  private func open(_ thing: Thing, on machine: Machine) {
    let address = "\(machine.host):\(thing.port)"
    guard let url = thing.url(on: machine.host) else {
      copy(address)
      return
    }
    openURL(url) { accepted in
      if !accepted { copy(address) }
    }
  }

  private func copy(_ text: String) {
    UIPasteboard.general.string = text
    copied = text
    BrandTheme.hapticTap()
    Task {
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      if copied == text { copied = nil }
    }
  }
}

/// Asks for the line of an invitation or a share, and what this phone is to be
/// called there.
struct JoinView: View {
  @EnvironmentObject private var model: TunnelModel
  @Environment(\.dismiss) private var dismiss
  @State private var line: String
  @State private var name: String
  @State private var joining = false

  init(line: String) {
    _line = State(initialValue: line)
    _name = State(initialValue: JoinView.nameOfPhone)
  }

  var body: some View {
    NavigationView {
      Form {
        Section {
          TextEditor(text: $line)
            .frame(minHeight: 72)
            .font(.system(.footnote, design: .monospaced))
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
          Button("Paste") {
            if let text = UIPasteboard.general.string {
              line = text
            }
          }
        } footer: {
          Text("An invitation from one of your machines, or what somebody has shared with you.")
        }
        Section("Name of this phone") {
          TextField("phone", text: $name)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
        }
        if let problem = model.problem {
          Section {
            Text(verbatim: problem)
              .font(.footnote)
              .foregroundColor(BrandTheme.danger)
          }
        }
      }
      .disabled(joining)
      .navigationTitle("Join")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          if joining {
            ProgressView()
          } else {
            Button("Join") { join() }.disabled(!ready)
          }
        }
      }
    }
    .navigationViewStyle(.stack)
    .interactiveDismissDisabled(joining)
  }

  private var ready: Bool {
    Invitation.isOne(line) && JoinView.isName(name)
  }

  private func join() {
    joining = true
    Task {
      let joined = await model.join(
        line.trimmingCharacters(in: .whitespacesAndNewlines), as: name)
      joining = false
      if joined { dismiss() }
    }
  }

  /// A name is a part of an address: letters, digits and "-".
  private static func isName(_ text: String) -> Bool {
    text.range(of: "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
  }

  private static var nameOfPhone: String {
    let named = UIDevice.current.name.lowercased()
      .map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
    let name = String(named).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return isName(name) ? name : "phone"
  }
}
