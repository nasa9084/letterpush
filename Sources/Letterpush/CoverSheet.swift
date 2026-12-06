import PhotosUI
import SwiftUI

/// Sets a post's eyecatch: a new photo, one of the post's images, or none.
/// Shown inside a NavigationStack (pushed from PostInfoSheet, or in its own sheet from the editor).
struct CoverSheet: View {
    @Environment(AppModel.self) private var model
    let path: String
    @State private var photoItem: PhotosPickerItem?
    @State private var picked: PickedImage?
    @State private var leftover: String?

    var body: some View {
        Form {
            Section("いまのアイキャッチ") {
                CoverSummary(path: path)
                if case .set = model.workspace?.coverState(ofPost: path) ?? .unset, currentImage == nil {
                    Text("サーバにある画像です（この端末にはありません）").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("写真から選ぶ", systemImage: "photo.on.rectangle")
                }
                .accessibilityIdentifier("cover-from-photos")
                if !localImages.isEmpty {
                    NavigationLink {
                        List(localImages, id: \.self) { name in
                            Button { setCover(model.config!.profile.imageReference(fileName: name)) } label: {
                                HStack {
                                    if let data = model.workspace?.read(imagesPath(name)), let image = UIImage(data: data) {
                                        Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    }
                                    Text(name).font(.callout.monospaced()).foregroundStyle(.primary)
                                }
                            }
                        }
                        .navigationTitle("この記事の画像")
                    } label: {
                        Label("この記事の画像から選ぶ", systemImage: "photo.stack")
                    }
                }
                Button("外す", role: .destructive) { setCover(nil) }
                    .disabled(model.workspace?.coverState(ofPost: path) == .unset)
            }
        }
        .navigationTitle("アイキャッチ")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { picked = PickedImage(data: data) }
                photoItem = nil
            }
        }
        .sheet(item: $picked) { picked in
            ImageImportSheet(data: picked.data, purpose: .cover, existingNames: Set(allImages)) { result in
                model.perform { workspace in
                    let reference = try workspace.addImage(result.prepared.data, fileName: result.fileName, toPost: path)
                    setCover(reference)
                }
            }
        }
        .confirmationDialog("前のアイキャッチの画像を消しますか？", isPresented: Binding(get: { leftover != nil }, set: { if !$0 { leftover = nil } }),
                            titleVisibility: .visible, presenting: leftover) { file in
            Button("消す", role: .destructive) { model.perform { try $0.delete(file) } }
            Button("残す", role: .cancel) {}
        } message: { file in
            Text("\(file) は本文で使われていません。")
        }
    }

    private var allImages: [String] { (try? model.workspace?.imageNames(ofPost: path)) ?? [] }

    /// Images of this post that are on the device
    private var localImages: [String] {
        allImages.filter { model.workspace?.read(imagesPath($0)) != nil }
    }

    private var currentImage: UIImage? {
        guard case let .set(reference) = model.workspace?.coverState(ofPost: path),
              let workspace = model.workspace, let data = workspace.read(workspace.imagePath(reference: reference, ofPost: path)) else { return nil }
        return UIImage(data: data)
    }

    private func imagesPath(_ name: String) -> String {
        (model.workspace?.profile.imagesDirectory(ofPost: path) ?? "") + "/" + name
    }

    private func setCover(_ reference: String?) {
        guard let workspace = model.workspace else { return }
        let old: String? = if case let .set(value) = workspace.coverState(ofPost: path) { value } else { nil }
        model.perform { try $0.setCover(reference, ofPost: path) }
        // Offer to delete the old eyecatch if it was added in this session (uncommitted) and the body does not use it
        if let old, old != reference {
            let file = workspace.imagePath(reference: old, ofPost: path)
            if workspace.uncommittedChanges()[file] == .added, !workspace.body(of: path).contains(old) { leftover = file }
        }
    }
}
