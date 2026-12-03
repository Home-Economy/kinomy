import SwiftUI

/// Parent posts a chore: title, price, who (or anyone), how often, due.
struct CreateChoreView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var cents = 0
  @State private var assignee: String? // membership id; nil = anyone can claim
  @State private var repeatMode = "once"
  @State private var days: Set<Int> = []
  @State private var hasDue = false
  @State private var dueDate = Date()
  @State private var error: String?

  private static let weekdays = ["S", "M", "T", "W", "T", "F", "S"] // 0 = Sunday

  var body: some View {
    NavigationStack {
      FormScreen(title: "New chore", actionTitle: "Post chore",
                 actionEnabled: !title.trimmed.isEmpty && cents > 0 && (repeatMode != "weekly" || !days.isEmpty),
                 error: $error) {
        try await create()
      } fields: {
        LabeledField("What", text: $title, prompt: "Empty the dishwasher")
        MoneyField(label: "Pays", cents: $cents)

        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          Text("Who").sectionLabel()
          Picker("Who", selection: $assignee) {
            Text("Anyone can claim").tag(String?.none)
            ForEach(kids) { kid in Text(kid.displayName).tag(Optional(kid.membershipId)) }
          }
          .pickerStyle(.menu)
          .tint(Theme.text)
          .frame(maxWidth: .infinity, alignment: .leading)
          .kinomyField()
        }

        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          Text("Repeats").sectionLabel()
          Picker("Repeats", selection: $repeatMode) {
            Text("Once").tag("once")
            Text("Daily").tag("daily")
            Text("Weekly").tag("weekly")
          }
          .pickerStyle(.segmented)
          if repeatMode == "weekly" {
            HStack(spacing: Theme.Spacing.s) {
              ForEach(0..<7, id: \.self) { d in
                Button {
                  if days.contains(d) { days.remove(d) } else { days.insert(d) }
                  Haptics.tap()
                } label: {
                  Text(Self.weekdays[d]).font(Theme.body(15, weight: .semibold))
                    .foregroundStyle(days.contains(d) ? Theme.onAccent : Theme.text)
                    .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
                    .background(days.contains(d) ? Theme.accent : Theme.surface2, in: Circle())
                }
                .accessibilityLabel(Calendar.current.weekdaySymbols[d])
              }
            }
          }
        }

        Toggle(isOn: $hasDue.animation()) {
          Text(repeatMode == "once" ? "Due date" : "Due time").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
        }
        .tint(Theme.accent)
        if hasDue {
          DatePicker("", selection: $dueDate,
                     displayedComponents: repeatMode == "once" ? [.date, .hourAndMinute] : [.hourAndMinute])
            .labelsHidden()
            .datePickerStyle(.compact)
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationBackground(Theme.background)
  }

  private var kids: [MemberCard] { (app.home?.members ?? []).filter { $0.role == .kid } }

  private func create() async throws {
    guard let familyId = app.selectedFamilyId else { return }
    let cal = Calendar.current
    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
    let dueOn = hasDue && repeatMode == "once" ? String(format: "%04d-%02d-%02d", comps.year!, comps.month!, comps.day!) : nil
    let dueTime = hasDue ? String(format: "%02d:%02d", comps.hour!, comps.minute!) : nil
    let _: ChoreCreated = try await app.api.call("create_chore", [
      "family_id": familyId,
      "title": title.trimmed,
      "price_cents": cents,
      "repeat": repeatMode,
      "days_of_week": repeatMode == "weekly" ? days.sorted() : nil,
      "assignee_id": assignee,
      "due_on": dueOn,
      "due_time": dueTime,
    ])
    Haptics.success()
    dismiss()
  }
}

/// Every active chore template, with archive.
struct ChoreTemplatesView: View {
  let templates: [ChoreTemplate]
  let reload: () async -> Void
  @Environment(AppModel.self) private var app
  @State private var hidden: Set<String> = []
  @State private var error: String?

  var body: some View {
    List {
      ForEach(templates.filter { !hidden.contains($0.choreId) }) { t in
        VStack(alignment: .leading, spacing: 2) {
          Text(t.title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
          Text("\(Money.format(t.priceCents)) · \(describe(t)) · \(t.assignee?.displayName ?? "Anyone")")
            .font(Theme.body(13)).foregroundStyle(Theme.muted)
        }
        .listRowBackground(Theme.surface)
        .swipeActions {
          Button("Archive", role: .destructive) { Task { await archive(t) } }
        }
      }
      if let error { Text(error).foregroundStyle(Theme.loss).listRowBackground(Color.clear) }
    }
    .scrollContentBackground(.hidden)
    .screenBackground()
    .navigationTitle("All chores")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func describe(_ t: ChoreTemplate) -> String {
    switch t.repeat {
    case "daily": return "Daily"
    case "weekly":
      let names = (t.daysOfWeek ?? []).map { Calendar.current.shortWeekdaySymbols[$0] }
      return "Weekly " + names.joined(separator: ", ")
    default: return t.dueOn.map { "Once, \($0)" } ?? "Once"
    }
  }

  private func archive(_ t: ChoreTemplate) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      try await app.api.run("archive_chore", ["family_id": familyId, "chore_id": t.choreId])
      hidden.insert(t.choreId)
      await reload()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
