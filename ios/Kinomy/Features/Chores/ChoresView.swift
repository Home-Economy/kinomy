import SwiftUI

@MainActor
@Observable
final class ChoresModel {
  private(set) var data: ChoresResponse?
  var error: String?

  func load(_ app: AppModel) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      let result: ChoresResponse = try await app.api.call("chores", ["family_id": familyId])
      withAnimation(.snappy) { data = result }
    } catch {
      self.error = errorMessage(error)
    }
  }
}

struct ChoresView: View {
  @Environment(AppModel.self) private var app
  @State private var model = ChoresModel()
  @State private var creating = false
  @State private var selected: ChoreOccurrence?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack {
          Text("Chores").screenTitle()
          Spacer()
          if app.isParent {
            Button { creating = true } label: {
              Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.onAccent)
                .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
                .background(Theme.accent, in: Circle())
            }
            .accessibilityLabel("New chore")
          }
        }
        .padding(.top, Theme.Spacing.s)

        if let data = model.data {
          if app.isParent { parentSections(data) } else { kidSections(data) }
        } else if model.error == nil {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
        ErrorText(message: model.error)
      }
      .padding(.horizontal, Theme.Spacing.l)
      .padding(.bottom, Theme.Spacing.xxl)
    }
    .refreshable { await model.load(app) }
    .screenBackground()
    .toolbar(.hidden, for: .navigationBar)
    .task(id: app.selectedFamilyId) { await model.load(app) }
    // Realtime: anything that refreshes home (payouts, new chores) refreshes this too.
    .onChange(of: app.home?.unreadNotifications) { _, _ in Task { await model.load(app) } }
    .sheet(isPresented: $creating, onDismiss: { Task { await model.load(app) } }) { CreateChoreView() }
    .sheet(item: $selected, onDismiss: { Task { await model.load(app) } }) { occ in
      if app.isParent { ReviewChoreView(occurrence: occ) } else { SubmitChoreView(occurrence: occ) }
    }
  }

  // MARK: Kid

  @ViewBuilder private func kidSections(_ data: ChoresResponse) -> some View {
    let me = app.current?.membershipId
    let mine = data.occurrences.filter { $0.assignee?.membershipId == me }
    let todo = mine.filter { [.open, .claimed, .sentBack].contains($0.status) }
    let available = data.occurrences.filter { $0.status == .open && $0.assignee == nil }
    let waiting = mine.filter { $0.status == .submitted }
    let done = mine.filter { $0.status == .approved }

    if todo.isEmpty && available.isEmpty && waiting.isEmpty && done.isEmpty {
      EmptyChores(text: "No chores right now. Check back later.")
    }
    section("To do", todo) { occ in
      ChoreRow(occurrence: occ, showAssignee: false) {
        Button("Done?") { selected = occ }.buttonStyle(SmallPill())
      }
    }
    section("Up for grabs", available) { occ in
      ChoreRow(occurrence: occ, showAssignee: false) {
        AsyncSmallPill(title: "Claim") { await claim(occ) }
      }
    }
    section("Waiting for a parent", waiting) { occ in
      ChoreRow(occurrence: occ, showAssignee: false) { StatusChip(text: "Sent", color: Theme.muted) }
    }
    section("Paid", done) { occ in
      ChoreRow(occurrence: occ, showAssignee: false) { StatusChip(text: "Paid", color: Theme.gain) }
    }
  }

  private func claim(_ occ: ChoreOccurrence) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      try await app.api.run("claim_chore", ["family_id": familyId, "occurrence_id": occ.occurrenceId])
      Haptics.success()
      await model.load(app)
    } catch {
      model.error = errorMessage(error)
      Haptics.error()
    }
  }

  // MARK: Parent

  @ViewBuilder private func parentSections(_ data: ChoresResponse) -> some View {
    let review = data.occurrences.filter { $0.status == .submitted }
    let active = data.occurrences.filter { [.open, .claimed, .sentBack].contains($0.status) }
    let recent = data.occurrences.filter { $0.status == .approved }

    if data.templates.isEmpty && data.occurrences.isEmpty {
      EmptyChores(title: "No chores yet", text: "Post a chore with a price. Kids claim it, send a photo, and you approve to pay.")
    }
    section("Needs review", review) { occ in
      ChoreRow(occurrence: occ, showAssignee: true) {
        Button("Review") { selected = occ }.buttonStyle(SmallPill())
      }
    }
    section("In progress", active) { occ in
      ChoreRow(occurrence: occ, showAssignee: true) {
        StatusChip(text: occ.status == .open ? "Open" : occ.status == .sentBack ? "Sent back" : "Claimed", color: Theme.muted)
      }
    }
    section("Paid", recent) { occ in
      ChoreRow(occurrence: occ, showAssignee: true) { StatusChip(text: "Paid", color: Theme.gain) }
    }
    if !data.templates.isEmpty {
      NavigationLink { ChoreTemplatesView(templates: data.templates) { await model.load(app) } } label: {
        NavRow(icon: "repeat", color: Theme.violet, title: "All chores", subtitle: "\(data.templates.count) active")
          .padding(.horizontal, Theme.Spacing.l)
          .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
      }
      .buttonStyle(.plain)
    }
  }

  @ViewBuilder
  private func section<Row: View>(_ title: String, _ items: [ChoreOccurrence], @ViewBuilder row: @escaping (ChoreOccurrence) -> Row) -> some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: Theme.Spacing.m) {
        Text(title).sectionLabel().padding(.leading, Theme.Spacing.s)
        VStack(spacing: 0) {
          ForEach(items) { occ in
            row(occ).padding(Theme.Spacing.l)
            if occ.id != items.last?.id { Rectangle().fill(Theme.divider).frame(height: 1).padding(.leading, 68) }
          }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
      }
    }
  }
}

struct ChoreRow<Trailing: View>: View {
  let occurrence: ChoreOccurrence
  let showAssignee: Bool
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon.name, color: icon.color)
      VStack(alignment: .leading, spacing: 2) {
        Text(occurrence.title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2)
        Text(subtitle).font(Theme.body(13)).foregroundStyle(occurrence.status == .sentBack ? Theme.loss : Theme.muted).lineLimit(2)
      }
      Spacer(minLength: Theme.Spacing.s)
      VStack(alignment: .trailing, spacing: Theme.Spacing.xs) {
        Text(Money.format(occurrence.priceCents)).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
        trailing
      }
    }
  }

  private var icon: (name: String, color: Color) {
    switch occurrence.status {
    case .approved: ("checkmark.seal.fill", Theme.gain)
    case .submitted: ("hourglass", Theme.amber)
    case .sentBack: ("arrow.uturn.backward", Theme.loss)
    case .claimed: ("hand.raised.fill", Theme.sky)
    default: ("checklist", Theme.violet)
    }
  }

  private var subtitle: String {
    var parts: [String] = []
    if showAssignee { parts.append(occurrence.assignee?.displayName ?? "Anyone") }
    if occurrence.status == .sentBack, let note = occurrence.reviewNote { parts.append("Sent back: \(note)") }
    if let due = occurrence.dueAt { parts.append("Due \(due.formatted(.relative(presentation: .named)))") }
    return parts.isEmpty ? "Any time" : parts.joined(separator: " · ")
  }
}

struct StatusChip: View {
  let text: String
  let color: Color

  var body: some View {
    Text(text).font(Theme.body(12, weight: .semibold)).foregroundStyle(color)
      .padding(.horizontal, 10).padding(.vertical, 4)
      .background(color.opacity(0.14), in: Capsule())
  }
}

struct SmallPill: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.onAccent)
      .padding(.horizontal, 14).frame(minHeight: 32)
      .background(Theme.accent, in: Capsule())
      .scaleEffect(configuration.isPressed ? 0.95 : 1)
      .frame(minHeight: Theme.Size.minTouch)
      .contentShape(Rectangle())
  }
}

struct AsyncSmallPill: View {
  let title: String
  let action: () async -> Void
  @State private var running = false

  var body: some View {
    Button {
      guard !running else { return }
      running = true
      Task { await action(); running = false }
    } label: {
      ZStack {
        Text(title).opacity(running ? 0 : 1)
        if running { ProgressView().tint(.white).controlSize(.small) }
      }
    }
    .buttonStyle(SmallPill())
  }
}

private struct EmptyChores: View {
  var title = "Nothing to do"
  let text: String

  var body: some View {
    Card { EmptyState(pose: .chores, title: title, text: text) }
  }
}
