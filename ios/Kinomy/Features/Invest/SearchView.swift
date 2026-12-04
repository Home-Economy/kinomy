import SwiftUI

/// Search stocks and coins by symbol or name; tap one to open it.
struct SearchView: View {
  @Environment(AppModel.self) private var model
  @State private var query = ""
  @State private var results: [QuoteRow] = []
  @State private var error: String?

  var body: some View {
    List {
      if let error { ErrorText(message: error).listRowBackground(Theme.background) }
      ForEach(results) { r in
        NavigationLink { InstrumentView(symbol: r.symbol) } label: {
          QuoteRowView(symbol: r.symbol, name: r.name, price: r.price, prevClose: r.prevClose)
        }
        .listRowBackground(Theme.surface)
      }
    }
    .scrollContentBackground(.hidden)
    .screenBackground()
    .navigationTitle("Search")
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stocks and crypto")
    .autocorrectionDisabled()
    .textInputAutocapitalization(.characters)
    .task(id: query) {
      // A short pause so typing doesn't search on every letter.
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled, let familyId = model.selectedFamilyId else { return }
      do {
        results = try await model.api.marketSearch(familyId: familyId, query: query)
        error = nil
      } catch {
        self.error = errorMessage(error)
      }
    }
  }
}
