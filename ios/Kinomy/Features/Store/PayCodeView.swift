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
          TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = max(0, Int(code.expiresAt.timeIntervalSince(context.date).rounded(.up)))
            VStack(spacing: Theme.Spacing.l) {
              VStack(spacing: Theme.Spacing.l) {
                HStack(spacing: Theme.Spacing.m) {
                  Avatar(name: app.home?.me.displayName ?? "", size: 44)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(app.home?.me.displayName ?? "").font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Cash \(Money.format(app.home?.balances.cashCents ?? 0))")
                      .font(Theme.body(13)).foregroundStyle(Theme.muted).monospacedDigit()
                  }
                  Spacer()
                  CountdownRing(left: left, total: 60)
                }
                QRCodeImage(value: "kinomy://pay?code=\(code.code)")
                  .padding(Theme.Spacing.l)
                  .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                  .frame(maxWidth: 280)
                  .opacity(left == 0 ? 0.15 : 1)
                  .blur(radius: left == 0 ? 6 : 0)
              }
              .padding(Theme.Spacing.xl)
              .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

              if left > 0 {
                NoticeBanner(icon: "storefront.fill", text: "Show this to the parent at the register. It works once.", color: Theme.accentText)
              } else {
                NoticeBanner(icon: "clock.badge.xmark", text: "This code expired. Make a new one to pay.", color: Theme.loss)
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

/// Seconds left on the pay code, as a draining ring.
private struct CountdownRing: View {
  let left: Int
  let total: Int

  var body: some View {
    let ratio = Double(left) / Double(total)
    let color = left == 0 ? Theme.loss : left <= 10 ? Theme.amber : Theme.accentText
    ZStack {
      Circle().stroke(Theme.surface2, lineWidth: 4)
      Circle().trim(from: 0, to: ratio)
        .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 0.5), value: ratio)
      Text("\(left)").font(Theme.body(14, weight: .bold)).foregroundStyle(color).monospacedDigit()
    }
    .frame(width: 44, height: 44)
    .accessibilityLabel("\(left) seconds left")
  }
}
