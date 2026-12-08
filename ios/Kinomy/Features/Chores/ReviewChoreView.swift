import SwiftUI

/// Parent reviews a submitted chore: photo + note, then approve (pays from
/// the family bank, needs PIN) or send back with a note.
struct ReviewChoreView: View {
  let occurrence: ChoreOccurrence
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var photo: UIImage?
  @State private var loadingPhoto = false
  @State private var sendBackNote = ""
  @State private var sendingBack = false
  @State private var error: String?
  @State private var key = APIClient.newIdempotencyKey()

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
          Text(occurrence.title).screenTitle()
          Text("\(occurrence.assignee?.displayName ?? "") · \(Money.format(occurrence.priceCents))")
            .font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.muted)

          if occurrence.hasPhoto {
            ZStack {
              RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.surface)
              if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
                  .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
              } else {
                ProgressView().tint(Theme.muted)
              }
            }
            .frame(minHeight: 240)
          }
          if let note = occurrence.submitNote {
            Card(padding: Theme.Spacing.l) {
              VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Note").sectionLabel()
                Text(note).font(Theme.body(16)).foregroundStyle(Theme.text)
              }
            }
          }
          if sendingBack {
            LabeledField("What needs fixing?", text: $sendBackNote, prompt: "Missed a spot under the table")
          }
          ErrorText(message: error)
        }
        .padding(Theme.Spacing.xl)
      }
      .safeAreaInset(edge: .bottom) {
        VStack(spacing: Theme.Spacing.m) {
          if sendingBack {
            AsyncPillButton(title: "Send back", style: .pillDestructive) { await sendBack() }
            Button("Cancel") { sendingBack = false }.buttonStyle(.pillSecondary)
          } else {
            AsyncPillButton(title: "Approve and pay \(Money.format(occurrence.priceCents))") { await approve() }
            Button("Send back") { withAnimation { sendingBack = true } }.buttonStyle(.pillSecondary)
          }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.l)
        .background(Theme.background)
      }
      .screenBackground()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .pinHost()
    .presentationBackground(Theme.background)
    .task { await loadPhoto() }
  }

  private func loadPhoto() async {
    guard occurrence.hasPhoto, let familyId = app.selectedFamilyId else { return }
    let key = "chore|\(occurrence.occurrenceId)"
    photo = await PhotoCache.shared.image(forKey: key, maxPixelSize: 1200) {
      try await app.api.chorePhoto(familyId: familyId, occurrenceId: occurrence.occurrenceId)
    }
  }

  private func approve() async {
    guard let familyId = app.selectedFamilyId, let me = app.current else { return }
    error = nil
    do {
      let done: OKResult? = try await pins.withPin(
        membershipId: me.membershipId,
        title: "Pay \(occurrence.assignee?.displayName ?? "") \(Money.format(occurrence.priceCents))"
      ) { pin in
        try await app.api.run("approve_chore", [
          "family_id": familyId, "occurrence_id": occurrence.occurrenceId, "pin": pin, "idempotency_key": key,
        ])
      }
      guard done != nil else { return }
      Haptics.success()
      await app.refresh()
      dismiss()
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
    }
  }

  private func sendBack() async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      try await app.api.run("send_back_chore", [
        "family_id": familyId, "occurrence_id": occurrence.occurrenceId,
        "note": sendBackNote.trimmed.isEmpty ? nil : sendBackNote.trimmed,
      ])
      dismiss()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
