import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var confirmingReset = false
    @State private var confirmingDisconnect = false
    @State private var showingPurchase = false
    @AppStorage(EditorSettings.syntaxKeyboardKey) private var usesSyntaxKeyboard = false

    var body: some View {
        NavigationStack {
            Form {
                if let config = model.config {
                    Section("リポジトリ") {
                        LabeledContent("URL") { Text(config.remoteURL.absoluteString).font(.caption.monospaced()).textSelection(.enabled) }
                        LabeledContent("ブランチ", value: config.branch)
                    }
                    Section("トークン") {
                        SecureField("新しいトークン", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("トークンを保存") {
                            model.setToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
                            token = ""
                        }
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Section("commit の名前とメール") {
                        TextField("名前", text: binding(config, \.author.name))
                        TextField("メールアドレス", text: binding(config, \.author.email))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                    }
                    Section {
                        Toggle("下書きを外す", isOn: binding(config, \.hooks.removeDraft))
                        Toggle("日付を公開した時刻にする", isOn: binding(config, \.hooks.setPublishDate))
                    } header: {
                        // The explanation goes right under the title, before the settings
                        VStack(alignment: .leading, spacing: 4) {
                            Text("push 前の処理")
                            Text("「commit して push」のとき、選んだ記事に commit の前に行います。日付はその push で初めて公開される記事だけ変えます。両方オフにすると、下書きのまま push できます。")
                                .font(.footnote)
                                .fontWeight(.regular)
                        }
                        // Before iOS 26, headers show Latin letters in capitals
                        .textCase(nil)
                    }
                    Section("画像") {
                        Stepper("長辺 \(config.images.maxLongEdge) px", value: binding(config, \.images.maxLongEdge), in: 512...4096, step: 256)
                        VStack(alignment: .leading) {
                            Text("JPEG の品質 \(Int((config.images.jpegQuality * 100).rounded()))")
                            Slider(value: binding(config, \.images.jpegQuality), in: 0.5...1.0, step: 0.05)
                        }
                    }
                    NavigationLink("サイトの設定") {
                        Form { ProfileFields(profile: binding(config, \.profile)) }
                            .navigationTitle("サイトの設定")
                    }
                    Section {
                        Button("端末のリポジトリを作り直す") { confirmingReset = true }
                        Button("このリポジトリとの接続を外す", role: .destructive) { confirmingDisconnect = true }
                    } footer: {
                        if model.repositories.count > 1 {
                            Text("作り直すとサーバから取り直します。接続を外すと、このサイトの記事のデータとトークンをこの端末から消し、ほかのサイトに切り替えます。")
                        } else {
                            Text("作り直すとサーバから取り直します。接続を外すと、この端末の記事のデータとトークンを消します。")
                        }
                    }
                }
                MultipleSitesSection(showingPurchase: $showingPurchase)
                SupportSection()
                Section {
                    Toggle("記法キーのあるキーボードを使う", isOn: $usesSyntaxKeyboard)
                } header: {
                    Text("エディタ")
                } footer: {
                    Text("Kanaria のように Markdown の記法キーを出すキーボードを使うときにオンにします。キーボードの上のバーから、見出し・太字・リンク・コード・リストのボタンを外し、画像とショートコードだけにします。この端末だけの設定です。")
                }
                Section {
                    Link("サポート", destination: URL(string: "https://typepush.web-apps.tech/")!)
                    Link("プライバシーポリシー", destination: URL(string: "https://privacy.web-apps.tech/#typepush")!)
                    NavigationLink("ライセンス") { LicensesView() }
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } }
            }
            .sheet(isPresented: $showingPurchase) { MultipleSitesSheet() }
            .confirmationDialog("端末のリポジトリを作り直しますか？", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("作り直す", role: .destructive) {
                    dismiss()
                    Task { await model.resetLocalRepository() }
                }
            } message: {
                Text(lossWarning)
            }
            .confirmationDialog("接続を外しますか？", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("外す", role: .destructive) {
                    dismiss()
                    model.disconnect()
                }
            } message: {
                Text(lossWarning)
            }
        }
    }

    private var lossWarning: String {
        let uncommitted = model.uncommittedPosts.count
        let unpushed = model.unpushedCount
        if uncommitted == 0 && unpushed == 0 { return String(localized: "サーバに送っていない変更はありません。") }
        return String(localized: "まだ commit していない記事が \(uncommitted) 件、push していない commit が \(unpushed) 件あります。これらはなくなります。")
    }

    /// A binding to a setting; reads `fallback` once the repository is disconnected (the view may still be on screen)
    private func binding<Value>(_ fallback: RepositoryConfig, _ keyPath: WritableKeyPath<RepositoryConfig, Value>) -> Binding<Value> {
        Binding(get: { (model.config ?? fallback)[keyPath: keyPath] }, set: { value in model.update { $0[keyPath: keyPath] = value } })
    }
}

struct LicensesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("libgit2").font(.headline)
                Text("Typepushはlibgit2を使っています。libgit2はGPLv2 with a special Linking Exceptionのもとで配布されています。")
                    .font(.callout)
                Text(libgit2License)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
            }
            .padding()
        }
        .navigationTitle("ライセンス")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var libgit2License: String {
        Bundle.main.url(forResource: "libgit2-COPYING", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "https://github.com/libgit2/libgit2/blob/main/COPYING"
    }
}
