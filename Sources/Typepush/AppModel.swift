import Foundation
import Observation

/// One connected blog repository: everything the user entered or confirmed. Nothing here is built in.
struct RepositoryConfig: Codable, Equatable {
    var id: UUID
    var remoteURL: URL
    var branch: String
    var author: LocalRepository.Author
    var profile: SiteProfile
    var hooks: PushHooks
    var images: ImageProcessor.Settings

    /// "owner/repo" for display
    var displayName: String {
        let parts = remoteURL.path.split(separator: "/").suffix(2)
        return parts.joined(separator: "/").replacingOccurrences(of: ".git", with: "")
    }

    var tokenAccount: String { id.uuidString }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    var isError = false

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// Conflicts waiting for the user's choice, and what to run again with the choices.
struct PendingConflicts: Identifiable {
    let id = UUID()
    let conflicts: [BlogWorkspace.Conflict]
    let retry: ([String: BlogWorkspace.Resolution]) async -> Void
}

/// Every connected repository and which one is open. Saved as one file.
struct RepositoryList: Codable, Equatable {
    var repositories: [RepositoryConfig] = []
    var currentID: UUID?

    /// The open repository; the first one when the saved choice is gone
    var current: RepositoryConfig? { repositories.first { $0.id == currentID } ?? repositories.first }

    /// Adds the repository, or replaces the one with the same id
    mutating func upsert(_ config: RepositoryConfig) {
        if let index = repositories.firstIndex(where: { $0.id == config.id }) {
            repositories[index] = config
        } else {
            repositories.append(config)
        }
    }

    /// Removes the repository. When it was the open one, the first of the rest is opened
    mutating func remove(_ id: UUID) {
        repositories.removeAll { $0.id == id }
        if currentID == id || !repositories.contains(where: { $0.id == currentID }) { currentID = repositories.first?.id }
    }

    /// Reads the list, or the one repository saved by versions before multiple sites (`legacyURL`), which it moves into
    /// a new list file
    static func load(from url: URL, legacyURL: URL) -> RepositoryList {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: url), let list = try? decoder.decode(RepositoryList.self, from: data) {
            return list
        }
        guard let data = try? Data(contentsOf: legacyURL), let config = try? decoder.decode(RepositoryConfig.self, from: data) else {
            return RepositoryList()
        }
        let list = RepositoryList(repositories: [config], currentID: config.id)
        if (try? list.save(to: url)) != nil { try? FileManager.default.removeItem(at: legacyURL) }
        return list
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

@Observable
@MainActor
final class AppModel {
    /// How many sites can be connected without the multiple sites purchase
    static let freeRepositoryLimit = 1

    private(set) var list = RepositoryList()
    var config: RepositoryConfig? { list.current }
    var repositories: [RepositoryConfig] { list.repositories }
    private(set) var workspace: BlogWorkspace?
    private(set) var posts: [Post] = []
    private(set) var uncommittedPosts: Set<String> = []
    private(set) var unpushedPosts: Set<String> = []
    private(set) var unpushedCount = 0
    /// Increases whenever files change outside the editor (pull, push hooks, discards): editors reload
    private(set) var dataVersion = 0
    var isBusy = false
    var toast: Toast?
    var pendingConflicts: PendingConflicts?

    init() {
        list = RepositoryList.load(from: Self.listURL, legacyURL: Self.legacyConfigURL)
        if let config {
            workspace = try? Self.openWorkspace(config)
            refresh()
        }
    }

    /// Whether another site can be connected (the free limit, or the multiple sites purchase)
    func canAddRepository(unlocked: Bool) -> Bool { unlocked || repositories.count < Self.freeRepositoryLimit }

    /// Whether the user can move to another site. Without the purchase only the open one is usable (after a refund,
    /// the other sites stay on the device until the purchase is restored or they are removed)
    func canSwitchRepository(unlocked: Bool) -> Bool { unlocked }

    var token: String? { config.flatMap { TokenStore.token(for: $0.tokenAccount) } }

    // MARK: State

    func refresh() {
        guard let workspace else { return }
        posts = (try? workspace.posts()) ?? []
        uncommittedPosts = (try? workspace.postsWithUncommittedChanges()) ?? []
        unpushedPosts = (try? workspace.postsWithUnpushedCommits()) ?? []
        unpushedCount = (try? workspace.unpushedCommits().count) ?? 0
    }

    func post(_ path: String) -> Post? { posts.first { $0.path == path } ?? workspace?.post(at: path) }

    /// Runs an edit on the workspace, refreshes, and reports errors as a toast.
    func perform(reload: Bool = false, _ body: (BlogWorkspace) throws -> Void) {
        guard let workspace else { return }
        do {
            try body(workspace)
        } catch {
            show(error)
        }
        refresh()
        if reload { dataVersion += 1 }
    }

    func show(_ message: String) { toast = Toast(message: message) }

    func show(_ error: Error) { toast = Toast(message: Self.describe(error), isError: true) }

    // MARK: Setup

    struct Connection {
        let config: RepositoryConfig
        let detection: ProfileDetector.Result
        let workspace: BlogWorkspace
    }

    /// Connects to a repository and works out its site profile. Nothing is saved until `completeSetup`.
    func connect(url: URL, token: String, author: LocalRepository.Author) async throws -> Connection {
        let id = UUID()
        let client = SmartHTTPClient(remote: url, token: token)
        let refs = try await client.listRefs()
        guard let branch = refs.defaultBranch ?? refs.branches.first else { throw SetupError.emptyRepository }
        var config = RepositoryConfig(id: id, remoteURL: url, branch: branch, author: author, profile: .default,
                                      hooks: PushHooks(), images: ImageProcessor.Settings())
        let workspace = try Self.openWorkspace(config)
        let sync = BlogSync(workspace: workspace, remote: RemoteSync(local: workspace.local, client: client))
        _ = try await sync.pull()
        let files = try workspace.head.map { try workspace.local.files(commit: $0) } ?? [:]
        let detection = ProfileDetector.detect(paths: Array(files.keys)) { files[$0].flatMap { workspace.local.blobData($0.blob) } }
        config.profile = detection.profile
        return Connection(config: config, detection: detection, workspace: workspace)
    }

    func completeSetup(_ connection: Connection, profile: SiteProfile, token: String) throws {
        var config = connection.config
        config.profile = profile
        TokenStore.setToken(token, for: config.tokenAccount)
        var list = self.list
        list.upsert(config)
        list.currentID = config.id
        try save(list)
        connection.workspace.profile = profile
        workspace = connection.workspace
        refresh()
        dataVersion += 1
    }

    /// Opens another connected site. Nothing is lost: each site keeps its own files, commits and token
    func switchRepository(to id: UUID) {
        guard !isBusy, id != config?.id, let target = repositories.first(where: { $0.id == id }) else { return }
        var list = self.list
        list.currentID = id
        do {
            let workspace = try Self.openWorkspace(target)
            try save(list)
            self.workspace = workspace
            pendingConflicts = nil
            refresh()
            dataVersion += 1
        } catch {
            show(error)
        }
    }

    /// Removes a half-finished connection's files.
    func abandon(_ connection: Connection) {
        try? FileManager.default.removeItem(at: Self.directory(for: connection.config.id))
    }

    /// Forgets the open repository: settings, token and the files on this device. Another connected site, if any,
    /// is opened in its place.
    func disconnect() {
        guard let config else { return }
        TokenStore.setToken(nil, for: config.tokenAccount)
        try? FileManager.default.removeItem(at: Self.directory(for: config.id))
        var list = self.list
        list.remove(config.id)
        try? save(list)
        workspace = nil
        posts = []
        uncommittedPosts = []
        unpushedPosts = []
        unpushedCount = 0
        if let next = self.config {
            workspace = try? Self.openWorkspace(next)
            refresh()
        }
        dataVersion += 1
    }

    func update(_ change: (inout RepositoryConfig) -> Void) {
        guard var config else { return }
        change(&config)
        var list = self.list
        list.upsert(config)
        do {
            try save(list)
            workspace?.profile = config.profile
            workspace?.author = config.author
            refresh()
            dataVersion += 1
        } catch {
            show(error)
        }
    }

    func setToken(_ token: String) {
        guard let config else { return }
        TokenStore.setToken(token, for: config.tokenAccount)
        show(String(localized: "トークンを保存しました"))
    }

    /// Deletes the repository on this device and fetches it again (uncommitted changes and unpushed commits are lost).
    func resetLocalRepository() async {
        guard let config else { return }
        try? FileManager.default.removeItem(at: Self.directory(for: config.id))
        do {
            workspace = try Self.openWorkspace(config)
            refresh()
            await pull()
        } catch {
            show(error)
        }
    }

    // MARK: Sync

    private func makeSync() throws -> BlogSync {
        guard let workspace, let config else { throw SetupError.notConnected }
        let client = SmartHTTPClient(remote: config.remoteURL, token: token)
        return BlogSync(workspace: workspace, remote: RemoteSync(local: workspace.local, client: client))
    }

    func pull(resolutions: [String: BlogWorkspace.Resolution] = [:]) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await makeSync().pull(resolutions: resolutions)
            switch result {
            case .upToDate: show(String(localized: "最新です"))
            case .fastForwarded: show(String(localized: "取り込みました"))
            case let .rebased(count): show(String(localized: "取り込みました · 手元の commit \(count) 件を載せ直しました"))
            case let .conflicts(conflicts):
                pendingConflicts = PendingConflicts(conflicts: conflicts) { [weak self] in await self?.pull(resolutions: $0) }
            }
        } catch {
            show(error)
        }
        refresh()
        dataVersion += 1
    }

    /// Pushes local commits (pulling first).
    func push(resolutions: [String: BlogWorkspace.Resolution] = [:]) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await pushLocked(resolutions: resolutions)
    }

    private func pushLocked(resolutions: [String: BlogWorkspace.Resolution]) async {
        do {
            switch try await makeSync().push(resolutions: resolutions) {
            case .pushed(0): show(String(localized: "push するものはありません"))
            case let .pushed(count): show(String(localized: "push しました · \(count) commit"))
            case let .conflicts(conflicts):
                pendingConflicts = PendingConflicts(conflicts: conflicts) { [weak self] in await self?.push(resolutions: $0) }
            }
        } catch {
            show(error)
        }
        refresh()
        dataVersion += 1
    }

    /// Commits the changes of the chosen posts (and files outside posts, keyed by ""). With `push`, runs the
    /// push hooks on the posts first, then pushes. Returns false when nothing was committed.
    @discardableResult
    func commit(posts chosen: Set<String>, message: String, push: Bool) async -> Bool {
        guard let workspace, let config, !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            if push {
                let actions = workspace.plannedHookActions(posts: chosen.filter { !$0.isEmpty }.sorted(), hooks: config.hooks, now: Date())
                try workspace.applyHookActions(actions)
            }
            let byPost = try workspace.uncommittedChangesByPost()
            let paths = chosen.flatMap { byPost[$0].map { Array($0.keys) } ?? [] }
            try workspace.commit(paths: paths, message: message)
            dataVersion += 1
            refresh()
            if push {
                await pushLocked(resolutions: [:])
            } else {
                show(String(localized: "commit しました"))
            }
            return true
        } catch {
            show(error)
            refresh()
            dataVersion += 1
            return false
        }
    }

    // MARK: Storage

    private func save(_ list: RepositoryList) throws {
        try list.save(to: Self.listURL)
        self.list = list
    }

    private static var supportDirectory: URL {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
    }

    /// Every connected repository
    static var listURL: URL { supportDirectory.appendingPathComponent("repositories.json") }

    /// The one repository of versions before multiple sites; moved into `listURL` on the first launch
    static var legacyConfigURL: URL { supportDirectory.appendingPathComponent("repository.json") }

    static func directory(for id: UUID) -> URL {
        supportDirectory.appendingPathComponent("Repositories/\(id.uuidString)", isDirectory: true)
    }

    private static func openWorkspace(_ config: RepositoryConfig) throws -> BlogWorkspace {
        try BlogWorkspace(directory: directory(for: config.id), profile: config.profile, branch: config.branch, author: config.author)
    }

    // MARK: Errors

    enum SetupError: LocalizedError {
        case emptyRepository
        case notConnected
        var errorDescription: String? {
            switch self {
            case .emptyRepository: String(localized: "リポジトリにブランチがありません")
            case .notConnected: String(localized: "リポジトリにつながっていません")
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return String(localized: "オフラインです")
            case .timedOut: return String(localized: "時間内に応答がありませんでした")
            default: return String(localized: "通信できませんでした（\(urlError.code.rawValue)）")
            }
        }
        if case let GitError.http(status, _) = error {
            switch status {
            case 401, 403: return String(localized: "トークンが無効か、このリポジトリへの権限がありません")
            case 404: return String(localized: "リポジトリが見つかりません（URL か権限を確認してください）")
            default: return String(localized: "サーバがエラーを返しました（HTTP \(status)）")
            }
        }
        if case RemoteSync.PushError.remoteMoved = error { return String(localized: "サーバのブランチが進んでいます。もう一度試してください") }
        return error.localizedDescription
    }
}
