import SwiftUI

/// The kid's QR pay code for the register: 60 seconds, works once. Switches
/// to the receipt when the register uses it.
struct PayCodeView: View {
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State var code: PayCode
  @State private var sale: StoreSale?
  @State private var error: String?
  @State private var savedBrightness: CGFloat?

  var body: some View {
    NavigationStack {
      VStack(spacing: Theme.Spacing.l) {
        if let sale {
          Spacer()
          StoreReceipt(sale: sale, title: "You paid")
          Spacer()
          Button("Done") { dismiss() }.buttonStyle(.pill)
        } else {
          Text("Show this to the parent at the register.").font(Theme.body(16)).foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
          TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = max(0, Int(code.expiresAt.timeIntervalSince(context.date).rounded(.up)))
            VStack(spacing: Theme.Spacing.l) {
              QRCodeImage(value: "kinomy://pay?code=\(code.code)")
                .padding(Theme.Spacing.l)
                .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .frame(maxWidth: 300)
                .opacity(left == 0 ? 0.15 : 1)
                .blur(radius: left == 0 ? 6 : 0)
              Text(app.home?.me.displayName ?? "").font(Theme.body(20, weight: .semibold)).foregroundStyle(Theme.text)
              if left > 0 {
                ProgressView(value: Double(left), total: 60).tint(Theme.accent).frame(width: 180)
                Text("Works once · \(left)s left").font(Theme.body(14)).foregroundStyle(Theme.muted).monospacedDigit()
              } else {
                Text("This code expired.").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.loss)
                ErrorText(message: error)
                AsyncPillButton(title: "New code") { await newCode() }
              }
            }
          }
          Spacer()
        }
      }
      .padding(Theme.Spacing.xl)
      .screenBackground()
      .navigationTitle(sale == nil ? "Pay at the store" : "")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .pinHost()
    .presentationBackground(Theme.background)
    // Easier to scan with the screen bright.
    .onAppear { savedBrightness = UIScreen.main.brightness; UIScreen.main.brightness = 1 }
    .onDisappear { if let savedBrightness { UIScreen.main.brightness = savedBrightness } }
    .task(id: app.storeVersion) { await checkUsed() }
  }

  private func checkUsed() async {
    guard sale == nil, let familyId = app.selectedFamilyId else { return }
    if let status: PayCodeStatus = try? await app.api.call("pay_code", ["family_id": familyId, "pay_code_id": code.payCodeId]),
       status.status == "used", let s = status.sale {
      withAnimation(.snappy) { sale = s }
    }
  }

  private func newCode() async {
    error = nil
    do {
      if let fresh = try await app.createPayCode(pins: pins) { code = fresh }
    } catch {
      self.error = errorMessage(error)
    }
  }
}
