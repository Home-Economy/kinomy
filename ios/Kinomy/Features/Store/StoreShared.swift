import SwiftUI

/// The store screen's data; StoreView reloads it on realtime events.
@MainActor
@Observable
final class StoreModel {
  private(set) var data: StoreSnapshot?
  var error: String?

  func load(_ app: AppModel) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      let result: StoreSnapshot = try await app.api.call("store", ["family_id": familyId])
      withAnimation(.snappy) { data = result }
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }
}

/// An item's picture: its photo (private, loaded through the API), else its sticker, else its emoji, else a bag.
struct ItemArt: View {
  @Environment(AppModel.self) private var app
  let item: StoreItem
  var emojiSize: CGFloat = 44
  @State private var image: UIImage?

  private var cacheKey: String? {
    guard let path = item.photoPath else { return nil }
    let bucket = emojiSize <= 28 ? 200 : 480
    return "item|\(item.itemId)|\(path)|\(bucket)"
  }

  var body: some View {
    let shown = image ?? cacheKey.flatMap { PhotoCache.shared.cachedImage(forKey: $0) }
    ZStack {
      Theme.surface2
      if let shown {
        Image(uiImage: shown).resizable().scaledToFill()
      } else if let sticker = Stickers.find(item.icon) {
        GeometryReader { geo in
          Image(sticker.imageName).resizable().scaledToFit()
            .frame(width: geo.size.width * 0.78, height: geo.size.height * 0.78)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      } else if let emoji = item.emoji, !emoji.isEmpty {
        Text(emoji).font(.system(size: emojiSize))
      } else {
        Image(systemName: "bag.fill").font(.system(size: emojiSize * 0.6)).foregroundStyle(Theme.muted)
      }
    }
    .clipped()
    .accessibilityHidden(true)
    .task(id: item.photoPath) {
      guard let key = cacheKey, let familyId = app.selectedFamilyId else {
        image = nil
        return
      }
      if let hit = PhotoCache.shared.cachedImage(forKey: key) {
        image = hit
        return
      }
      let maxPx = emojiSize <= 28 ? 200 : 480
      image = await PhotoCache.shared.image(forKey: key, maxPixelSize: maxPx) {
        try await app.api.itemPhoto(familyId: familyId, itemId: item.itemId)
      }
    }
  }
}

/// One item in a grid: picture, name, price, how many are left.
struct ItemTile: View {
  let item: StoreItem
  var badge = 0
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 0) {
        Color.clear.aspectRatio(1, contentMode: .fit)
          .overlay { ItemArt(item: item) }
          .clipped()
        VStack(alignment: .leading, spacing: 2) {
          Text(item.name).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
          HStack(alignment: .firstTextBaseline) {
            Text(Money.format(item.priceCents)).font(Theme.body(15, weight: .semibold))
              .foregroundStyle(Theme.accentText).monospacedDigit()
            Spacer(minLength: 4)
            if let stock = item.stock {
              Text(stock == 0 ? "Sold out" : "\(stock) left").font(Theme.body(12, weight: .medium))
                .foregroundStyle(stock == 0 ? Theme.loss : Theme.muted)
            }
          }
        }
        .padding(Theme.Spacing.m)
      }
      .background(Theme.surface)
      .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
      .overlay(alignment: .topTrailing) {
        if badge > 0 {
          Text("\(badge)").font(Theme.body(14, weight: .bold)).foregroundStyle(Theme.onAccent)
            .frame(minWidth: 28, minHeight: 28).padding(.horizontal, 4)
            .background(Theme.accent, in: Capsule())
            .padding(Theme.Spacing.s)
            .transition(.scale.combined(with: .opacity))
        }
      }
    }
    .buttonStyle(CardPressStyle())
    .disabled(item.soldOut)
    .opacity(item.soldOut ? 0.45 : 1)
    .accessibilityLabel("\(item.name), \(Money.format(item.priceCents))")
  }
}

/// A receipt or cart line's picture at row size: its sticker, else its emoji, else a dot.
struct LineArt: View {
  let icon: String?
  let emoji: String?
  var size: CGFloat = 20

  var body: some View {
    Group {
      if let sticker = Stickers.find(icon) {
        Image(sticker.imageName).resizable().scaledToFit().frame(width: size, height: size)
      } else {
        Text(emoji ?? "•").font(.system(size: size))
      }
    }
    .accessibilityHidden(true)
  }
}

struct SaleIcon: View {
  let sale: StoreSale
  var body: some View {
    Group {
      if let line = sale.artLine {
        LineArt(icon: line.icon, emoji: line.emoji, size: 22)
      } else {
        Image(systemName: "bag.fill").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accentText)
      }
    }
    .frame(width: Theme.Size.iconCircle, height: Theme.Size.iconCircle)
    .background(Theme.surface2, in: Circle())
    .accessibilityHidden(true)
  }
}

/// A sale in a list. The subtitle defaults to its status and when.
struct SaleRow<Trailing: View>: View {
  let sale: StoreSale
  var subtitle: String?
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      SaleIcon(sale: sale)
      VStack(alignment: .leading, spacing: 2) {
        Text(sale.title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
        Text(subtitle ?? "\(sale.status.label) · \((sale.paidAt ?? sale.createdAt).formatted(.relative(presentation: .named)))")
          .font(Theme.body(13)).foregroundStyle(sale.status == .toHandOver && subtitle == nil ? Theme.caramel : Theme.muted)
          .lineLimit(1)
      }
      Spacer(minLength: Theme.Spacing.s)
      trailing
    }
    .frame(minHeight: Theme.Size.minTouch)
    .contentShape(Rectangle())
  }
}

extension SaleRow where Trailing == SaleAmount {
  init(sale: StoreSale, subtitle: String? = nil) {
    self.init(sale: sale, subtitle: subtitle) { SaleAmount(sale: sale) }
  }
}

struct SaleAmount: View {
  let sale: StoreSale
  var body: some View {
    Text(Money.format(sale.totalCents))
      .font(Theme.body(16, weight: .semibold)).monospacedDigit()
      .foregroundStyle(sale.status == .refunded ? Theme.muted : Theme.text)
      .strikethrough(sale.status == .refunded)
  }
}

/// The big ✓ after a purchase.
struct StoreReceipt: View {
  let sale: StoreSale
  var title = "Paid"
  var note: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var shownAmount = 0
  @State private var appeared = false

  var body: some View {
    VStack(spacing: Theme.Spacing.m) {
      ZStack {
        CelebrationBurst(primaryColor: Theme.gain)
          .frame(width: 240, height: 240)
        PulseRings(color: Theme.gain, size: 84)
        Image(systemName: "checkmark").font(.system(size: 38, weight: .bold)).foregroundStyle(Theme.gain)
          .frame(width: 84, height: 84).background(Theme.gain.opacity(0.15), in: Circle())
          .scaleEffect(appeared ? 1 : 0.4)
          .opacity(appeared ? 1 : 0)
          .symbolEffect(.bounce, value: sale.saleId)
      }
      .frame(height: 120)
      Text(title).sectionLabel()
      BalanceText(cents: shownAmount, size: 48)
      Text(sale.title).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
      if let note {
        Text(note).font(Theme.body(15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      }
    }
    .frame(maxWidth: .infinity)
    .task(id: sale.saleId) {
      Haptics.success()
      if reduceMotion {
        appeared = true
        shownAmount = sale.totalCents
        return
      }
      withAnimation(KinomyMotion.bouncy) { appeared = true }
      try? await Task.sleep(for: .milliseconds(80))
      withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { shownAmount = sale.totalCents }
    }
  }
}

extension AppModel {
  /// A QR pay code for the register (asks for the PIN). nil if cancelled.
  func createPayCode(pins: PinCoordinator) async throws -> PayCode? {
    guard let familyId = selectedFamilyId, let me = current else { return nil }
    return try await pins.withPin(membershipId: me.membershipId, title: "Show a code to pay at the store") { pin in
      try await self.api.call("create_pay_code", ["family_id": familyId, "pin": pin])
    }
  }
}
