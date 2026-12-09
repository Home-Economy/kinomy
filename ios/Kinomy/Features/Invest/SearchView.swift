import SwiftUI

/// Search stocks and coins by symbol or name; tap one to open it.
struct SearchView: View {
  @Environment(AppModel.self) private var model
  @State private var query = ""
  @State private var results: [QuoteRow] = []
  @State private var error: String?
  @State private var searching = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        ErrorText(message: error)
        if results.isEmpty {
          if searching {
            ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 60)
          } else {
            EmptyState(pose: .thinking,
                       title: query.isEmpty ? "Find something to invest in" : "Nothing for “\(query)”",
                       text: query.isEmpty ? "Search by ticker like AAPL, or a name like Bitcoin." : "Try a ticker symbol or a shorter name.",
                       mascotSize: 110)
              .padding(.top, 40)
          }
        } else {
          SectionCard(query.isEmpty ? "Popular" : "Results") {
            ForEach(results) { r in
              NavigationLink { InstrumentView(symbol: r.symbol) } label: {
                QuoteRowView(symbol: r.symbol, name: r.name, price: r.price, prevClose: r.prevClose)
              }
              .buttonStyle(.plain)
              if r.id != results.last?.id { RowDivider() }
            }
          }
        }
      }
      .padding(Theme.Spacing.l)
    }
    .scrollDismissesKeyboard(.interactively)
    .screenBackground()
    .navigationTitle("Search")
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stocks and crypto")
    .autocorrectionDisabled()
    .textInputAutocapitalization(.characters)
    .task(id: query) {
      // A short pause so typing doesn't search on every letter.
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled, let familyId = model.selectedFamilyId else { return }
      searching = true
      defer { searching = false }
      do {
        results = try await model.api.marketSearch(familyId: familyId, query: query)
        error = nil
      } catch {
        self.error = errorMessage(error)
      }
    }
  }
}
