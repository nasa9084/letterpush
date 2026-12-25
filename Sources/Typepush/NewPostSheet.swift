import PhotosUI
import SwiftUI

struct NewPostSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onCreate: (String) -> Void
    @State private var title = ""
    @State private var slug = ""
    @State private var coverItem: PhotosPickerItem?
    @State private var pickedCover: PickedImage?
    @State private var cover: ImageImportSheet.Result?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("タイトル") {
                    TextField("記事のタイトル", text: $title)
                        .accessibilityIdentifier("new-post-title")
                }
                Section {
                    TextField("my-first-post", text: $slug)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .accessibilityIdentifier("new-post-slug")
                    if let path {
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("slug")
                } footer: {
                    if !slug.isEmpty && !SiteProfile.isValidSlug(slug) {
                        Text("英小文字・数字・- だけが使えます").foregroundStyle(.red)
                    } else if let path, model.workspace?.exists(path) == true {
                        Text("同じ slug の記事が今年すでにあります").foregroundStyle(.red)
                    }
                }
                if model.config?.profile.coverKey != nil {
                    Section {
                        if let cover, let image = UIImage(data: cover.prepared.data) {
                            HStack {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 6))
                                Text(verbatim: "\(cover.baseName).\(cover.prepared.fileExtension)").font(.callout.monospaced())
                                Spacer()
                                Button("外す", role: .destructive) { self.cover = nil }
                            }
                        }
                        PhotosPicker(selection: $coverItem, matching: .images) {
                            Text(cover == nil ? "写真を選ぶ" : "選び直す")
                        }
                    } header: {
                        DescribedSectionHeader(Text("アイキャッチ（任意）"),
                                               description: Text("あとから記事の情報でも設定できます。"))
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("新規記事")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("作成") { create() }
                        .disabled(!canCreate)
                        .accessibilityIdentifier("new-post-create")
                }
            }
            .onChange(of: coverItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { pickedCover = PickedImage(data: data) }
                    coverItem = nil
                }
            }
            .sheet(item: $pickedCover) { picked in
                ImageImportSheet(data: picked.data, purpose: .cover, existingNames: []) { result in cover = result }
            }
        }
    }

    private var path: String? {
        guard SiteProfile.isValidSlug(slug), let profile = model.config?.profile else { return nil }
        return profile.postFilePath(slug: slug, year: Calendar(identifier: .gregorian).component(.year, from: Date()))
    }

    private var canCreate: Bool {
        guard let path else { return false }
        return !title.trimmingCharacters(in: .whitespaces).isEmpty && model.workspace?.exists(path) != true
    }

    private func create() {
        guard let workspace = model.workspace else { return }
        do {
            let path = try workspace.createPost(title: title.trimmingCharacters(in: .whitespaces), slug: slug, date: Date())
            if let cover {
                let reference = try workspace.addImage(cover.prepared.data, fileName: cover.fileName, toPost: path)
                try workspace.setCover(reference, ofPost: path)
            }
            model.refresh()
            onCreate(path)
            dismiss()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// A photo picked from the library, waiting to be imported
struct PickedImage: Identifiable {
    let id = UUID()
    let data: Data
}
