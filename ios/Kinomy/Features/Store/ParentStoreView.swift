import SwiftUI

/// The parent's store (filled in by the next commit).
struct ParentStoreView: View {
  let model: StoreModel
  var body: some View { ComingSoonView(title: "Store", icon: "bag.fill", text: "Coming soon.") }
}
