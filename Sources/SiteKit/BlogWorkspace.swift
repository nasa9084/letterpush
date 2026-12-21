import Foundation

/// A blog checked out on the device: the bare repository, the uncommitted changes, and the site profile.
/// Everything here works without the network; `sync` and `push` add the remote.
///
/// Branches: commits are made on refs/heads/<branch> (the local branch); refs/remotes/origin/<branch> is the
/// server's branch as last fetched. Files the fetch filter left on the server are never needed to commit.
final class BlogWorkspace {
    let local: LocalRepository
    let changes: ChangeStore
    var profile: SiteProfile
    var branch: String
    var author: LocalRepository.Author

    init(directory: URL, profile: SiteProfile, branch: String, author: LocalRepository.Author) throws {
        local = try LocalRepository(path: directory.appendingPathComponent("repository.git", isDirectory: true))
        changes = try ChangeStore(root: directory.appendingPathComponent("changes", isDirectory: true))
        self.profile = profile
        self.branch = branch
        self.author = author
    }

    var localRef: String { "refs/heads/\(branch)" }
    var remoteRef: String { RemoteSync.remoteRef(branch) }
    /// The local branch's tip (nil before the first fetch)
    var head: ObjectID? { local.referenceTarget(localRef) }
    /// The server's branch tip as last fetched (nil if the branch is not on the server yet)
    var remoteHead: ObjectID? { local.referenceTarget(remoteRef) }

    // MARK: Files

    /// Current contents of a file: the uncommitted edit if any, otherwise the committed blob
    /// (nil if the file does not exist, or its blob was left on the server).
    func read(_ path: String) -> Data? {
        if let entry = changes.entries[path] { return entry.deleted ? nil : changes.contents(path) }
        guard let blob = committedBlob(path) else { return nil }
        return local.blobData(blob)
    }

    /// Whether the file exists now (committed or added, and not deleted). True even if its blob is not on the device.
    func exists(_ path: String) -> Bool {
        if let entry = changes.entries[path] { return !entry.deleted }
        return committedBlob(path) != nil
    }

    func write(_ path: String, _ data: Data) throws {
        let base = committedBlob(path)
        if base == LocalRepository.blobID(of: data) {
            try changes.discard(path) // back to the committed contents
        } else {
            try changes.write(path, data, base: base)
        }
    }

    func delete(_ path: String) throws {
        let base = committedBlob(path)
        if base == nil {
            try changes.discard(path)
        } else {
            try changes.delete(path, base: base)
        }
    }

    func discard(_ path: String) throws { try changes.discard(path) }

    /// Every path in the local branch plus added files, minus deleted ones.
    func allPaths() throws -> [String] {
        var paths = Set(try headFiles().keys)
        for (path, entry) in changes.entries {
            if entry.deleted { paths.remove(path) } else { paths.insert(path) }
        }
        return paths.sorted()
    }

    enum ChangeKind: Equatable {
        case added, modified, deleted
    }

    /// Uncommitted changes (path → kind).
    func uncommittedChanges() -> [String: ChangeKind] {
        changes.entries.mapValues { entry in entry.deleted ? .deleted : (entry.base == nil ? .added : .modified) }
    }

    /// Committed blob of `path` in the local branch.
    func committedBlob(_ path: String) -> ObjectID? {
        (try? headFiles())?[path]?.blob
    }

    // MARK: Commit

    /// Commits the uncommitted changes of `paths` on the local branch. Returns the new commit.
    @discardableResult
    func commit(paths: [String], message: String) throws -> ObjectID {
        var treeChanges: [String: LocalRepository.Change] = [:]
        for path in paths {
            guard let entry = changes.entries[path] else { continue }
            if entry.deleted {
                treeChanges[path] = .delete
            } else if let data = changes.contents(path) {
                treeChanges[path] = .write(data)
            }
        }
        guard !treeChanges.isEmpty else { throw WorkspaceError.nothingToCommit }
        let commit = try local.commit(parent: head, changes: treeChanges, message: message, author: author)
        try local.setReference(localRef, to: commit)
        cachedHeadFiles = nil
        for path in treeChanges.keys { try changes.discard(path) }
        return commit
    }

    /// Local commits the server's branch does not have, oldest first.
    func unpushedCommits() throws -> [ObjectID] {
        guard let head else { return [] }
        return try local.commits(from: head, hiding: remoteHead.map { [$0] } ?? [])
    }

    /// Paths changed by unpushed commits.
    func unpushedPaths() throws -> Set<String> {
        guard let head, head != remoteHead else { return [] }
        let base = try remoteHead.flatMap { try local.mergeBase($0, head) }
        return Set(try local.changes(from: base, to: head).keys)
    }

    // MARK: Bringing in the server's branch

    enum Resolution: String, Codable {
        /// Keep this device's version
        case mine
        /// Take the server's version
        case theirs
    }

    struct Conflict: Equatable, Identifiable {
        enum Kind: Equatable {
            /// A local commit and the server both changed the file
            case committed
            /// An uncommitted edit, and the server changed the file since the edit started
            case uncommitted
        }
        let path: String
        let kind: Kind
        var id: String { path }
    }

    enum IntegrationResult: Equatable {
        case upToDate
        case fastForwarded
        /// Local commits were replayed on top of the server's branch
        case rebased(commits: Int)
        /// Nothing was changed: resolve these (with `resolutions`) and integrate again
        case conflicts([Conflict])
    }

    /// Moves the local branch onto `remoteTip` (the server's branch, already fetched): fast-forward when there are
    /// no local commits, otherwise replays them on top. Uncommitted edits are kept. All-or-nothing: on conflicts
    /// nothing changes. `resolutions` decide conflicting paths (both for replayed commits and uncommitted edits).
    func integrate(remoteTip: ObjectID?, resolutions: [String: Resolution] = [:]) throws -> IntegrationResult {
        guard let remoteTip else { return .upToDate } // the branch is not on the server yet: everything is local
        guard let head else {
            try local.setReference(localRef, to: remoteTip)
            cachedHeadFiles = nil
            return .fastForwarded
        }
        if try head == remoteTip || local.isAncestor(remoteTip, of: head) { return .upToDate }

        var conflicts: [Conflict] = []
        var newHead = remoteTip
        var plannedCommits: [(changes: [String: LocalRepository.Change], info: LocalRepository.CommitInfo)] = []
        let fastForward = try local.isAncestor(head, of: remoteTip)

        if !fastForward {
            let base = try local.mergeBase(head, remoteTip)
            let ours = try local.commits(from: head, hiding: [remoteTip])
            let upstream = try local.changes(from: base, to: remoteTip)
            for commit in ours {
                let info = try local.commitInfo(commit)
                var apply: [String: LocalRepository.Change] = [:]
                for (path, entry) in try local.changes(from: info.parents.first, to: commit) {
                    let change: LocalRepository.Change = entry.map { .blob($0.blob, mode: $0.mode) } ?? .delete
                    if let theirs = upstream[path], theirs != entry {
                        switch resolutions[path] {
                        case .mine: apply[path] = change
                        case .theirs: continue
                        case nil:
                            if !conflicts.contains(where: { $0.path == path }) { conflicts.append(Conflict(path: path, kind: .committed)) }
                        }
                    } else if upstream[path] == nil {
                        apply[path] = change
                    }
                }
                plannedCommits.append((apply, info))
            }
        }

        // Uncommitted edits against the server's version of their files
        let newFiles = try local.files(commit: remoteTip)
        var newBases: [String: ObjectID?] = [:]
        var dropped: [String] = []
        for (path, entry) in changes.entries {
            // Where the file will end up after integration: the server's blob unless a local commit changes it
            let ours = plannedCommits.reversed().lazy.compactMap { $0.changes[path] }.first
            let target: ObjectID?
            switch ours {
            case let .blob(id, _): target = id
            case .delete: target = nil
            case .write, nil: target = newFiles[path]?.blob
            }
            guard target != entry.base else { continue }
            let current = entry.deleted ? nil : changes.contents(path).map(LocalRepository.blobID(of:))
            if current == target {
                dropped.append(path) // the server already has the same result
                continue
            }
            if ours != nil || entry.base == nil && target == nil {
                newBases[path] = target // only our own commits moved it: no conflict
                continue
            }
            switch resolutions[path] {
            case .mine: newBases[path] = target
            case .theirs: dropped.append(path)
            case nil:
                if !conflicts.contains(where: { $0.path == path }) { conflicts.append(Conflict(path: path, kind: .uncommitted)) }
            }
        }
        if !conflicts.isEmpty { return .conflicts(conflicts.sorted { $0.path < $1.path }) }

        var replayed = 0
        for planned in plannedCommits where !planned.changes.isEmpty {
            newHead = try local.commit(parent: newHead, changes: planned.changes, message: planned.info.message,
                                       author: planned.info.author,
                                       authorTime: (planned.info.authorTime, planned.info.authorOffsetMinutes))
            replayed += 1
        }
        try local.setReference(localRef, to: newHead)
        cachedHeadFiles = nil
        for path in dropped { try changes.discard(path) }
        for (path, base) in newBases { try changes.setBase(path, base) }
        return fastForward ? .fastForwarded : .rebased(commits: replayed)
    }

    // MARK: Private

    private var cachedHeadFiles: (head: ObjectID, files: [String: LocalRepository.TreeEntry])?

    private func headFiles() throws -> [String: LocalRepository.TreeEntry] {
        guard let head else { return [:] }
        if let cachedHeadFiles, cachedHeadFiles.head == head { return cachedHeadFiles.files }
        let files = try local.files(commit: head)
        cachedHeadFiles = (head, files)
        return files
    }
}

enum WorkspaceError: LocalizedError, Equatable {
    case nothingToCommit
    case postExists(String)
    case invalidSlug
    case invalidFileName
    case fileExists(String)
    case frontMatterUnreadable

    var errorDescription: String? {
        switch self {
        case .nothingToCommit: String(localized: "コミットする変更がありません")
        case let .postExists(path): String(localized: "同じ記事がすでにあります: \(path)")
        case .invalidSlug: String(localized: "slug に使えるのは英小文字・数字・- だけです")
        case .invalidFileName: String(localized: "ファイル名に使えるのは英数字と - _ だけです")
        case let .fileExists(name): String(localized: "同じ名前のファイルがすでにあります: \(name)")
        case .frontMatterUnreadable: String(localized: "front matter を読めません")
        }
    }
}
