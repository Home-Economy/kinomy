import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Renders a string as a crisp QR code.
struct QRCodeImage: View {
  let value: String

  var body: some View {
    if let image = Self.render(value) {
      Image(uiImage: image)
        .interpolation(.none)
        .resizable()
        .scaledToFit()
        .accessibilityLabel("Invite QR code")
    }
  }

  static func render(_ value: String) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(value.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
          let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
    return UIImage(cgImage: cg)
  }
}

/// Full-screen camera that reports the first QR code it sees.
struct QRScannerView: View {
  var title = "Scan the invite code"
  let onFound: (String) -> Void
  let onCancel: () -> Void

  var body: some View {
    ZStack(alignment: .top) {
      CameraQRView(onFound: onFound).ignoresSafeArea()
      RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        .stroke(Theme.text.opacity(0.9), lineWidth: 3)
        .frame(width: 250, height: 250)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
      HStack {
        Text(title).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
        Spacer()
        Button(action: onCancel) {
          Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
            .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
            .background(Theme.surface.opacity(0.8), in: Circle())
        }
        .accessibilityLabel("Close")
      }
      .padding(Theme.Spacing.xl)
    }
    .background(Color.black)
  }
}

private struct CameraQRView: UIViewControllerRepresentable {
  let onFound: (String) -> Void

  func makeUIViewController(context: Context) -> ScannerController {
    let vc = ScannerController()
    vc.onFound = onFound
    return vc
  }

  func updateUIViewController(_ vc: ScannerController, context: Context) {}

  final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var reported = false

    override func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .black
      guard let device = AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input) else { return }
      session.addInput(input)
      let output = AVCaptureMetadataOutput()
      guard session.canAddOutput(output) else { return }
      session.addOutput(output)
      output.setMetadataObjectsDelegate(self, queue: .main)
      output.metadataObjectTypes = [.qr]
      let layer = AVCaptureVideoPreviewLayer(session: session)
      layer.videoGravity = .resizeAspectFill
      view.layer.addSublayer(layer)
      preview = layer
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      let session = session
      DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      session.stopRunning()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
      guard !reported, let code = objects.first as? AVMetadataMachineReadableCodeObject, let value = code.stringValue else { return }
      reported = true
      Haptics.success()
      onFound?(value)
    }
  }
}
