import SwiftUI

/// Readable text for any error shown in the app.
func errorMessage(_ error: Error) -> String {
  (error as? APIError)?.errorDescription ?? error.localizedDescription
}

/// A titled form with a pinned primary button that runs an async action.
struct FormScreen<Fields: View>: View {
  let title: String
  var subtitle: String?
  let actionTitle: String
  var actionEnabled: Bool = true
  var actionStyle: PillButtonStyle = .pill
  @Binding var error: String?
  let action: () async throws -> Void
  @ViewBuilder var fields: Fields

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        Text(title).screenTitle()
        if let subtitle {
          Text(subtitle).font(Theme.body(16)).foregroundStyle(Theme.muted)
        }
        VStack(alignment: .leading, spacing: Theme.Spacing.l) { fields }
          .padding(.top, Theme.Spacing.s)
        ErrorText(message: error)
      }
      .padding(Theme.Spacing.xl)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      AsyncPillButton(title: actionTitle, style: actionStyle) {
        error = nil
        do { try await action() } catch {
          self.error = errorMessage(error)
          Haptics.error()
        }
      }
      .disabled(!actionEnabled)
      .padding(.horizontal, Theme.Spacing.xl)
      .padding(.bottom, Theme.Spacing.l)
      .background(Theme.background)
    }
    .navigationBarTitleDisplayMode(.inline)
    .screenBackground()
  }
}

struct LabeledField: View {
  let label: String
  @Binding var text: String
  var prompt: String = ""
  var contentType: UITextContentType?
  var keyboard: UIKeyboardType = .default

  init(_ label: String, text: Binding<String>, prompt: String = "", contentType: UITextContentType? = nil, keyboard: UIKeyboardType = .default) {
    self.label = label
    self._text = text
    self.prompt = prompt
    self.contentType = contentType
    self.keyboard = keyboard
  }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      Text(label).sectionLabel()
      TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.muted))
        .textContentType(contentType)
        .keyboardType(keyboard)
        .kinomyField()
    }
  }
}

/// Dollar amount text field with cents-shifting entry (type 5 → 0.05 → 0.52 → 5.25).
struct MoneyField: View {
  let label: String
  @Binding var cents: Int

  @State private var text = ""

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      Text(label).sectionLabel()
      HStack(spacing: 4) {
        Text("$").font(Theme.body(17, weight: .semibold)).foregroundStyle(cents > 0 ? Theme.text : Theme.muted)
        TextField("", text: $text, prompt: Text("0.00").foregroundStyle(Theme.muted))
          .keyboardType(.numberPad)
          .monospacedDigit()
          .onChange(of: text) { _, new in
            let digits = new.filter(\.isNumber)
            let raw = Int(digits) ?? 0
            let clamped = min(raw, Money.maxCents)
            let formatted = clamped == 0 ? "" : String(format: "%d.%02d", clamped / 100, clamped % 100)
            if formatted != new { text = formatted }
            if cents != clamped {
              cents = clamped
              Haptics.tap()
            }
          }
      }
      .kinomyField()
    }
    .onAppear {
      if cents > 0 { text = String(format: "%d.%02d", cents / 100, cents % 100) }
    }
    .onChange(of: cents) { _, new in
      let formatted = new == 0 ? "" : String(format: "%d.%02d", new / 100, new % 100)
      if text != formatted { text = formatted }
    }
  }
}
