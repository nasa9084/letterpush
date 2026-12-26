import SwiftUI

/// Uncommitted changes grouped by post: choose posts, then commit (and push).
struct ChangesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The post the sheet was opened from (only it is checked at first); nil checks everything
    let focusPost: String?

    @State private var groups: [String: [String: BlogWorkspace.ChangeKind]] = [:]
    @State private var chosen: Set<String> = []
    @State private var message = ""
    @State private var messageEdited = false

    var body: some View {
        NavigationStack {
            Form {
                if groups.isEmpty {
                    Section {
                        Text("commit していない変更はありません").foregroundStyle(.secondary)
                    }
                }
                ForEach(groupKeys, id: \.self) { key in
                    Section {
                        Button { toggle(key) } label: {
                            HStack {
                                Image(systemName: chosen.contains(key) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(chosen.contains(key) ? Color.accentColor : .secondary)
                                Text(title(of: key)).foregroundStyle(.primary)
                            }
                        }
                        .accessibilityIdentifier("changes-choose")
                        ForEach(groups[key]!.keys.sorted(), id: \.self) { file in
                            NavigationLink {
                                DiffView(path: file)
                            } label: {
                                FileChangeRow(path: file, kind: groups[key]![file]!, postPath: key)
                            }
                        }
                    }
                }
                if !groups.isEmpty {
                    Section("commit メッセージ") {
                        TextField("メッセージ", text: Binding(get: { message }, set: { message = $0; messageEdited = true }), axis: .vertical)
                            .accessibilityIdentifier("commit-message")
                    }
                }
                if model.unpushedCount > 0 {
                    Section("未 push の commit") {
                        Label("未 push の commit が \(model.unpushedCount) 件あります。「commit して push」でまとめて push します。",
                              systemImage: "arrow.up.circle")
                            .font(.callout)
                    }
                }
                if !notices.isEmpty {
                    Section("push の前に") {
                        ForEach(notices, id: \.self) { Text($0).font(.callout) }
                    }
                }
                Section {
                    Button("commit して push") { Task { await commit(push: true) } }
                        .bold()
                        .disabled(!canCommit)
                        .accessibilityIdentifier("commit-and-push")
                    Button("commit") { Task { await commit(push: false) } }
                        .disabled(!canCommit)
                        .accessibilityIdentifier("commit-only")
                    if groups.isEmpty && model.unpushedCount > 0 {
                        Button("push") { Task { await model.push(); dismiss() } }
                            .disabled(model.isBusy)
                    }
                }
            }
            .navigationTitle("変更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                if model.isBusy { ToolbarItem(placement: .confirmationAction) { ProgressView() } }
            }
            .onAppear(perform: load)
        }
    }

    private var groupKeys: [String] {
        groups.keys.sorted { a, b in
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            return title(of: a) < title(of: b)
        }
    }

    private var canCommit: Bool {
        !chosen.isEmpty && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isBusy
    }

    private func title(of key: String) -> String {
        key.isEmpty ? String(localized: "記事以外のファイル") : (model.post(key)?.title ?? key)
    }

    private func load() {
        groups = (try? model.workspace?.uncommittedChangesByPost()) ?? [:]
        if let focusPost, groups[focusPost] != nil {
            chosen = [focusPost]
        } else {
            chosen = Set(groups.keys)
        }
        updateMessage()
    }

    private func toggle(_ key: String) {
        if chosen.contains(key) { chosen.remove(key) } else { chosen.insert(key) }
        updateMessage()
    }

    private func updateMessage() {
        guard !messageEdited else { return }
        let posts = chosen.filter { !$0.isEmpty }.sorted()
        if posts.count == 1, let path = posts.first {
            let slug = model.post(path)?.slug ?? path
            message = groups[path]?[path] == .added ? "Add \(slug)" : "Update \(slug)"
        } else if posts.count > 1 {
            message = "Update \(posts.count) posts"
        } else if !chosen.isEmpty {
            message = "Update files"
        } else {
            message = ""
        }
    }

    /// What will happen on "commit して push", and eyecatch warnings
    private var notices: [String] {
        guard let workspace = model.workspace, let config = model.config else { return [] }
        let posts = chosen.filter { !$0.isEmpty }.sorted()
        var lines: [String] = []
        let time = Date().formatted(date: .omitted, time: .shortened)
        for action in workspace.plannedHookActions(posts: posts, hooks: config.hooks, now: Date()) {
            let steps = [action.removesDraft ? String(localized: "下書きを外す") : nil,
                         action.newDate != nil ? String(localized: "日付を \(time) にする") : nil].compactMap { $0 }
            let separator = String(localized: "、", comment: "push 前の処理を並べるときの区切り")
            lines.append(String(localized: "push 前の処理: \(action.title) — \(steps.joined(separator: separator))",
                                comment: "記事のタイトルと、その記事に push 前に行う処理"))
        }
        for path in posts {
            switch workspace.coverState(ofPost: path) {
            case .unset, .missing: lines.append(String(localized: "アイキャッチが未設定: \(model.post(path)?.title ?? path)"))
            case .set, .unsupported: break
            }
        }
        return lines
    }

    private func commit(push: Bool) async {
        if await model.commit(posts: chosen, message: message.trimmingCharacters(in: .whitespacesAndNewlines), push: push) {
            dismiss()
        } else {
            load()
        }
    }
}

struct FileChangeRow: View {
    @Environment(AppModel.self) private var model
    let path: String
    let kind: BlogWorkspace.ChangeKind
    let postPath: String

    var body: some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(color)
                .frame(width: 36, alignment: .leading)
            Text(displayPath).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var label: String {
        switch kind {
        case .added: String(localized: "mark.added", defaultValue: "新規", comment: "変更の一覧で、新しく足したファイルの印")
        case .modified: String(localized: "mark.modified", defaultValue: "変更", comment: "変更の一覧で、書き換えたファイルの印")
        case .deleted: String(localized: "mark.deleted", defaultValue: "削除", comment: "変更の一覧で、消したファイルの印")
        }
    }

    private var color: Color {
        switch kind {
        case .added: .green
        case .modified: .blue
        case .deleted: .red
        }
    }

    /// Path relative to the post's directory
    private var displayPath: String {
        let directory = SiteProfile.postDirectory(of: postPath) + "/"
        return !postPath.isEmpty && path.hasPrefix(directory) ? String(path.dropFirst(directory.count)) : path
    }

    private var detail: String {
        guard let workspace = model.workspace else { return "" }
        if ImageNaming.imageExtensions.contains((path as NSString).pathExtension.lowercased()) {
            guard let data = workspace.read(path) else { return "" }
            return ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        }
        let old = workspace.committedBlob(path).flatMap { workspace.local.blobData($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let new = workspace.read(path).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let diff = LineDiff(old: old, new: new)
        return "+\(diff.added) −\(diff.removed)"
    }
}

struct DiffView: View {
    @Environment(AppModel.self) private var model
    let path: String

    var body: some View {
        Group {
            if ImageNaming.imageExtensions.contains((path as NSString).pathExtension.lowercased()) {
                imageDiff
            } else {
                textDiff
            }
        }
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var oldData: Data? {
        guard let workspace = model.workspace else { return nil }
        return workspace.committedBlob(path).flatMap { workspace.local.blobData($0) }
    }

    private var textDiff: some View {
        let diff = LineDiff(old: oldData.map { String(decoding: $0, as: UTF8.self) } ?? "",
                            new: model.workspace?.read(path).map { String(decoding: $0, as: UTF8.self) } ?? "")
        return ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.lines.enumerated()), id: \.offset) { _, line in
                    switch line {
                    case let .same(text): row(" ", text, .clear)
                    case let .added(text): row("+", text, .green.opacity(0.15))
                    case let .removed(text): row("−", text, .red.opacity(0.15))
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func row(_ mark: String, _ text: String, _ background: Color) -> some View {
        Text(verbatim: "\(mark) \(text)")
            .font(.caption.monospaced())
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
    }

    private var imageDiff: some View {
        Form {
            if let oldData {
                Section("前") { image(oldData) }
            }
            if let data = model.workspace?.read(path) {
                Section("後") { image(data) }
            } else {
                Section { Text("削除") }
            }
        }
    }

    private func image(_ data: Data) -> some View {
        Group {
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280)
            }
            Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Asks which side to keep for each conflicting file, then runs the pull / push again.
struct ConflictSheet: View {
    @Environment(\.dismiss) private var dismiss
    let pending: PendingConflicts
    @State private var choices: [String: BlogWorkspace.Resolution] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("サーバとこの端末の両方で変わったファイルがあります。どちらを残すか選んでください。")
                        .font(.callout)
                }
                ForEach(pending.conflicts) { conflict in
                    Section {
                        Picker(conflict.path, selection: Binding(get: { choices[conflict.path] ?? .mine },
                                                                  set: { choices[conflict.path] = $0 })) {
                            Text("この端末の内容").tag(BlogWorkspace.Resolution.mine)
                            Text("サーバの内容").tag(BlogWorkspace.Resolution.theirs)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        DescribedSectionHeader(Text(conflict.path).font(.caption.monospaced()),
                                               description: Text(conflict.kind == .uncommitted ? "まだ commit していない変更です" : "commit 済みの変更です"))
                    }
                }
            }
            .navigationTitle("衝突")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("やめる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("決定") {
                        var resolutions = choices
                        for conflict in pending.conflicts where resolutions[conflict.path] == nil { resolutions[conflict.path] = .mine }
                        dismiss()
                        Task { await pending.retry(resolutions) }
                    }
                }
            }
        }
    }
}
