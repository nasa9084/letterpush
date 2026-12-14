import PhotosUI
import SwiftUI

/// Edits one post's body. Front matter is edited in PostInfoSheet; saving is automatic.
struct EditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let path: String

    @State private var text = ""
    /// The body as last loaded from or saved to the file
    @State private var synced = ""
    @State private var controller = EditorController()
    @State private var showingInfo = false
    @State private var showingCover = false
    @State private var showingChanges = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showingPhotoPicker = false
    @State private var showingPostImages = false
    @State private var importQueue: [PickedImage] = []
    @State private var importing: PickedImage?
    @State private var confirmingDiscard = false

    var body: some View {
        VStack(spacing: 0) {
            if let post = model.post(path) {
                PostHeader(post: post, coverState: model.workspace?.coverState(ofPost: path) ?? .unsupported)
                    .contentShape(Rectangle())
                    .onTapGesture { if post.frontMatterReadable { showingInfo = true } }
                Divider()
            }
            MarkdownTextView(text: $text, controller: controller)
        }
        // The text view makes room for the keyboard itself (KeyboardInsetTextView), so its size stays put
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // No navigation title: PostHeader already shows the post's title
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("写真から追加", systemImage: "photo.on.rectangle") { showingPhotoPicker = true }
                    Button("この記事の画像から選ぶ", systemImage: "photo.stack") { save(); showingPostImages = true }
                } label: {
                    Image(systemName: "photo.badge.plus")
                }
                .accessibilityLabel("画像を追加")
                .accessibilityIdentifier("editor-add-image")
                Menu {
                    Button("記事の情報", systemImage: "info.circle") { showingInfo = true }
                        .disabled(model.post(path)?.frontMatterReadable != true)
                    if model.config?.profile.coverKey != nil {
                        Button("アイキャッチ", systemImage: "photo") { showingCover = true }
                            .disabled(model.post(path)?.frontMatterReadable != true)
                    }
                    Button("変更と commit", systemImage: "arrow.up.arrow.down") { save(); showingChanges = true }
                    Button("ファイルの場所をコピー", systemImage: "doc.on.doc") { UIPasteboard.general.string = path }
                    Button("未 commit の変更を取り消す", systemImage: "arrow.uturn.backward", role: .destructive) { confirmingDiscard = true }
                        .disabled(!model.uncommittedPosts.contains(path))
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("editor-menu")
            }
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $photoItems, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) { importQueue.append(PickedImage(data: data)) }
                }
                photoItems = []
                importNext()
            }
        }
        .sheet(item: $importing, onDismiss: importNext) { picked in
            ImageImportSheet(data: picked.data, purpose: .body, existingNames: existingImageNames) { result in
                addImage(result)
            }
        }
        .sheet(isPresented: $showingPostImages) {
            PostImagesSheet(path: path, bodyText: text) { markdown in controller.insert(markdown) }
        }
        .sheet(isPresented: $showingInfo) { PostInfoSheet(path: path) }
        .sheet(isPresented: $showingCover) { NavigationStack { CoverSheet(path: path) } }
        .sheet(isPresented: $showingChanges) { ChangesSheet(focusPost: path) }
        .confirmationDialog("未 commit の変更を取り消しますか？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("取り消す", role: .destructive) { discardChanges() }
        } message: {
            Text("この記事の、まだ commit していない変更（画像を含む）がなくなります。")
        }
        .onAppear {
            controller.onInsertImage = { showingPhotoPicker = true }
            controller.onInsertExistingImage = { save(); showingPostImages = true }
            loadShortcodes()
            load()
        }
        .task(id: text) {
            // Save one second after typing stops
            guard text != synced else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            save()
        }
        .onChange(of: model.dataVersion) { _, _ in
            save()
            load()
            loadShortcodes()
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { save() } }
        .onDisappear { save() }
        .onChange(of: showingInfo) { _, showing in if showing { save() } }
        .onChange(of: showingCover) { _, showing in if showing { save() } }
    }

    private var existingImageNames: Set<String> {
        Set((try? model.workspace?.imageNames(ofPost: path)) ?? [])
    }

    /// The site's shortcodes for the shortcode menu (Hugo's built-ins plus the site's layouts/shortcodes).
    private func loadShortcodes() {
        guard let workspace = model.workspace else { return }
        controller.shortcodes = ShortcodeCatalog.available(paths: (try? workspace.allPaths()) ?? [],
                                                           siteRoot: workspace.profile.siteRoot, read: workspace.read)
    }

    private func load() {
        guard let workspace = model.workspace else { return }
        let body = workspace.body(of: path)
        synced = body
        if body != text { text = body }
    }

    private func save() {
        guard text != synced, let workspace = model.workspace, workspace.exists(path) else { return }
        synced = text
        let wasUncommitted = model.uncommittedPosts.contains(path)
        do {
            try workspace.saveBody(text, of: path)
        } catch {
            model.show(error)
        }
        // Refresh the list badges only when they change
        if !wasUncommitted || (try? workspace.postsWithUncommittedChanges().contains(path)) != true { model.refresh() }
    }

    private func importNext() {
        guard importing == nil, !importQueue.isEmpty else { return }
        importing = importQueue.removeFirst()
    }

    private func addImage(_ result: ImageImportSheet.Result) {
        save()
        model.perform { workspace in
            let reference = try workspace.addImage(result.prepared.data, fileName: result.fileName, toPost: path)
            controller.insert("![\(result.altText)](\(reference))")
        }
    }

    private func discardChanges() {
        model.perform(reload: true) { workspace in
            for file in try workspace.uncommittedChangesByPost()[path].map({ Array($0.keys) }) ?? [] { try workspace.discard(file) }
        }
    }
}

/// The front matter at a glance, above the body. Tap to edit.
struct PostHeader: View {
    let post: Post
    let coverState: BlogWorkspace.CoverState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(post.title).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                if post.isDraft { Badge(text: "下書き", color: .orange) }
                switch coverState {
                case .set: Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel("アイキャッチあり")
                case .unset, .missing: Image(systemName: "photo").foregroundStyle(.orange).accessibilityLabel("アイキャッチが未設定")
                case .unsupported: EmptyView()
                }
                if post.frontMatterReadable { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
            }
            if post.frontMatterReadable {
                Text(([post.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? post.dateText] + post.tags.map { "#\($0)" })
                    .compactMap { $0 }.joined(separator: "  "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("front matter を読めません（本文だけ編集できます）")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("post-header")
    }
}
