import AVFoundation
import SwiftUI

struct ScanInviteView: View {
  let onInvite: (String) -> Void

  var body: some View {
    VStack(spacing: 16) {
      Text(
        "On your Mac, open Kage → Settings → iPhone & iPad and choose Add Device. Then point the camera at the code."
      )
      .font(.body)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .padding(.horizontal)
      if QRCodeScanner.isAvailable {
        QRCodeScanner(onCode: onInvite)
          .aspectRatio(1, contentMode: .fit)
          .clipShape(.rect(cornerRadius: 16))
          .padding(.horizontal)
          .accessibilityLabel("Camera viewfinder for the pairing code")
      } else {
        ContentUnavailableView(
          "No Camera", systemImage: "camera",
          description: Text("This device has no camera Kage can use to scan the pairing code."))
      }
      Spacer()
    }
    .padding(.top)
  }
}

struct QRCodeScanner: UIViewRepresentable {
  let onCode: (String) -> Void

  static var isAvailable: Bool { AVCaptureDevice.default(for: .video) != nil }

  func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    context.coordinator.attach(to: view)
    return view
  }

  func updateUIView(_ uiView: PreviewView, context: Context) {
    context.coordinator.onCode = onCode
  }

  static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
    coordinator.stop()
  }

  final class PreviewView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

    nonisolated deinit {}
  }

  @MainActor
  final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: (String) -> Void
    private let session = CaptureSession()
    private var delivered = false

    init(onCode: @escaping (String) -> Void) {
      self.onCode = onCode
    }

    nonisolated deinit {}

    func attach(to view: PreviewView) {
      guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device)
      else { return }
      let output = AVCaptureMetadataOutput()
      session.configure(input: input, output: output)
      output.setMetadataObjectsDelegate(self, queue: .main)
      output.metadataObjectTypes = output.availableMetadataObjectTypes.filter { $0 == .qr }
      view.previewLayer?.videoGravity = .resizeAspectFill
      view.previewLayer?.session = session.session
      session.start()
    }

    func stop() {
      session.stop()
    }

    nonisolated func metadataOutput(
      _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
      from connection: AVCaptureConnection
    ) {
      let codes = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
      MainActor.assumeIsolated {
        guard !delivered, let code = codes.first else { return }
        delivered = true
        session.stop()
        onCode(code)
      }
    }
  }
}

final class CaptureSession: @unchecked Sendable {
  let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "net.ninjaapps.kage.mobile.capture")

  func configure(input: AVCaptureDeviceInput, output: AVCaptureMetadataOutput) {
    session.beginConfiguration()
    if session.canAddInput(input) { session.addInput(input) }
    if session.canAddOutput(output) { session.addOutput(output) }
    session.commitConfiguration()
  }

  func start() {
    queue.async { self.session.startRunning() }
  }

  func stop() {
    queue.async { self.session.stopRunning() }
  }
}
