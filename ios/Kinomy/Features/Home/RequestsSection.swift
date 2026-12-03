import SwiftUI

/// Pending requests: incoming ones to accept (PIN) or decline, outgoing to cancel.
struct RequestsSection: View {
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  let home: Home
  @State private var error: String?

  var body: some View {
    let store = home.storeRequests ?? []
    if !home.requestsIncoming.isEmpty || !home.requestsOutgoing.isEmpty || !store.isEmpty {
      VStack(alignment: .leading, spacing: Theme.Spacing.m) {
        Text("Requests").sectionLabel().padding(.leading, Theme.Spacing.s)
        ForEach(store) { s in
          Card(padding: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
              HStack(spacing: Theme.Spacing.m) {
                IconCircle(systemName: "bag.fill")
                VStack(alignment: .leading, spacing: 2) {
                  Text("The store asks for \(Money.format(s.totalCents))")
                    .font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                  Text(s.title).font(Theme.body(14)).foregroundStyle(Theme.muted).lineLimit(2)
                }
              }
              HStack(spacing: Theme.Spacing.m) {
                AsyncPillButton(title: "Pay") { await respondStore(s, accept: true) }
                AsyncPillButton(title: "Decline", style: .pillSecondary) { await respondStore(s, accept: false) }
              }
            }
          }
        }
        ForEach(home.requestsIncoming) { r in
          Card(padding: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
              HStack(spacing: Theme.Spacing.m) {
                Avatar(name: r.from.displayName)
                VStack(alignment: .leading, spacing: 2) {
                  Text("\(r.from.displayName) requests \(Money.format(r.amountCents))")
                    .font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                  if let memo = r.memo { Text(memo).font(Theme.body(14)).foregroundStyle(Theme.muted) }
                }
              }
              HStack(spacing: Theme.Spacing.m) {
                AsyncPillButton(title: "Pay") { await respond(r, accept: true) }
                AsyncPillButton(title: "Decline", style: .pillSecondary) { await respond(r, accept: false) }
              }
            }
          }
        }
        ForEach(home.requestsOutgoing) { r in
          Card(padding: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.m) {
              Avatar(name: r.to.displayName)
              VStack(alignment: .leading, spacing: 2) {
                Text("You requested \(Money.format(r.amountCents))")
                  .font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text("from \(r.to.displayName)\(r.memo.map { " · \($0)" } ?? "")")
                  .font(Theme.body(14)).foregroundStyle(Theme.muted)
              }
              Spacer()
              Button("Cancel") { Task { await cancel(r) } }
                .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.accentText)
                .frame(minHeight: Theme.Size.minTouch)
            }
          }
        }
        ErrorText(message: error)
      }
    }
  }

  private func respond(_ r: IncomingRequest, accept: Bool) async {
    guard let familyId = model.selectedFamilyId, let me = model.current else { return }
    error = nil
    let key = APIClient.newIdempotencyKey()
    do {
      if accept {
        let done: OKResult? = try await pins.withPin(membershipId: me.membershipId,
                                                     title: "Pay \(r.from.displayName) \(Money.format(r.amountCents))") { pin in
          try await model.api.run("respond_request", [
            "family_id": familyId, "request_id": r.requestId, "accept": true, "pin": pin, "idempotency_key": key,
          ])
        }
        guard done != nil else { return }
        Haptics.success()
      } else {
        try await model.api.run("respond_request", [
          "family_id": familyId, "request_id": r.requestId, "accept": false, "idempotency_key": key,
        ])
      }
      await model.refresh()
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
    }
  }

  private func respondStore(_ s: StoreSale, accept: Bool) async {
    guard let familyId = model.selectedFamilyId, let me = model.current else { return }
    error = nil
    let key = APIClient.newIdempotencyKey()
    do {
      if accept {
        let done: SaleResult? = try await pins.withPin(membershipId: me.membershipId,
                                                       title: "Pay \(Money.format(s.totalCents)) at the store") { pin in
          try await model.api.call("respond_store_request", [
            "family_id": familyId, "sale_id": s.saleId, "accept": true, "pin": pin, "idempotency_key": key,
          ])
        }
        guard done != nil else { return }
        Haptics.success()
      } else {
        try await model.api.run("respond_store_request", ["family_id": familyId, "sale_id": s.saleId, "accept": false])
      }
      await model.refresh()
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
      await model.refresh()
    }
  }

  private func cancel(_ r: OutgoingRequest) async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      try await model.api.run("cancel_request", ["family_id": familyId, "request_id": r.requestId])
      await model.refresh()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
