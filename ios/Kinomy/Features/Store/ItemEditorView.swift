import PhotosUI
import SwiftUI

/// Add or edit a store item (parents).
struct ItemEditorView: View {
  let item: StoreItem?
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var emoji = ""
  @State private var icon: String?
  @State private var useSticker = true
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
    _icon = State(initialValue: item.icon)
    _useSticker = State(initialValue: item.photoPath == nil)
    _photoPath = State(initialValue: item.photoPath)
    _priceCents = State(initialValue: item.priceCents)
    _stockText = State(initialValue: item.stock.map(String.init) ?? "")
    _kidCanBuy = State(initialValue: item.kidCanBuy)
  }

  var body: some View {
    NavigationStack {
      FormScreen(title: item == nil ? "New item" : "Edit item", actionTitle: item == nil ? "Add to store" : "Save",
                 actionEnabled: !name.trimmed.isEmpty && priceCents > 0 && !uploading && (useSticker || photoPath != nil),
                 error: $error) {
        try await save()
      } fields: {
        LabeledField("Name", text: $name, prompt: "Candy bar")
        Picker("Picture", selection: $useSticker) {
          Text("Sticker").tag(true)
          Text("Photo").tag(false)
        }
        .pickerStyle(.segmented)
        if useSticker { stickerPicker } else { photoPicker }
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

  private var stickerPicker: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      if let icon, Stickers.find(icon) == nil {
        HStack {
          if !emoji.isEmpty { Text(emoji).accessibilityHidden(true) }
          Text("Current sticker (from a newer version)")
        }
        .font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.muted)
      }
      ForEach(Stickers.groups, id: \.self) { group in
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          Text(group).font(Theme.body(13, weight: .semibold)).foregroundStyle(Theme.muted)
          LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: Theme.Spacing.s) {
            ForEach(Stickers.all.filter { $0.group == group }) { sticker in
              Button {
                icon = sticker.id
                emoji = sticker.emoji
                Haptics.tap()
              } label: {
                Image(sticker.imageName).resizable().scaledToFit().padding(8)
                  .frame(width: 56, height: 56)
                  .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
                  .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                      .strokeBorder(Theme.accent, lineWidth: icon == sticker.id ? 2 : 0)
                  }
              }
              .buttonStyle(.plain)
              .accessibilityLabel(sticker.label)
              .accessibilityAddTraits(icon == sticker.id ? .isSelected : [])
            }
          }
        }
      }
      LabeledField("Something else? Use an emoji", text: Binding(
        get: { icon == nil ? emoji : "" },
        set: { value in
          // SwiftUI can write the displayed empty value when the field gets focus.
          guard icon == nil || !value.isEmpty else { return }
          icon = nil
          emoji = value
        }
      ), prompt: "😀")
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
      // A sticker saves its emoji too, so apps without stickers still show one.
      "emoji": useSticker ? (emoji.trimmed.isEmpty ? nil : emoji.trimmed) : nil,
      "icon": useSticker ? icon : nil,
      "clear_icon": useSticker && icon == nil,
      "photo_path": useSticker ? nil : photoPath,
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
