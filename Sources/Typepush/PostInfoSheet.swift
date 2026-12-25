import SwiftUI

/// Edits the front matter keys the app understands. Each change is written right away, touching only that key's lines.
struct PostInfoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let path: String

    @State private var title = ""
    @State private var date = Date()
    @State private var dateEditable = false
    @State private var isDraft = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                if let post = model.post(path), post.frontMatterReadable, let profile = model.config?.profile {
                    Section("タイトル") {
                        TextField("タイトル", text: $title, axis: .vertical)
                            .accessibilityIdentifier("info-title")
                    }
                    Section {
                        if dateEditable {
                            DatePicker("日付", selection: $date)
                                .accessibilityIdentifier("info-date")
                        } else {
                            LabeledContent("日付", value: post.dateText ?? String(localized: "なし"))
                        }
                        Toggle("下書き", isOn: $isDraft)
                            .accessibilityIdentifier("info-draft")
                    } footer: {
                        if !dateEditable, post.dateText != nil { Text("この形式の日付はアプリでは変えられません。") }
                    }
                    Section("タグ") {
                        NavigationLink {
                            TagPickerView(path: path)
                        } label: {
                            Text(post.tags.isEmpty ? String(localized: "なし") : post.tags.map { "#\($0)" }.joined(separator: " "))
                                .foregroundStyle(post.tags.isEmpty ? .secondary : .primary)
                        }
                        .accessibilityIdentifier("info-tags")
                    }
                    if profile.coverKey != nil {
                        Section("アイキャッチ") {
                            NavigationLink {
                                CoverSheet(path: path)
                            } label: {
                                CoverSummary(path: path)
                            }
                            .accessibilityIdentifier("info-cover")
                        }
                    }
                    let others = otherKeys(profile: profile)
                    if !others.isEmpty {
                        Section {
                            ForEach(others, id: \.self) { line in
                                Text(line).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        } header: {
                            DescribedSectionHeader(Text("そのほかの項目"),
                                                   description: Text("これらはアプリでは変えられません。"))
                        }
                    }
                } else {
                    Text("front matter を読めません")
                }
            }
            .navigationTitle("記事の情報")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完了") { saveTitle(); dismiss() } }
            }
            .onAppear(perform: load)
            .onChange(of: date) { _, value in
                guard loaded, dateEditable else { return }
                model.perform { try $0.updateFrontMatter(of: path) { $0.setRaw("date", raw: PostDate.format(value)) } }
            }
            .onChange(of: isDraft) { _, value in
                guard loaded, let key = model.config?.profile.draftKey else { return }
                model.perform { try $0.updateFrontMatter(of: path) { fm in
                    if value { fm.setRaw(key, raw: "true") } else { fm.remove(key) }
                } }
            }
            .task(id: title) {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                saveTitle()
            }
            .onDisappear(perform: saveTitle)
        }
    }

    private func load() {
        guard let post = model.post(path) else { return }
        title = post.title
        if let parsed = post.date {
            date = parsed
            dateEditable = true
        } else {
            dateEditable = post.dateText == nil
        }
        isDraft = post.isDraft
        DispatchQueue.main.async { loaded = true }
    }

    private func saveTitle() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loaded, !trimmed.isEmpty, trimmed != model.post(path)?.title else { return }
        model.perform { try $0.updateFrontMatter(of: path) { $0.setString("title", trimmed) } }
    }

    /// Raw lines of the keys this sheet does not edit
    private func otherKeys(profile: SiteProfile) -> [String] {
        guard let fm = try? model.workspace?.frontMatter(of: path) else { return [] }
        let coverTop = profile.coverKey?.split(separator: ".").first.map(String.init)
        let edited: Set<String> = ["title", "date", profile.draftKey, profile.tagsKey]
        return fm.topLevelKeys.filter { !edited.contains($0) }.flatMap { key in
            fm.rawLines(key).filter { key != coverTop || !$0.trimmingCharacters(in: .whitespaces).hasPrefix(profile.coverKey!.split(separator: ".").last! + ":") }
        }
    }
}

/// One line describing the current eyecatch
struct CoverSummary: View {
    @Environment(AppModel.self) private var model
    let path: String

    var body: some View {
        switch model.workspace?.coverState(ofPost: path) ?? .unsupported {
        case let .set(reference):
            HStack {
                if let image = coverImage(reference) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Text(reference).font(.callout.monospaced()).lineLimit(1)
            }
        case let .missing(reference):
            Label("画像が見つかりません: \(reference)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .unset:
            Text("未設定").foregroundStyle(.secondary)
        case .unsupported:
            EmptyView()
        }
    }

    private func coverImage(_ reference: String) -> UIImage? {
        guard let workspace = model.workspace, let data = workspace.read(workspace.imagePath(reference: reference, ofPost: path)) else { return nil }
        return UIImage(data: data)
    }
}
