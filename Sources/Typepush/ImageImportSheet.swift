import SwiftUI

/// Confirms one picked photo: shows the converted result, and asks for the file name (and alt text for body images).
/// The caller stores the result.
struct ImageImportSheet: View {
    enum Purpose {
        /// An image in the body: asks for alt text, name defaults to when it was taken
        case body
        /// The eyecatch: name defaults to "eyecatch"
        case cover
    }

    struct Result {
        let prepared: ImageProcessor.Prepared
        let baseName: String
        let altText: String
        var fileName: String { "\(baseName).\(prepared.fileExtension)" }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let data: Data
    let purpose: Purpose
    /// File names already in the post's images directory
    let existingNames: Set<String>
    let onAdd: (Result) -> Void

    @State private var prepared: ImageProcessor.Prepared?
    @State private var baseName = ""
    @State private var altText = ""
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if let prepared {
                    Section {
                        if let image = UIImage(data: prepared.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 240)
                                .frame(maxWidth: .infinity)
                        }
                        Text(sizeSummary(prepared))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        HStack(spacing: 2) {
                            TextField("ファイル名", text: $baseName)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.asciiCapable)
                                .font(.body.monospaced())
                                .accessibilityIdentifier("image-name")
                            Text(verbatim: ".\(prepared.fileExtension)")
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("ファイル名")
                    } footer: {
                        if let nameError { Text(nameError).foregroundStyle(.red) }
                    }
                    if purpose == .body {
                        Section("代替テキスト") {
                            TextField("画像の説明", text: $altText)
                                .accessibilityIdentifier("image-alt")
                        }
                    }
                } else if let failure {
                    Text(failure).foregroundStyle(.red)
                } else {
                    ProgressView("変換しています")
                }
            }
            .navigationTitle(purpose == .cover ? "アイキャッチ" : "画像を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(purpose == .cover ? "設定" : "追加") {
                        guard let prepared else { return }
                        onAdd(Result(prepared: prepared, baseName: baseName, altText: altText.trimmingCharacters(in: .whitespaces)))
                        dismiss()
                    }
                    .disabled(prepared == nil || nameError != nil)
                    .accessibilityIdentifier("image-confirm")
                }
            }
            .task { await prepare() }
        }
    }

    private var nameError: String? {
        guard let prepared else { return nil }
        if baseName.isEmpty { return String(localized: "名前を入れてください") }
        if !ImageNaming.isValidBaseName(baseName) { return String(localized: "使えるのは英数字と - _ だけです") }
        if existingNames.contains("\(baseName).\(prepared.fileExtension)") { return String(localized: "同じ名前のファイルがあります") }
        return nil
    }

    private func prepare() async {
        let settings = model.config?.images ?? ImageProcessor.Settings()
        let data = data
        do {
            let result = try await Task.detached(priority: .userInitiated) { try ImageProcessor.prepare(data, settings: settings) }.value
            let base = purpose == .cover ? "eyecatch" : ImageProcessor.defaultBaseName(captureDate: result.captureDate)
            baseName = ImageNaming.unique(base: base, extension: result.fileExtension, existing: existingNames)
            prepared = result
        } catch {
            failure = AppModel.describe(error)
        }
    }

    private func sizeSummary(_ prepared: ImageProcessor.Prepared) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let before = "\(prepared.originalWidth)×\(prepared.originalHeight)・\(formatter.string(fromByteCount: Int64(prepared.originalBytes)))"
        let after = "\(prepared.pixelWidth)×\(prepared.pixelHeight)・\(formatter.string(fromByteCount: Int64(prepared.data.count)))"
        let format = prepared.fileExtension == "png" ? String(localized: "PNG のまま") : String(localized: "JPEG に変換")
        return String(localized: "\(before) → \(after)\n\(format)・位置情報などのメタデータを削除",
                      comment: "変換前と変換後の画像の大きさ。format は「PNG のまま」か「JPEG に変換」")
    }
}
