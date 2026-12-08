import PhotosUI
import SwiftUI

/// Kid marks a chore done: optional photo (camera or library) and a note.
struct SubmitChoreView: View {
  let occurrence: ChoreOccurrence
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var pickerItem: PhotosPickerItem?
  @State private var image: UIImage?
  @State private var showCamera = false
  @State private var note = ""
  @State private var error: String?

  var body: some View {
    NavigationStack {
      FormScreen(title: occurrence.title, subtitle: "Earn \(Money.format(occurrence.priceCents)) when a parent approves.",
                 actionTitle: "Send for approval", error: $error) {
        try await submit()
      } fields: {
        photoPicker
        LabeledField("Note", text: $note, prompt: "Anything to add?")
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationBackground(Theme.background)
    .onChange(of: pickerItem) { _, item in
      Task {
        guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
        image = await Task.detached(priority: .userInitiated) { UIImage(data: data) }.value
      }
    }
    .fullScreenCover(isPresented: $showCamera) {
      CameraPicker { image = $0; showCamera = false }.ignoresSafeArea()
    }
  }

  @ViewBuilder private var photoPicker: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      Text("Photo").sectionLabel()
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
          .frame(maxWidth: .infinity).frame(height: 220)
          .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
          .overlay(alignment: .topTrailing) {
            Button { self.image = nil; pickerItem = nil } label: {
              Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                .frame(width: 32, height: 32).background(Theme.background.opacity(0.7), in: Circle())
            }
            .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
            .padding(Theme.Spacing.xs)
            .accessibilityLabel("Remove photo")
          }
      } else {
        HStack(spacing: Theme.Spacing.m) {
          if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { showCamera = true } label: { Label("Camera", systemImage: "camera.fill") }
              .buttonStyle(.pillSecondary)
          }
          PhotosPicker(selection: $pickerItem, matching: .images) {
            Label("Library", systemImage: "photo.on.rectangle")
          }
          .buttonStyle(.pillSecondary)
        }
      }
    }
  }

  private func submit() async throws {
    guard let familyId = app.selectedFamilyId else { return }
    var path: String?
    if let image {
      let jpeg = await Task.detached(priority: .userInitiated) {
        image.resizedForUpload().jpegData(compressionQuality: 0.8)
      }.value
      if let jpeg {
        path = try await app.api.uploadChorePhoto(familyId: familyId, occurrenceId: occurrence.occurrenceId, jpeg: jpeg)
      }
    }
    try await app.api.run("submit_chore", [
      "family_id": familyId, "occurrence_id": occurrence.occurrenceId,
      "photo_path": path, "note": note.trimmed.isEmpty ? nil : note.trimmed,
    ])
    Haptics.success()
    dismiss()
  }
}

extension UIImage {
  /// Server re-encodes anyway; this just keeps uploads small.
  func resizedForUpload(maxSide: CGFloat = 2000) -> UIImage {
    let scale = min(1, maxSide / max(size.width, size.height))
    guard scale < 1 else { return self }
    let target = CGSize(width: size.width * scale, height: size.height * scale)
    return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
  }
}

/// UIImagePickerController camera (PhotosPicker has no camera).
struct CameraPicker: UIViewControllerRepresentable {
  let onImage: (UIImage?) -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
  func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onImage: (UIImage?) -> Void
    init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      onImage(info[.originalImage] as? UIImage)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onImage(nil) }
  }
}
