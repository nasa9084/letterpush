import SwiftUI

/// Lists the images already in a post's images directory, and puts the chosen one into the body as a Markdown image.
/// Images the fetch left on the server (too large to download) are listed too: they can be inserted, just not previewed.
struct PostImagesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let path: String
    /// The body as it is in the editor now (may be newer than the saved file), to show which images it already uses
    let bodyText: String
    /// Called with the Markdown to insert at the cursor
    let onInsert: (String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if names.isEmpty {
                    ContentUnavailableView("画像がありません", systemImage: "photo.stack",
                                           description: Text("この記事の \(imagesDirectory) にはまだ画像がありません。"))
                } else {
                    List(names, id: \.self) { name in
                        let data = data(name)
                        NavigationLink(value: name) {
                            PostImageRow(name: name, data: data, notes: notes(name, onDevice: data != nil))
                        }
                        .accessibilityIdentifier("post-image-\(name)")
                    }
                }
            }
            .navigationTitle("この記事の画像")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { name in
                PostImageInsertView(name: name, reference: reference(name), data: data(name)) { markdown in
                    onInsert(markdown)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
    }

    private var names: [String] {
        ((try? model.workspace?.imageNames(ofPost: path)) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var imagesDirectory: String { model.config?.profile.imagesDirectory ?? "images" }

    private func reference(_ name: String) -> String {
        model.config?.profile.imageReference(fileName: name) ?? "\(imagesDirectory)/\(name)"
    }

    private func repositoryPath(_ name: String) -> String {
        (model.workspace?.profile.imagesDirectory(ofPost: path) ?? "") + "/" + name
    }

    /// The file's contents, or nil if it is only on the server
    private func data(_ name: String) -> Data? {
        model.workspace?.read(repositoryPath(name))
    }

    /// Short notes under the name: where the image is used, and whether it is on the device
    private func notes(_ name: String, onDevice: Bool) -> [String] {
        var notes: [String] = []
        let reference = reference(name)
        if bodyText.contains("(\(reference))") || bodyText.contains("(\(reference) ") { notes.append(String(localized: "本文で使用中")) }
        if case let .set(cover) = model.workspace?.coverState(ofPost: path), cover == reference { notes.append(String(localized: "アイキャッチ")) }
        if model.workspace?.uncommittedChanges()[repositoryPath(name)] == .added { notes.append(String(localized: "未 commit")) }
        if !onDevice { notes.append(String(localized: "この端末にはありません")) }
        return notes
    }
}

/// One image in the list: a thumbnail (decoded off the main thread), the file name and its notes.
private struct PostImageRow: View {
    let name: String
    let data: Data?
    let notes: [String]
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color(.secondarySystemFill))
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else if data == nil {
                    Image(systemName: "icloud").foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                if !notes.isEmpty {
                    Text(notes.joined(separator: String(localized: "・", comment: "画像の注記を並べるときの区切り"))).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: name) { thumbnail = await PostImageThumbnail.make(data, maxPixel: 168) }
    }
}

/// Confirms one image: a larger preview and the alt text, then inserts it.
private struct PostImageInsertView: View {
    let name: String
    let reference: String
    let data: Data?
    let onInsert: (String) -> Void
    @State private var altText = ""
    @State private var preview: UIImage?

    var body: some View {
        Form {
            Section {
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 240)
                        .frame(maxWidth: .infinity)
                } else if data == nil {
                    Label("サーバにある画像です（この端末にはないので表示できません）。本文には入れられます。", systemImage: "icloud")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text(reference).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Section("代替テキスト") {
                TextField("画像の説明", text: $altText)
                    .accessibilityIdentifier("post-image-alt")
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("挿入") {
                    onInsert("![\(altText.trimmingCharacters(in: .whitespaces))](\(reference))")
                }
                .accessibilityIdentifier("post-image-insert")
            }
        }
        .task { preview = await PostImageThumbnail.make(data, maxPixel: 1024) }
    }
}

private enum PostImageThumbnail {
    static func make(_ data: Data?, maxPixel: Int) async -> UIImage? {
        guard let data else { return nil }
        return await Task.detached(priority: .userInitiated) {
            ImageProcessor.thumbnail(data, maxPixel: maxPixel).map { UIImage(cgImage: $0) }
        }.value
    }
}
