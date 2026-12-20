import SwiftUI

/// List of posts beside the editor (two columns on wide screens, a stack on narrow ones).
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?

    var body: some View {
        NavigationSplitView {
            PostListView(selection: $selection)
        } detail: {
            if let selection, model.workspace?.exists(selection) == true {
                EditorView(path: selection)
                    .id(selection)
            } else {
                ContentUnavailableView("記事を選んでください", systemImage: "doc.text")
            }
        }
    }
}

struct PostListView: View {
    @Environment(AppModel.self) private var model
    @Environment(PurchaseStore.self) private var store
    @Binding var selection: String?
    @State private var search = ""
    @State private var showingNewPost = false
    @State private var showingChanges = false
    @State private var showingSettings = false
    @State private var addingSite = false
    @State private var showingPurchase = false
    @State private var discarding: Post?

    var body: some View {
        List(selection: $selection) {
            if model.unpushedCount > 0 {
                Section {
                    Button {
                        Task { await model.push() }
                    } label: {
                        Label("未 push の commit が \(model.unpushedCount) 件 · push", systemImage: "arrow.up.circle")
                    }
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("unpushed-banner")
                }
            }
            if !changed.isEmpty {
                Section("変更あり") {
                    ForEach(changed) { row($0) }
                }
            }
            ForEach(byYear, id: \.year) { group in
                Section(group.year.map(String.init) ?? String(localized: "日付なし")) {
                    ForEach(group.posts) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, prompt: "タイトルで探す")
        .refreshable { await model.pull() }
        .overlay {
            if model.posts.isEmpty {
                ContentUnavailableView("記事がありません", systemImage: "doc.text",
                                       description: Text("＋ で最初の記事を書けます。"))
            }
        }
        .navigationTitle(model.config?.displayName ?? "Letterpush")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { siteMenu }
            ToolbarItem(placement: .topBarLeading) {
                Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("設定")
                    .accessibilityIdentifier("open-settings")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model.isBusy { ProgressView() }
                Button { showingChanges = true } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel("変更と commit")
                    .accessibilityIdentifier("open-changes")
                Button { showingNewPost = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("新規記事")
                    .accessibilityIdentifier("new-post")
            }
        }
        .sheet(isPresented: $showingNewPost) {
            NewPostSheet { path in selection = path }
        }
        .sheet(isPresented: $showingChanges) {
            ChangesSheet(focusPost: nil)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $addingSite) {
            SetupView { addingSite = false }
        }
        .sheet(isPresented: $showingPurchase) {
            MultipleSitesSheet()
        }
        .confirmationDialog("未 commit の変更を取り消しますか？", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible, presenting: discarding) { post in
            Button("取り消す", role: .destructive) { discard(post) }
        } message: { post in
            Text("「\(post.title)」の、まだ commit していない変更（画像を含む）がなくなります。")
        }
    }

    /// The site's name, which opens the list of sites to move to another or add one
    private var siteMenu: some View {
        Menu {
            Section("サイト") {
                ForEach(model.repositories, id: \.id) { repository in
                    Button {
                        if model.canSwitchRepository(unlocked: store.isUnlocked) {
                            model.switchRepository(to: repository.id)
                        } else {
                            showingPurchase = true
                        }
                    } label: {
                        if repository.id == model.config?.id {
                            Label(repository.displayName, systemImage: "checkmark")
                        } else {
                            Text(repository.displayName)
                        }
                    }
                    .disabled(model.isBusy)
                }
            }
            Button {
                if model.canAddRepository(unlocked: store.isUnlocked) {
                    addingSite = true
                } else {
                    showingPurchase = true
                }
            } label: {
                Label("サイトを追加", systemImage: "plus")
            }
            .accessibilityIdentifier("add-site")
        } label: {
            HStack(spacing: 4) {
                Text(model.config?.displayName ?? "Letterpush")
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .accessibilityLabel("サイトを切り替える")
        .accessibilityIdentifier("site-menu")
    }

    private func row(_ post: Post) -> some View {
        NavigationLink(value: post.path) {
            PostRow(post: post, uncommitted: model.uncommittedPosts.contains(post.path),
                    unpushed: model.unpushedPosts.contains(post.path))
        }
        .swipeActions(edge: .trailing) {
            if model.uncommittedPosts.contains(post.path) {
                Button("変更を取り消す", role: .destructive) { discarding = post }
            }
        }
    }

    private func discard(_ post: Post) {
        model.perform(reload: true) { workspace in
            let byPost = try workspace.uncommittedChangesByPost()
            for path in byPost[post.path].map({ Array($0.keys) }) ?? [] { try workspace.discard(path) }
        }
        if selection == post.path, model.workspace?.exists(post.path) != true { selection = nil }
    }

    private var filtered: [Post] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.posts }
        return model.posts.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.slug.localizedCaseInsensitiveContains(query) }
    }

    private var changed: [Post] {
        filtered.filter { model.uncommittedPosts.contains($0.path) || model.unpushedPosts.contains($0.path) }
    }

    private var byYear: [(year: Int?, posts: [Post])] {
        let calendar = Calendar(identifier: .gregorian)
        let groups = Dictionary(grouping: filtered) { post in post.date.map { calendar.component(.year, from: $0) } ?? post.year }
        return groups.map { ($0.key, $0.value) }.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }
}

struct PostRow: View {
    let post: Post
    let uncommitted: Bool
    let unpushed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(post.title)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text([post.date.map { $0.formatted(date: .numeric, time: .omitted) }, post.slug].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if post.isDraft { Badge(text: "下書き", color: .orange) }
                if uncommitted { Badge(text: "未 commit", color: .blue) }
                if unpushed { Badge(text: "未 push", color: .purple) }
                if !post.frontMatterReadable { Badge(text: "front matter を読めません", color: .red) }
            }
        }
    }
}

struct Badge: View {
    let text: LocalizedStringKey
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
    }
}
