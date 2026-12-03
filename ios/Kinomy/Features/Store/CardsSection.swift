import SwiftUI

/// NFC cards: add (tap a card on this iPhone), limits, freeze, replace, remove.
struct CardsSection: View {
  @Environment(AppModel.self) private var app
  let cards: [StoreCard]
  let reload: () async -> Void
  @State private var adding: AddTarget?
  @State private var editing: StoreCard?

  struct AddTarget: Identifiable { var kidId: String?; let id = UUID() }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      if NFCReader.isAvailable {
        Button { adding = AddTarget() } label: { Label("Add a card", systemImage: "wave.3.right") }
          .buttonStyle(.pillSecondary)
      } else {
        Text("This iPhone can't read NFC cards.").font(Theme.body(14)).foregroundStyle(Theme.muted)
      }
      if cards.isEmpty {
        EmptyCard(title: "No cards yet",
                  text: "Kids can tap an NFC card or sticker on your iPhone to pay at the register, no PIN needed. Each tap is capped.")
      } else {
        ListCard {
          ForEach(cards) { card in
            Button { editing = card } label: {
              HStack(spacing: Theme.Spacing.m) {
                IconCircle(systemName: card.frozen ? "snowflake" : "creditcard.fill",
                           tint: card.frozen ? Theme.muted : Theme.accentText,
                           background: card.frozen ? Theme.surface2 : Theme.accentTint)
                VStack(alignment: .leading, spacing: 2) {
                  Text(card.kid.displayName).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                  Text("•••• \(card.uidLast4)\(card.frozen ? " · Frozen" : "")").font(Theme.body(13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text("\(Money.format(card.perTapCapCents)) a tap").font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.muted)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRow()
          }
        }
      }
    }
    .sheet(item: $adding, onDismiss: { Task { await reload() } }) { AddCardView(kidId: $0.kidId) }
    .sheet(item: $editing, onDismiss: { Task { await reload() } }) { card in
      CardEditView(card: card) { kidId in
        editing = nil
        Task { try? await Task.sleep(for: .milliseconds(400)); adding = AddTarget(kidId: kidId) }
      }
    }
  }
}

/// Pick the kid and the limit, then tap the card.
private struct AddCardView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State var kidId: String?
  @State private var capCents = 500
  @State private var error: String?
  @State private var reader = NFCReader()

  private var kids: [MemberCard] { (app.home?.members ?? []).filter { $0.role == .kid } }

  var body: some View {
    NavigationStack {
      FormScreen(title: "Add a card", subtitle: "Any NFC card or sticker works. A tap pays without a PIN, up to the limit.",
                 actionTitle: "Tap the card", actionEnabled: kidId != nil && capCents > 0, error: $error) {
        try await add()
      } fields: {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          Text("Whose card").sectionLabel()
          Picker("Kid", selection: $kidId) {
            Text("Choose…").tag(String?.none)
            ForEach(kids) { Text($0.displayName).tag(Optional($0.membershipId)) }
          }
          .pickerStyle(.menu).tint(Theme.accentText)
        }
        MoneyField(label: "Limit per tap", cents: $capCents)
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .presentationBackground(Theme.background)
    .onAppear { if kidId == nil, kids.count == 1 { kidId = kids[0].membershipId } }
  }

  private func add() async throws {
    guard let familyId = app.selectedFamilyId, let kidId else { return }
    let uid: String
    do {
      uid = try await reader.readUID(prompt: "Hold the card near the top of the iPhone.")
    } catch let e where e.isNFCCancel {
      return
    }
    let _: CardAdded = try await app.api.call("add_store_card", [
      "family_id": familyId, "kid_id": kidId, "card_uid": uid, "per_tap_cap_cents": capCents,
    ])
    Haptics.success()
    dismiss()
  }
}

private struct CardEditView: View {
  let card: StoreCard
  let replace: (String) -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var capCents: Int
  @State private var frozen: Bool
  @State private var error: String?

  init(card: StoreCard, replace: @escaping (String) -> Void) {
    self.card = card
    self.replace = replace
    _capCents = State(initialValue: card.perTapCapCents)
    _frozen = State(initialValue: card.frozen)
  }

  var body: some View {
    NavigationStack {
      FormScreen(title: "\(card.kid.displayName)'s card", subtitle: "•••• \(card.uidLast4)", actionTitle: "Save",
                 actionEnabled: capCents > 0, error: $error) {
        try await app.api.run("update_store_card", [
          "family_id": app.selectedFamilyId, "card_id": card.cardId, "per_tap_cap_cents": capCents, "frozen": frozen,
        ])
        dismiss()
      } fields: {
        MoneyField(label: "Limit per tap", cents: $capCents)
        Toggle("Frozen", isOn: $frozen).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).tint(Theme.accent)
        if NFCReader.isAvailable {
          AsyncPillButton(title: "Replace card", style: .pillSecondary) {
            if await remove() { replace(card.kid.membershipId) }
          }
        }
        AsyncPillButton(title: "Remove card", style: .pillDestructive) {
          if await remove() { dismiss() }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .presentationBackground(Theme.background)
  }

  private func remove() async -> Bool {
    do {
      try await app.api.run("remove_store_card", ["family_id": app.selectedFamilyId, "card_id": card.cardId])
      return true
    } catch {
      self.error = errorMessage(error)
      return false
    }
  }
}
