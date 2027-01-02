// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Full-screen QR scanner sheet backed by AVCaptureSession with graceful fallback
/// when camera access is unavailable or denied.
struct QRScannerSheet: View {
  @Environment(\.dismiss) private var dismiss
  var onScan: (String) -> Void

  @State private var torchOn = false
  @State private var authStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
  @State private var cameraUnavailable = false
  @State private var scannedOnce = false

  var body: some View {
    NavigationView {
      ZStack {
        Color.black.ignoresSafeArea()

        if authStatus == .authorized && !cameraUnavailable {
          CameraQRPreview(torchOn: $torchOn) { code in
            guard !scannedOnce else { return }
            scannedOnce = true
            BrandTheme.hapticSuccess()
            onScan(code)
            dismiss()
          } onUnavailable: {
            cameraUnavailable = true
          }
          .ignoresSafeArea()

          // Viewfinder reticle
          VStack {
            Spacer()
            RoundedRectangle(cornerRadius: 20, style: .continuous)
              .stroke(Color.white.opacity(0.85), lineWidth: 2.5)
              .frame(width: 240, height: 240)
              .shadow(color: Color.black.opacity(0.45), radius: 10)
            Text("Align QR code within the frame")
              .font(.system(size: 13, weight: .medium))
              .foregroundColor(.white.opacity(0.9))
              .padding(.top, 16)
            Spacer()
            bottomActions
          }
          .padding(.bottom, 28)
        } else {
          VStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder")
              .font(.system(size: 48))
              .foregroundColor(.white.opacity(0.75))
            Text(cameraUnavailable ? "Camera is unavailable" : "Camera access required")
              .font(.system(size: 17, weight: .semibold))
              .foregroundColor(.white)
            Text("Allow camera permission in Settings to scan node links, subscriptions, or mesh invitations — or paste from clipboard.")
              .font(.system(size: 13))
              .foregroundColor(.white.opacity(0.7))
              .multilineTextAlignment(.center)
              .padding(.horizontal, 36)
            if authStatus == .denied || authStatus == .restricted {
              Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                  UIApplication.shared.open(url)
                }
              } label: {
                Text("Open Settings")
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundColor(.white)
                  .padding(.horizontal, 20)
                  .padding(.vertical, 10)
                  .background(Capsule().fill(Color.white.opacity(0.2)))
              }
            }
            bottomActions
              .padding(.top, 8)
          }
        }
      }
      .navigationTitle("Scan QR Code")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
            .foregroundColor(.white)
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          if authStatus == .authorized && !cameraUnavailable {
            Button {
              torchOn.toggle()
            } label: {
              Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                .foregroundColor(.white)
            }
          }
        }
      }
      .onAppear {
        if authStatus == .notDetermined {
          AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
              authStatus = granted ? .authorized : .denied
            }
          }
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private var bottomActions: some View {
    Button {
      if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
        !text.isEmpty
      {
        BrandTheme.hapticTap()
        onScan(text)
        dismiss()
      }
    } label: {
      Label("Paste from clipboard", systemImage: "doc.on.clipboard")
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
    }
  }
}

private struct CameraQRPreview: UIViewControllerRepresentable {
  @Binding var torchOn: Bool
  var onCode: (String) -> Void
  var onUnavailable: () -> Void

  func makeUIViewController(context: Context) -> ScannerViewController {
    let vc = ScannerViewController()
    vc.onCode = onCode
    vc.onUnavailable = onUnavailable
    return vc
  }

  func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {
    uiViewController.setTorch(torchOn)
  }
}

private final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  var onCode: ((String) -> Void)?
  var onUnavailable: (() -> Void)?

  private let session = AVCaptureSession()
  private var previewLayer: AVCaptureVideoPreviewLayer?
  private var videoDevice: AVCaptureDevice?
  private var configured = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    configureSession()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer?.frame = view.bounds
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    if configured && !session.isRunning {
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        self?.session.startRunning()
      }
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    setTorch(false)
    if session.isRunning {
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        self?.session.stopRunning()
      }
    }
  }

  func setTorch(_ on: Bool) {
    guard let device = videoDevice, device.hasTorch else { return }
    do {
      try device.lockForConfiguration()
      device.torchMode = on ? .on : .off
      device.unlockForConfiguration()
    } catch {}
  }

  private func configureSession() {
    guard let device = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device),
      session.canAddInput(input)
    else {
      DispatchQueue.main.async { [weak self] in self?.onUnavailable?() }
      return
    }
    videoDevice = device
    session.addInput(input)

    let output = AVCaptureMetadataOutput()
    guard session.canAddOutput(output) else {
      DispatchQueue.main.async { [weak self] in self?.onUnavailable?() }
      return
    }
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    if output.availableMetadataObjectTypes.contains(.qr) {
      output.metadataObjectTypes = [.qr]
    }

    let preview = AVCaptureVideoPreviewLayer(session: session)
    preview.videoGravity = .resizeAspectFill
    preview.frame = view.bounds
    view.layer.addSublayer(preview)
    previewLayer = preview
    configured = true

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      self?.session.startRunning()
    }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
      let value = obj.stringValue,
      !value.isEmpty
    else { return }
    session.stopRunning()
    onCode?(value)
  }
}

/// High-contrast QR code display & share sheet generated offline via CoreImage.
struct QRCodeSheet: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  let content: String

  @State private var showingShare = false
  @State private var toast: String?

  var body: some View {
    NavigationView {
      VStack(spacing: 20) {
        Spacer(minLength: 10)

        Text(verbatim: title)
          .font(.system(size: 18, weight: .bold))
          .multilineTextAlignment(.center)
          .padding(.horizontal, 20)

        if let image = generateQRCode(from: content) {
          Image(uiImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .frame(width: 230, height: 230)
            .padding(18)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
        } else {
          Text("Unable to generate QR code")
            .foregroundColor(.secondary)
        }

        Text(verbatim: content)
          .font(.system(size: 11, design: .monospaced))
          .foregroundColor(.secondary)
          .lineLimit(3)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 24)
          .textSelection(.enabled)

        HStack(spacing: 12) {
          Button {
            UIPasteboard.general.string = content
            BrandTheme.hapticSuccess()
            toast = NSLocalizedString("Copied link", comment: "")
            Task {
              try? await Task.sleep(nanoseconds: 2_000_000_000)
              toast = nil
            }
          } label: {
            Label("Copy Link", systemImage: "doc.on.doc")
              .font(.system(size: 14, weight: .semibold))
              .frame(maxWidth: .infinity)
              .padding(.vertical, 12)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BrandTheme.subtleSurface))
          }

          Button {
            showingShare = true
          } label: {
            Label("Share", systemImage: "square.and.arrow.up")
              .font(.system(size: 14, weight: .semibold))
              .foregroundColor(.white)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 12)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BrandTheme.accent))
          }
        }
        .padding(.horizontal, 24)

        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(BrandTheme.background)
      .navigationTitle("QR Code")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
      .sheet(isPresented: $showingShare) {
        ActivityShareSheet(items: [content])
      }
      .safeAreaInset(edge: .bottom) {
        if let toast {
          ToastBanner(message: toast)
            .padding(.bottom, 12)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func generateQRCode(from string: String) -> UIImage? {
    let context = CIContext()
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(string.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let transformed = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
    guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else { return nil }
    return UIImage(cgImage: cgImage)
  }
}
