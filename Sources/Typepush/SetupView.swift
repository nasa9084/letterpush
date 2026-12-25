import SwiftUI

/// Connect a repository, then confirm what was detected about the site. The first run, and adding another site
/// (then `onClose` is set: it shows a cancel button, and is called once the site is added or the user cancels).
struct SetupView: View {
    @Environment(AppModel.self) private var model
    var onClose: (() -> Void)?
    @State private var url = ""
    @State private var token = ""
    @State private var name = ""
    @State private var email = ""
    @State private var connecting = false
    @State private var error: String?
    @State private var connection: AppModel.Connection?

    /// The token is asked on its own step: with the URL field on the same screen, iOS may take the URL field for the
    /// password's user name and then offers only the system keyboard there.
    @State private var askingToken = false

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            Form {
                if askingToken {
                    tokenStep
                } else {
                    repositoryStep
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(askingToken || onClose != nil ? .inline : .automatic)
            .toolbar {
                if let onClose, !askingToken {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("キャンセル") { onClose() }
                    }
                }
                if askingToken {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("戻る") {
                            askingToken = false
                            error = nil
                        }
                        .disabled(connecting)
                    }
                }
            }
            .navigationDestination(item: $connection) { connection in
                ProfileReviewView(connection: connection, token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                  onStarted: onClose)
            }
        }
        .onAppear(perform: fillAuthor)
        .onDisappear {
            // A connection fetched but not started leaves its files behind
            if let connection, model.repositories.contains(where: { $0.id == connection.config.id }) == false {
                model.abandon(connection)
            }
        }
    }

    /// When adding a site, start from the name and email of the open one
    private func fillAuthor() {
        guard onClose != nil, name.isEmpty, email.isEmpty, let author = model.config?.author else { return }
        name = author.name
        email = author.email
    }

    private var title: LocalizedStringKey {
        if askingToken { return "アクセストークン" }
        return onClose == nil ? "Typepush" : "サイトを追加"
    }

    @ViewBuilder private var repositoryStep: some View {
        Section {
            TextField("https://github.com/owner/repo", text: $url)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .textContentType(.URL)
                .accessibilityIdentifier("setup-url")
        } header: {
            Text("リポジトリの URL")
        }
        Section {
            TextField("名前", text: $name)
                .textContentType(.name)
                .accessibilityIdentifier("setup-name")
            TextField("メールアドレス", text: $email)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .accessibilityIdentifier("setup-email")
        } header: {
            Text("commit の名前とメール")
        }
        Section {
            Button("次へ") { askingToken = true }
                .disabled(!isRepositoryFilled)
                .accessibilityIdentifier("setup-next")
        }
    }

    @ViewBuilder private var tokenStep: some View {
        Section {
            LabeledContent("リポジトリ") {
                Text(parsedURL?.absoluteString ?? url).font(.caption.monospaced()).lineLimit(2)
            }
        }
        Section {
            SecureField("トークン", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("setup-token")
        } footer: {
            Text("GitHub の fine-grained personal access token（このリポジトリの Contents: Read and write）。この端末のキーチェーンにだけ保存します。")
        }
        if let error {
            Section {
                Text(error).foregroundStyle(.red)
            }
        }
        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text("つなぐ")
                    if connecting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(connecting || !isFilled)
            .accessibilityIdentifier("setup-connect")
        } footer: {
            if connecting { Text("リポジトリを取得しています。大きな画像はサーバに残し、記事と小さなファイルだけを取ります。") }
        }
    }

    private var isRepositoryFilled: Bool {
        parsedURL != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty && email.contains("@")
    }

    private var isFilled: Bool {
        isRepositoryFilled && !token.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var parsedURL: URL? {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.scheme == "https", url.host() != nil, url.path.split(separator: "/").count >= 2 else {
            return nil
        }
        return url
    }

    private func connect() async {
        guard let url = parsedURL else { return }
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            connection = try await model.connect(
                url: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                author: .init(name: name.trimmingCharacters(in: .whitespaces), email: email.trimmingCharacters(in: .whitespaces)))
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

extension AppModel.Connection: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.config.id == rhs.config.id }
    func hash(into hasher: inout Hasher) { hasher.combine(config.id) }
}

/// What was worked out about the site, for the user to check and correct before starting.
struct ProfileReviewView: View {
    @Environment(AppModel.self) private var model
    let connection: AppModel.Connection
    let token: String
    var onStarted: (() -> Void)?
    @State private var profile: SiteProfile
    @State private var error: String?

    init(connection: AppModel.Connection, token: String, onStarted: (() -> Void)? = nil) {
        self.connection = connection
        self.token = token
        self.onStarted = onStarted
        _profile = State(initialValue: connection.config.profile)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("リポジトリ", value: connection.config.displayName)
                LabeledContent("ブランチ", value: connection.config.branch)
            }
            if !connection.detection.guesses.isEmpty {
                Section {
                    Text("見つけられなかった項目があります。仮の値を入れたので、確かめてください。")
                        .foregroundStyle(.orange)
                }
            }
            ProfileFields(profile: $profile, guesses: Set(connection.detection.guesses))
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button("始める") { start() }
                    .accessibilityIdentifier("setup-start")
            }
        }
        .navigationTitle("サイトの設定")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func start() {
        do {
            try model.completeSetup(connection, profile: profile, token: token)
            onStarted?()
        } catch {
            self.error = AppModel.describe(error)
        }
    }
}

/// The editable parts of a site profile (setup and settings).
struct ProfileFields: View {
    @Binding var profile: SiteProfile
    var guesses: Set<String> = []

    var body: some View {
        Section {
            field("サイトのルート", text: $profile.siteRoot, key: "siteRoot", placeholder: String(localized: "（リポジトリの直下）"))
            field("記事の場所", text: $profile.postPath, key: "postPath", placeholder: "content/posts/{slug}/index.md")
            field("画像の場所", text: $profile.imagesDirectory, key: "", placeholder: "images")
        } header: {
            DescribedSectionHeader(Text("記事"),
                                   description: Text("記事の場所はサイトのルートからのパスで、{year}（年）と {slug} を使えます。画像の場所は記事のフォルダからのパスです。"))
        }
        Section {
            field("下書きのキー", text: $profile.draftKey, key: "", placeholder: "draft")
            field("タグのキー", text: $profile.tagsKey, key: "", placeholder: "tags")
            field("アイキャッチのキー", text: Binding(get: { profile.coverKey ?? "" },
                                                set: { profile.coverKey = $0.isEmpty ? nil : $0 }),
                  key: "", placeholder: String(localized: "（なし）"))
            field("ひな形の仮のタグ", text: Binding(get: { profile.placeholderTag ?? "" },
                                              set: { profile.placeholderTag = $0.isEmpty ? nil : $0 }),
                  key: "", placeholder: String(localized: "（なし）"))
        } header: {
            DescribedSectionHeader(Text("front matter"),
                                   description: Text("入れ子のキーは cover.image のように . でつなぎます。"))
        }
        Section {
            Text(profile.template)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        } header: {
            DescribedSectionHeader(Text(guesses.contains("template") ? "新規記事のひな形（仮）" : "新規記事のひな形"),
                                   description: Text("{{title}}・{{date}}・{{slug}} が新規記事の値に置き換わります。"))
        }
    }

    private func field(_ label: LocalizedStringKey, text: Binding<String>, key: String, placeholder: String) -> some View {
        LabeledContent {
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
        } label: {
            HStack(spacing: 4) {
                Text(label)
                if guesses.contains(key) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        }
    }
}
