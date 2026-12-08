import PhotosUI
import SwiftUI

/// Add or edit a store item (parents).
struct ItemEditorView: View {
  let item: StoreItem?
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var emoji = ""
  @State private var useEmoji = true
  @State private var photoPath: String?
  @State private var pickerItem: PhotosPickerItem?
  @State private var preview: UIImage?
  @State private var uploading = false
  @State private var priceCents = 0
  @State private var stockText = ""
  @State private var kidCanBuy = true
  @State private var error: String?

  init(item: StoreItem?) {
    self.item = item
    guard let item else { return }
    _name = State(initialValue: item.name)
    _emoji = State(initialValue: item.emoji ?? "")
    _useEmoji = State(initialValue: item.photoPath == nil)
    _photoPath = State(initialValue: item.photoPath)
    _priceCents = State(initialValue: item.priceCents)
    _stockText = State(initialValue: item.stock.map(String.init) ?? "")
    _kidCanBuy = State(initialValue: item.kidCanBuy)
  }

  private static let suggestions = ["🍫", "🍬", "🍦", "🍕", "📺", "🎮", "📱", "🛌", "🍽️", "🚗", "🎬", "⭐"]

  var body: some View {
    NavigationStack {
      FormScreen(title: item == nil ? "New item" : "Edit item", actionTitle: item == nil ? "Add to store" : "Save",
                 actionEnabled: !name.trimmed.isEmpty && priceCents > 0 && !uploading && (useEmoji || photoPath != nil),
                 error: $error) {
        try await save()
      } fields: {
        LabeledField("Name", text: $name, prompt: "Candy bar")
        Picker("Picture", selection: $useEmoji) {
          Text("Emoji").tag(true)
          Text("Photo").tag(false)
        }
        .pickerStyle(.segmented)
        if useEmoji { emojiPicker } else { photoPicker }
        MoneyField(label: "Price", cents: $priceCents)
        LabeledField("Stock (blank = unlimited)", text: $stockText, prompt: "∞", keyboard: .numberPad)
          .onChange(of: stockText) { _, new in
            let digits = String(new.filter(\.isNumber).prefix(5))
            if digits != new { stockText = digits }
          }
        Toggle("Kids can buy from their phone", isOn: $kidCanBuy)
          .font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).tint(Theme.accent)
        if item != nil {
          AsyncPillButton(title: "Remove from store", style: .pillDestructive) { await archive() }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .presentationBackground(Theme.background)
    .onChange(of: pickerItem) { _, new in Task { await upload(new) } }
  }

  private var emojiPicker: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: Theme.Spacing.s) {
        ForEach(Self.suggestions, id: \.self) { e in
          Button { emoji = e; Haptics.tap() } label: {
            Text(e).font(.system(size: 24)).frame(width: 46, height: 46)
              .background(emoji == e ? Theme.accent : Theme.surface2, in: Circle())
          }
          .buttonStyle(.plain)
        }
      }
      LabeledField("Or any emoji", text: $emoji, prompt: "😀")
    }
  }

  private var photoPicker: some View {
    PhotosPicker(selection: $pickerItem, matching: .images) {
      ZStack {
        Theme.surface2
        if let preview {
          Image(uiImage: preview).resizable().scaledToFill()
        } else if let item, photoPath != nil {
          ItemArt(item: item, emojiSize: 60)
        } else {
          Label(uploading ? "Uploading…" : "Choose a photo", systemImage: "photo.badge.plus")
            .font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.muted)
        }
        if uploading { ProgressView().tint(Theme.text) }
      }
      .aspectRatio(4 / 3, contentMode: .fit)
      .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }
    .disabled(uploading)
  }

  private func upload(_ picked: PhotosPickerItem?) async {
    guard let picked, let familyId = app.selectedFamilyId else { return }
    uploading = true
    defer { uploading = false }
    guard let data = try? await picked.loadTransferable(type: Data.self) else { return }
    let prepared: (UIImage, Data)? = await Task.detached(priority: .userInitiated) {
      guard let image = UIImage(data: data),
            let jpeg = image.resizedForUpload(maxSide: 1200).jpegData(compressionQuality: 0.85) else { return nil }
      return (image, jpeg)
    }.value
    guard let (image, jpeg) = prepared else { return }
    do {
      photoPath = try await app.api.uploadItemPhoto(familyId: familyId, jpeg: jpeg)
      preview = image
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func save() async throws {
    guard let familyId = app.selectedFamilyId else { return }
    let _: ItemSaved = try await app.api.call("save_store_item", [
      "family_id": familyId, "item_id": item?.itemId, "name": name.trimmed,
      "emoji": useEmoji ? (emoji.trimmed.isEmpty ? nil : emoji.trimmed) : nil,
      "photo_path": useEmoji ? nil : photoPath,
      "price_cents": priceCents, "stock": Int(stockText), "kid_can_buy": kidCanBuy,
      // What the editor showed: stock only changes if the parent changed it.
      "expected_stock": item?.stock,
    ])
    Haptics.success()
    dismiss()
  }

  private func archive() async {
    guard let familyId = app.selectedFamilyId, let item else { return }
    do {
      try await app.api.run("archive_store_item", ["family_id": familyId, "item_id": item.itemId])
      dismiss()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
