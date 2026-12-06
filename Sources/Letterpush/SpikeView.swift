import SwiftUI

/// Spike screen: checks the git layer on a real device (filtered fetch, commit, push).
struct SpikeView: View {
    @State private var model = SpikeModel()

    var body: some View {
        NavigationStack {
            Form {
                Section("リポジトリ") {
                    TextField("URL", text: $model.remoteURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    LabeledContent("取ってくるブランチ") {
                        TextField("main", text: $model.baseBranch)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    LabeledContent("push 先のブランチ") {
                        TextField("spike/device-test", text: $model.pushBranch)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Section {
                    SecureField("fine-grained personal access token", text: $model.token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("トークン")
                } footer: {
                    Text("このリポジトリの Contents: Read and write だけを許可したもの。この端末のキーチェーンに保存します。")
                }
                Section {
                    Button("fetch だけ") { model.run(.fetch) }
                    Button("試しのファイルを commit して push") { model.run(.commitAndPush) }
                    Button("端末のリポジトリを消す", role: .destructive) { model.run(.reset) }
                } footer: {
                    Text("push すると、push 先のブランチに spike/日時.md と 300KB の spike/日時.bin を足した commit を作ります。")
                }
                .disabled(model.isRunning)
                Section("ログ") {
                    if model.isRunning { ProgressView() }
                    ForEach(model.log.reversed()) { entry in
                        Text(entry.text)
                            .font(.caption.monospaced())
                            .foregroundStyle(entry.isError ? .red : .primary)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Letterpush spike")
        }
    }
}
