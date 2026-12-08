import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Renders a string as a crisp QR code, cached by value with a shared CIContext
/// so periodic countdown views never re-rasterize the same QR bitmap.
struct QRCodeImage: View {
  let value: String

  private static let context = CIContext()
  private static let cache: NSCache<NSString, UIImage> = {
    let c = NSCache<NSString, UIImage>()
    c.countLimit = 24
    return c
  }()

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
    let key = value as NSString
    if let hit = cache.object(forKey: key) { return hit }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(value.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage,
          let cg = context.createCGImage(output, from: output.extent) else { return nil }
    let img = UIImage(cgImage: cg)
    cache.setObject(img, forKey: key)
    return img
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
    private let sessionQueue = DispatchQueue(label: "com.jiayangchen.kinomy.qr-camera", qos: .userInitiated)
    private var configured = false
    private var preview: AVCaptureVideoPreviewLayer?
    private var reported = false

    override func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .black
      let layer = AVCaptureVideoPreviewLayer(session: session)
      layer.videoGravity = .resizeAspectFill
      view.layer.addSublayer(layer)
      preview = layer

      sessionQueue.async { [weak self] in
        guard let self else { return }
        self.session.beginConfiguration()
        defer { self.session.commitConfiguration() }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              self.session.canAddInput(input) else { return }
        self.session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard self.session.canAddOutput(output) else { return }
        self.session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        self.configured = true
      }
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      sessionQueue.async { [weak self] in
        guard let self, self.configured, !self.session.isRunning else { return }
        self.session.startRunning()
      }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      sessionQueue.async { [weak self] in
        guard let self, self.session.isRunning else { return }
        self.session.stopRunning()
      }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
      guard !reported, let code = objects.first as? AVMetadataMachineReadableCodeObject, let value = code.stringValue else { return }
      reported = true
      Haptics.success()
      onFound?(value)
    }
  }
}
