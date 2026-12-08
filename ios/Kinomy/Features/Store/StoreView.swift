import SwiftUI

/// The Store tab: kids shop, parents run the store.
struct StoreView: View {
  @Environment(AppModel.self) private var app
  @State private var model = StoreModel()

  var body: some View {
    Group {
      if app.isParent {
        ParentStoreView(model: model)
      } else {
        ShopView(model: model)
      }
    }
    .task(id: app.selectedFamilyId) { await model.load(app) }
    .onChange(of: app.storeVersion) { _, _ in Task { await model.load(app) } }
  }
}
