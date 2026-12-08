import SwiftUI

/// The register: full screen, no tab bar. Leaving needs the parent's PIN, so
/// a kid holding the phone can't wander into Send.
struct RegisterView: View {
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var store = StoreModel()
  @State private var keypad = false
  @State private var cart = RegisterCart()
  @State private var keypadCents = 0
  @State private var bump = 0
  @State private var popTick = 0
  @State private var note = ""
  @State private var checkout: Checkout?

  struct Checkout: Identifiable { let id = UUID(); let args: [String: Any?]; let total: Int }

  private let columns = [GridItem(.adaptive(minimum: 104), spacing: Theme.Spacing.m)]
  private var total: Int { keypad ? keypadCents : cart.total }

  var body: some View {
    VStack(spacing: 0) {
      header
      if keypad { keypadView } else { itemsView }
      chargeBar
    }
    .screenBackground()
    .pinHost()
    .task(id: app.selectedFamilyId) { await store.load(app) }
    .onChange(of: app.storeVersion) { _, _ in Task { await store.load(app) } }
    .onChange(of: store.data?.items) { _, items in if let items { cart.refresh(items) } }
    .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    .interactiveDismissDisabled()
    .sheet(item: $checkout) { c in
      CheckoutView(args: c.args, total: c.total, canTap: NFCReader.isAvailable && (store.data?.hasCards ?? false),
                   onStale: { Task { await store.load(app) } }) {
        checkout = nil
        cart.clear()
        keypadCents = 0
        note = ""
      }
    }
  }

  private var header: some View {
    HStack(spacing: Theme.Spacing.m) {
      Text("Register").font(Theme.display(26)).foregroundStyle(Theme.text)
      Spacer()
      Picker("Mode", selection: $keypad) {
        Text("Items").tag(false)
        Text("Keypad").tag(true)
      }
      .pickerStyle(.segmented)
      .frame(width: 170)
      Button { Task { await close() } } label: {
        Image(systemName: "lock.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
          .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch).background(Theme.surface2, in: Circle())
      }
      .accessibilityLabel("Close register")
    }
    .padding(.horizontal, Theme.Spacing.l)
    .padding(.vertical, Theme.Spacing.s)
  }

  private var itemsView: some View {
    ScrollView {
      if let items = store.data?.items {
        if items.isEmpty {
          EmptyCard(title: "No items yet", text: "Add items in Store → Items, or use the keypad.").padding(Theme.Spacing.l)
        } else {
          LazyVGrid(columns: columns, spacing: Theme.Spacing.m) {
            ForEach(items) { item in
              let inCart = cart.quantity(of: item)
              let left = item.stock.map { $0 - inCart }
              ItemTile(item: StoreItem(itemId: item.itemId, name: item.name, emoji: item.emoji, icon: item.icon, photoPath: item.photoPath,
                                       priceCents: item.priceCents, stock: left, kidCanBuy: item.kidCanBuy, sortOrder: item.sortOrder),
                       badge: inCart) {
                withAnimation(.snappy) { cart.add(item) }
                Haptics.tap()
              }
            }
          }
          .padding(Theme.Spacing.l)
        }
      } else {
        ProgressView().tint(Theme.muted).padding(.top, 80)
      }
      if !cart.isEmpty { cartList.padding(.horizontal, Theme.Spacing.l) }
    }
  }

  private var cartList: some View {
    ListCard {
      ForEach(cart.lines) { line in
        HStack(spacing: Theme.Spacing.m) {
          LineArt(icon: line.item.icon, emoji: line.item.emoji).frame(width: 28)
          Text(line.item.name).font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
          Spacer()
          Stepper("\(line.item.name) ×\(line.quantity)", value: Binding(
            get: { line.quantity }, set: { q in withAnimation(.snappy) { cart.set(line.item, q) } }
          ), in: 0...min(99, line.item.stock ?? 99))
          .labelsHidden()
          Text("\(line.quantity)").font(Theme.body(16, weight: .semibold)).monospacedDigit().frame(minWidth: 22)
            .foregroundStyle(Theme.text)
        }
        .listRow()
      }
    }
  }

  private var keypadView: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Text(Money.format(keypadCents)).font(Theme.display(64))
        .foregroundStyle(keypadCents == 0 ? Theme.muted : Theme.text).monospacedDigit()
        .contentTransition(.numericText(value: Double(keypadCents))).lineLimit(1).minimumScaleFactor(0.4)
        .phaseAnimator([0, 1], trigger: popTick) { view, phase in
          view.scaleEffect(phase == 1 ? 1.045 : 1)
        } animation: { _ in .spring(response: 0.16, dampingFraction: 0.55) }
        .phaseAnimator([0, 1, 2], trigger: bump) { view, phase in
          view.offset(x: phase == 1 ? -9 : phase == 2 ? 7 : 0)
        } animation: { _ in .spring(response: 0.1, dampingFraction: 0.35) }
      TextField("", text: $note, prompt: Text("What's it for? (optional)").foregroundStyle(Theme.muted))
        .multilineTextAlignment(.center).kinomyField()
      Spacer()
      NumberPad(
        bottomLeft: .doubleZero,
        onKey: { key in withAnimation(KinomyMotion.snappy) { apply(key) } },
        onClear: {
          guard keypadCents > 0 else { return }
          withAnimation(KinomyMotion.snappy) { keypadCents = 0; popTick += 1 }
        }
      )
    }
    .padding(.horizontal, Theme.Spacing.xl)
  }

  private var chargeBar: some View {
    Button {
      let args: [String: Any?] = keypad
        ? ["item_ids": nil, "quantities": nil, "amount_cents": keypadCents, "note": note.trimmed.isEmpty ? nil : note.trimmed]
        : cart.args
      checkout = Checkout(args: args, total: total)
    } label: {
      Text(keypad || cart.isEmpty ? "Charge \(Money.format(total))" : "\(cart.count) · Charge \(Money.format(total))")
    }
    .buttonStyle(.pill)
    .disabled(total <= 0)
    .padding(.horizontal, Theme.Spacing.l)
    .padding(.vertical, Theme.Spacing.m)
    .background(Theme.background)
  }

  private func apply(_ key: NumberPad.Key) {
    switch key {
    case .digit(let d):
      guard let next = Money.appendDigit(keypadCents, d, max: 100_000) else {
        bump += 1; Haptics.error(); return
      }
      if next == keypadCents && d == 0 { return }
      keypadCents = next; popTick += 1; Haptics.tap()
    case .doubleZero:
      guard keypadCents > 0, let next = Money.appendDoubleZero(keypadCents, max: 100_000) else {
        if keypadCents > 0 { bump += 1; Haptics.error() }
        return
      }
      keypadCents = next; popTick += 1; Haptics.tap()
    case .delete:
      guard keypadCents > 0 else { return }
      keypadCents = Money.dropDigit(keypadCents); popTick += 1; Haptics.tap()
    case .decimal:
      break
    }
  }

  private func close() async {
    guard let familyId = app.selectedFamilyId, let me = app.current else { return }
    let ok: OKResult? = try? await pins.withPin(membershipId: me.membershipId, title: "Close the register") { pin in
      try await app.api.run("verify_pin", ["family_id": familyId, "pin": pin])
    }
    if ok != nil { dismiss() }
  }
}

/// Taking payment: tap a card, scan the kid's pay code, or send a request and wait.
private struct CheckoutView: View {
  let args: [String: Any?]
  let total: Int
  let canTap: Bool
  let onStale: () -> Void
  let onPaid: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var step: Step = .choose
  @State private var sale: StoreSale?
  @State private var error: String?
  @State private var scanning = false
  /// One key for this whole checkout: a retry after a lost response (another
  /// tap, scan or request) replays the first charge instead of charging twice.
  /// A failed attempt rolls back on the server, so the key stays usable. It's
  /// replaced when a store request ends unpaid (canceled, declined or expired):
  /// that request used the key, so reusing it would be `idempotency_key_reused`.
  @State private var key = APIClient.newIdempotencyKey()
  @State private var reader = NFCReader()

  enum Step { case choose, pick, waiting, paid }

  private var kids: [MemberCard] { (app.home?.members ?? []).filter { $0.role == .kid } }

  var body: some View {
    NavigationStack {
      VStack(spacing: Theme.Spacing.l) {
        switch step {
        case .choose: choose
        case .pick: pick
        case .waiting: waiting
        case .paid:
          if let sale {
            Spacer()
            StoreReceipt(sale: sale, title: "\(sale.kid.displayName) paid")
            Spacer()
            Button("Next sale") { onPaid() }.buttonStyle(.pill)
          }
        }
      }
      .padding(Theme.Spacing.xl)
      .screenBackground()
      .toolbar {
        if step != .paid {
          ToolbarItem(placement: .topBarLeading) {
            Button { Task { await back() } } label: { Image(systemName: step == .choose ? "xmark" : "chevron.left") }
              .foregroundStyle(Theme.text).accessibilityLabel("Back")
          }
        }
      }
    }
    .presentationBackground(Theme.background)
    .interactiveDismissDisabled(step == .waiting || step == .paid)
    .fullScreenCover(isPresented: $scanning) {
      QRScannerView(title: "Scan the kid's pay code") { code in
        scanning = false
        Task { await chargeCode(code) }
      } onCancel: { scanning = false }
    }
    .task(id: app.storeVersion) { await checkRequest() }
    .task(id: sale?.expiresAt) {
      // Check again just after a request expires (the server marks it on read).
      guard step == .waiting, let expires = sale?.expiresAt else { return }
      try? await Task.sleep(for: .seconds(max(1, expires.timeIntervalSinceNow + 1)))
      if !Task.isCancelled { await checkRequest() }
    }
    .task(id: step) {
      // Paid: show the receipt, then start the next sale.
      guard step == .paid else { return }
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { onPaid() }
    }
  }

  private var choose: some View {
    VStack(spacing: Theme.Spacing.m) {
      BalanceText(cents: total, size: 56).padding(.bottom, Theme.Spacing.l)
      ErrorText(message: error)
      if canTap {
        AsyncPillButton(title: "Tap a card") { await tapCard() }
      }
      Button { error = nil; scanning = true } label: {
        Label("Scan pay code", systemImage: "qrcode.viewfinder")
      }
      .buttonStyle(canTap ? .pillSecondary : .pill)
      Button { error = nil; step = .pick } label: {
        Label("Send a request", systemImage: "paperplane.fill")
      }
      .buttonStyle(.pillSecondary)
      Text("The kid opens Home → Pay at the store to show a code.")
        .font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      Spacer()
    }
  }

  private var pick: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text("Who's paying?").sectionLabel()
      ErrorText(message: error)
      ForEach(kids) { kid in
        Button { Task { await request(kid) } } label: {
          HStack(spacing: Theme.Spacing.m) {
            Avatar(name: kid.displayName, size: 44)
            Text(kid.displayName).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
            Spacer()
            Text("$\(kid.handle)").font(Theme.body(14)).foregroundStyle(Theme.muted)
          }
          .padding(Theme.Spacing.m)
          .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
      }
      Spacer()
    }
  }

  private var waiting: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Avatar(name: sale?.kid.displayName ?? "?", size: 72)
      Text("Waiting for \(sale?.kid.displayName ?? "")…").font(Theme.body(20, weight: .semibold)).foregroundStyle(Theme.text)
      Text("They'll get “Pay \(Money.format(total))?” on their phone.").font(Theme.body(15)).foregroundStyle(Theme.muted)
        .multilineTextAlignment(.center)
      ProgressView().tint(Theme.muted)
      Spacer()
      Button("Cancel request") { Task { await back() } }.buttonStyle(.pillSecondary)
    }
  }

  private func cartArgs(_ familyId: String) -> [String: Any?] {
    var a = args
    a["family_id"] = familyId
    a["idempotency_key"] = key
    return a
  }

  private func failed(_ error: Error) {
    self.error = errorMessage(error)
    Haptics.error()
    if let code = (error as? APIError)?.code, ["price_changed", "item_not_found", "out_of_stock"].contains(code) { onStale() }
  }

  private func paid(_ s: StoreSale) {
    withAnimation(.snappy) { sale = s; step = .paid }
  }

  private func tapCard() async {
    guard let familyId = app.selectedFamilyId else { return }
    error = nil
    do {
      let uid = try await reader.readUID(prompt: "Hold the card near the top of the iPhone. \(Money.format(total))")
      var a = cartArgs(familyId)
      a["card_uid"] = uid
      let r: SaleResult = try await app.api.call("register_charge_card", a)
      paid(r.sale)
    } catch let e where e.isNFCCancel {
      return
    } catch {
      failed(error)
    }
  }

  private func chargeCode(_ code: String) async {
    guard let familyId = app.selectedFamilyId else { return }
    var a = cartArgs(familyId)
    a["code"] = code
    do {
      let r: SaleResult = try await app.api.call("register_charge_code", a)
      paid(r.sale)
    } catch {
      failed(error)
    }
  }

  private func request(_ kid: MemberCard) async {
    guard let familyId = app.selectedFamilyId else { return }
    error = nil
    var a = cartArgs(familyId)
    a["kid_id"] = kid.membershipId
    do {
      let r: SaleResult = try await app.api.call("register_request", a)
      withAnimation(.snappy) { sale = r.sale; step = .waiting }
    } catch {
      failed(error)
    }
  }

  /// While waiting: every realtime event might be the kid answering.
  private func checkRequest() async {
    guard step == .waiting, let familyId = app.selectedFamilyId, let s = sale,
          let r: SaleResult = try? await app.api.call("store_sale", ["family_id": familyId, "sale_id": s.saleId]) else { return }
    switch r.sale.status {
    case .awaitingPayment: return
    case .handedOver: paid(r.sale)
    default:
      error = "\(r.sale.kid.displayName)'s request was \(r.sale.status.label.lowercased())."
      sale = nil
      key = APIClient.newIdempotencyKey()
      step = .choose
      Haptics.error()
    }
  }

  private func back() async {
    switch step {
    case .choose: dismiss()
    case .pick: step = .choose
    case .waiting:
      // Cancel can lose a race with the kid paying: then show the receipt.
      if let s = sale, let familyId = app.selectedFamilyId {
        do {
          try await app.api.run("cancel_store_request", ["family_id": familyId, "sale_id": s.saleId])
        } catch {
          if let r: SaleResult = try? await app.api.call("store_sale", ["family_id": familyId, "sale_id": s.saleId]),
             r.sale.status == .handedOver {
            paid(r.sale)
            return
          }
        }
      }
      sale = nil
      key = APIClient.newIdempotencyKey()
      step = .choose
    case .paid: onPaid()
    }
  }
}
