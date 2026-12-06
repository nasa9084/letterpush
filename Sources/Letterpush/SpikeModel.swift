import CryptoKit
import Foundation
import Observation
import Security

@Observable
@MainActor
final class SpikeModel {
    struct LogEntry: Identifiable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    enum Action { case fetch, commitAndPush, reset }

    var remoteURL: String { didSet { UserDefaults.standard.set(remoteURL, forKey: "remoteURL") } }
    var baseBranch: String { didSet { UserDefaults.standard.set(baseBranch, forKey: "baseBranch") } }
    var pushBranch: String { didSet { UserDefaults.standard.set(pushBranch, forKey: "pushBranch") } }
    var token: String {
        didSet { if let host = URL(string: remoteURL)?.host() { TokenStore.setToken(token, for: host) } }
    }
    private(set) var log: [LogEntry] = []
    private(set) var isRunning = false

    init() {
        let defaults = UserDefaults.standard
        remoteURL = defaults.string(forKey: "remoteURL") ?? "https://github.com/nasa9084/letterpush"
        baseBranch = defaults.string(forKey: "baseBranch") ?? "main"
        pushBranch = defaults.string(forKey: "pushBranch") ?? "spike/device-test"
        token = ""
        if let host = URL(string: remoteURL)?.host() { token = TokenStore.token(for: host) ?? "" }
    }

    func run(_ action: Action) {
        guard !isRunning else { return }
        isRunning = true
        Task {
            defer { isRunning = false }
            do {
                switch action {
                case .fetch: try await fetch()
                case .commitAndPush: try await commitAndPush()
                case .reset: try reset()
                }
            } catch {
                append(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: Steps

    private func fetch() async throws {
        let sync = try makeSync()
        let tips = try await sync.fetch(branches: [baseBranch])
        guard let tip = tips[baseBranch] else { throw GitError.notFound("branch \(baseBranch)") }
        let counts = try sync.local.blobCounts(commit: tip)
        append("\(baseBranch) = \(tip.prefix(7)): \(counts.files) files, \(counts.missing) blobs left on the server")
    }

    private func commitAndPush() async throws {
        let sync = try makeSync()
        let tips = try await sync.fetch(branches: [baseBranch, pushBranch])
        guard let baseTip = tips[baseBranch] else { throw GitError.notFound("branch \(baseBranch)") }
        // Commit on top of the push branch if it exists, otherwise start it from the base branch
        let old = tips[pushBranch] ?? zeroObjectID
        let parent = old == zeroObjectID ? baseTip : old

        let stamp = Self.stampFormatter.string(from: Date())
        var noise = Data(count: 300_000)
        noise.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        let files = [
            "spike/\(stamp).md": Data("# Spike \(stamp)\n\nPushed from Letterpush on a device.\n".utf8),
            "spike/\(stamp).bin": noise,
        ]
        let commit = try sync.local.commit(onto: parent, files: files, message: "Spike push \(stamp)",
                                           author: .init(name: "Letterpush spike", email: "letterpush@users.noreply.github.com"))
        append("Committed \(commit.prefix(7)) on \(parent.prefix(7))")
        try await sync.push(tip: commit, to: pushBranch, expectedOld: old)
    }

    private func reset() throws {
        let directory = try repositoryDirectory()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        append("Removed the local repository")
    }

    // MARK: Helpers

    private func makeSync() throws -> RemoteSync {
        guard let url = URL(string: remoteURL.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            throw GitError.notFound("https URL")
        }
        let local = try LocalRepository(path: repositoryDirectory())
        let client = SmartHTTPClient(remote: url, token: token.isEmpty ? nil : token)
        return RemoteSync(local: local, client: client) { [weak self] line in
            Task { @MainActor in self?.append(line) }
        }
    }

    /// Application Support/Repositories/<hash of the URL>
    private func repositoryDirectory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let digest = SHA256.hash(data: Data(remoteURL.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return support.appendingPathComponent("Repositories/\(digest)", isDirectory: true)
    }

    private func append(_ text: String, isError: Bool = false) {
        let time = Self.timeFormatter.string(from: Date())
        log.append(LogEntry(text: "\(time) \(text)", isError: isError))
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
