import Clibgit2
import Foundation

private let libgit2Initialized: Void = { _ = git_libgit2_init() }()

/// A bare repository on the device, used through libgit2 for local work only (no networking).
/// It may hold a partial object set: blobs over the fetch filter's limit are missing until requested.
final class LocalRepository {
    let path: URL
    private let repo: OpaquePointer

    /// Opens the bare repository at `path`, creating it if needed.
    init(path: URL) throws {
        _ = libgit2Initialized
        self.path = path
        var handle: OpaquePointer?
        if FileManager.default.fileExists(atPath: path.appendingPathComponent("HEAD").path) {
            try check(git_repository_open_bare(&handle, path.path), "git_repository_open_bare")
        } else {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try check(git_repository_init(&handle, path.path, 1), "git_repository_init")
        }
        repo = handle!
    }

    deinit {
        git_repository_free(repo)
    }

    // MARK: Objects and refs

    /// Adds the objects in `pack` (a packfile as received from the server) to the object database.
    /// Returns the number of objects indexed.
    @discardableResult
    func indexPack(_ pack: Data) throws -> UInt32 {
        let odb = try objectDatabase()
        defer { git_odb_free(odb) }
        let packDirectory = path.appendingPathComponent("objects/pack").path
        var options = git_indexer_options()
        try check(git_indexer_options_init(&options, UInt32(GIT_INDEXER_OPTIONS_VERSION)), "git_indexer_options_init")
        var indexer: OpaquePointer?
        try check(git_indexer_new(&indexer, packDirectory, 0, odb, &options), "git_indexer_new")
        defer { git_indexer_free(indexer) }
        var stats = git_indexer_progress()
        try pack.withUnsafeBytes { buffer in
            _ = try check(git_indexer_append(indexer, buffer.baseAddress, buffer.count, &stats), "git_indexer_append")
        }
        try check(git_indexer_commit(indexer, &stats), "git_indexer_commit")
        try check(git_odb_refresh(odb), "git_odb_refresh")
        return stats.indexed_objects
    }

    func hasObject(_ id: ObjectID) -> Bool {
        guard var oid = try? Self.oid(id), let odb = try? objectDatabase() else { return false }
        defer { git_odb_free(odb) }
        return git_odb_exists(odb, &oid) == 1
    }

    func setReference(_ name: String, to id: ObjectID) throws {
        var oid = try Self.oid(id)
        var reference: OpaquePointer?
        try check(git_reference_create(&reference, repo, name, &oid, 1, "letterpush"), "git_reference_create")
        git_reference_free(reference)
    }

    func referenceTarget(_ name: String) -> ObjectID? {
        var oid = git_oid()
        guard git_reference_name_to_id(&oid, repo, name) == 0 else { return nil }
        return Self.string(&oid)
    }

    /// Targets of every ref under `prefix` (e.g. "refs/remotes/origin/").
    func referenceTargets(prefix: String) -> [ObjectID] {
        var iterator: OpaquePointer?
        guard git_reference_iterator_glob_new(&iterator, repo, prefix + "*") == 0 else { return [] }
        defer { git_reference_iterator_free(iterator) }
        var targets: [ObjectID] = []
        var name: UnsafePointer<CChar>?
        while git_reference_next_name(&name, iterator) == 0, let name {
            if let target = referenceTarget(String(cString: name)) { targets.append(target) }
        }
        return targets
    }

    // MARK: Reading trees and blobs

    struct TreeEntry: Equatable {
        let path: String
        let blob: ObjectID
        let mode: UInt32

        var isSubmodule: Bool { mode == GIT_FILEMODE_COMMIT.rawValue }
    }

    /// Every file (blob or submodule) in the tree of commit `id`, by path.
    func files(commit id: ObjectID) throws -> [String: TreeEntry] {
        let index = try index(of: id)
        defer { git_index_free(index) }
        var result: [String: TreeEntry] = [:]
        let count = git_index_entrycount(index)
        result.reserveCapacity(count)
        for position in 0..<count {
            guard var entry = git_index_get_byindex(index, position)?.pointee else { continue }
            let path = String(cString: entry.path)
            result[path] = TreeEntry(path: path, blob: Self.string(&entry.id), mode: entry.mode)
        }
        return result
    }

    /// Contents of blob `id`, or nil when it is not on the device (left on the server by the fetch filter).
    func blobData(_ id: ObjectID) -> Data? {
        guard var oid = try? Self.oid(id) else { return nil }
        var blob: OpaquePointer?
        guard git_blob_lookup(&blob, repo, &oid) == 0 else { return nil }
        defer { git_blob_free(blob) }
        let size = Int(git_blob_rawsize(blob))
        guard size > 0, let content = git_blob_rawcontent(blob) else { return Data() }
        return Data(bytes: content, count: size)
    }

    /// The object ID `data` would have as a blob (without storing it).
    static func blobID(of data: Data) -> ObjectID {
        _ = libgit2Initialized
        var oid = git_oid()
        data.withUnsafeBytes { buffer in
            _ = git_odb_hash(&oid, buffer.baseAddress, buffer.count, GIT_OBJECT_BLOB)
        }
        return string(&oid)
    }

    struct CommitInfo {
        let id: ObjectID
        let parents: [ObjectID]
        let message: String
        let author: Author
        let authorTime: Date
        let authorOffsetMinutes: Int32
    }

    func commitInfo(_ id: ObjectID) throws -> CommitInfo {
        var oid = try Self.oid(id)
        var commit: OpaquePointer?
        try check(git_commit_lookup(&commit, repo, &oid), "git_commit_lookup")
        defer { git_commit_free(commit) }
        var parents: [ObjectID] = []
        for position in 0..<git_commit_parentcount(commit) {
            if var parent = git_commit_parent_id(commit, position)?.pointee { parents.append(Self.string(&parent)) }
        }
        let signature = git_commit_author(commit)!.pointee
        return CommitInfo(
            id: id, parents: parents,
            message: String(cString: git_commit_message(commit)),
            author: Author(name: String(cString: signature.name), email: String(cString: signature.email)),
            authorTime: Date(timeIntervalSince1970: TimeInterval(signature.when.time)),
            authorOffsetMinutes: signature.when.offset)
    }

    // MARK: History

    /// Commits reachable from `tip` but not from `hiding`, oldest first.
    func commits(from tip: ObjectID, hiding: [ObjectID]) throws -> [ObjectID] {
        var walk: OpaquePointer?
        try check(git_revwalk_new(&walk, repo), "git_revwalk_new")
        defer { git_revwalk_free(walk) }
        try check(git_revwalk_sorting(walk, GIT_SORT_TOPOLOGICAL.rawValue | GIT_SORT_REVERSE.rawValue), "git_revwalk_sorting")
        var tipOID = try Self.oid(tip)
        try check(git_revwalk_push(walk, &tipOID), "git_revwalk_push")
        for hidden in hiding where hidden != zeroObjectID && hasObject(hidden) {
            var oid = try Self.oid(hidden)
            try check(git_revwalk_hide(walk, &oid), "git_revwalk_hide")
        }
        var result: [ObjectID] = []
        var oid = git_oid()
        while git_revwalk_next(&oid, walk) == 0 { result.append(Self.string(&oid)) }
        return result
    }

    /// Whether `descendant` has `ancestor` in its history (or is it).
    func isAncestor(_ ancestor: ObjectID, of descendant: ObjectID) throws -> Bool {
        if ancestor == descendant { return true }
        var a = try Self.oid(ancestor)
        var d = try Self.oid(descendant)
        return try check(git_graph_descendant_of(repo, &d, &a), "git_graph_descendant_of") == 1
    }

    func mergeBase(_ one: ObjectID, _ two: ObjectID) throws -> ObjectID? {
        var a = try Self.oid(one)
        var b = try Self.oid(two)
        var out = git_oid()
        let code = git_merge_base(&out, repo, &a, &b)
        if code == GIT_ENOTFOUND.rawValue { return nil }
        try check(code, "git_merge_base")
        return Self.string(&out)
    }

    // MARK: Commit

    struct Author: Equatable, Codable {
        var name: String
        var email: String
    }

    /// One change to a commit's tree
    enum Change: Equatable {
        /// Store these contents at the path
        case write(Data)
        /// Point the path at an existing blob (used when replaying commits; the blob may be missing locally)
        case blob(ObjectID, mode: UInt32)
        case delete
    }

    /// Creates a commit on top of `parent` (nil for a root commit) whose tree is the parent's tree with `changes`
    /// applied. Only new blobs and the trees on their paths are written; missing blobs are never read.
    /// `authorTime` keeps the original time when replaying a commit (the committer time is always now).
    func commit(parent: ObjectID?, changes: [String: Change], message: String, author: Author,
                authorTime: (date: Date, offsetMinutes: Int32)? = nil) throws -> ObjectID {
        let index: OpaquePointer
        if let parent {
            index = try self.index(of: parent)
        } else {
            var empty: OpaquePointer?
            try check(git_index_new(&empty), "git_index_new")
            index = empty!
        }
        defer { git_index_free(index) }
        for (filePath, change) in changes {
            switch change {
            case let .write(contents):
                var blob = git_oid()
                try contents.withUnsafeBytes { buffer in
                    _ = try check(git_blob_create_from_buffer(&blob, repo, buffer.baseAddress, buffer.count), "git_blob_create_from_buffer")
                }
                try add(to: index, path: filePath, oid: blob, mode: GIT_FILEMODE_BLOB.rawValue, size: contents.count)
            case let .blob(id, mode):
                try add(to: index, path: filePath, oid: try Self.oid(id), mode: mode, size: 0)
            case .delete:
                let code = git_index_remove_bypath(index, filePath)
                if code != GIT_ENOTFOUND.rawValue { try check(code, "git_index_remove_bypath") }
            }
        }
        var treeOID = git_oid()
        try check(git_index_write_tree_to(&treeOID, index, repo), "git_index_write_tree_to")
        var tree: OpaquePointer?
        try check(git_tree_lookup(&tree, repo, &treeOID), "git_tree_lookup")
        defer { git_tree_free(tree) }

        var committer: UnsafeMutablePointer<git_signature>?
        try check(git_signature_now(&committer, author.name, author.email), "git_signature_now")
        defer { git_signature_free(committer) }
        var authorSignature: UnsafeMutablePointer<git_signature>?
        if let authorTime {
            try check(git_signature_new(&authorSignature, author.name, author.email,
                                        git_time_t(authorTime.date.timeIntervalSince1970), Int32(authorTime.offsetMinutes)),
                      "git_signature_new")
        } else {
            try check(git_signature_now(&authorSignature, author.name, author.email), "git_signature_now")
        }
        defer { git_signature_free(authorSignature) }

        var parentCommit: OpaquePointer?
        if let parent {
            var parentOID = try Self.oid(parent)
            try check(git_commit_lookup(&parentCommit, repo, &parentOID), "git_commit_lookup")
        }
        defer { if parentCommit != nil { git_commit_free(parentCommit) } }

        var commitOID = git_oid()
        var parents: [OpaquePointer?] = parentCommit.map { [$0] } ?? []
        try parents.withUnsafeMutableBufferPointer { buffer in
            _ = try check(git_commit_create(&commitOID, repo, nil, UnsafePointer(authorSignature), UnsafePointer(committer), nil,
                                        message, tree, buffer.count, buffer.baseAddress),
                      "git_commit_create")
        }
        return Self.string(&commitOID)
    }

    /// Paths whose entry differs between two commits' trees (`old` nil for a root commit), with the new entry
    /// (nil when deleted). Compares object IDs only: blob contents are never read.
    func changes(from old: ObjectID?, to new: ObjectID) throws -> [String: TreeEntry?] {
        let before = try old.map { try files(commit: $0) } ?? [:]
        let after = try files(commit: new)
        var result: [String: TreeEntry?] = [:]
        for (path, entry) in after where before[path] != entry { result[path] = .some(entry) }
        for path in before.keys where after[path] == nil { result[path] = .some(nil) }
        return result
    }

    // MARK: Push

    /// A packfile with the objects reachable from `tip` but not from any of `hiding` (commits the server has).
    /// Hidden commits that are not on the device are skipped.
    func packForPush(tip: ObjectID, hiding: [ObjectID]) throws -> (pack: Data, objectCount: Int) {
        var builder: OpaquePointer?
        try check(git_packbuilder_new(&builder, repo), "git_packbuilder_new")
        defer { git_packbuilder_free(builder) }
        var walk: OpaquePointer?
        try check(git_revwalk_new(&walk, repo), "git_revwalk_new")
        defer { git_revwalk_free(walk) }
        var tipOID = try Self.oid(tip)
        try check(git_revwalk_push(walk, &tipOID), "git_revwalk_push")
        for hidden in hiding where hidden != zeroObjectID && hasObject(hidden) {
            var oid = try Self.oid(hidden)
            try check(git_revwalk_hide(walk, &oid), "git_revwalk_hide")
        }
        // Marks the hidden commits' trees uninteresting, so unchanged trees (and missing blobs) are not visited
        try check(git_packbuilder_insert_walk(builder, walk), "git_packbuilder_insert_walk")
        var buffer = git_buf()
        try check(git_packbuilder_write_buf(&buffer, builder), "git_packbuilder_write_buf")
        defer { git_buf_dispose(&buffer) }
        let data = Data(bytes: buffer.ptr, count: buffer.size)
        return (data, Int(git_packbuilder_object_count(builder)))
    }

    // MARK: Helpers

    private func add(to index: OpaquePointer, path filePath: String, oid: git_oid, mode: UInt32, size: Int) throws {
        var entry = git_index_entry()
        entry.mode = mode
        entry.id = oid
        entry.file_size = UInt32(clamping: size)
        try filePath.withCString { cPath in
            entry.path = cPath
            try check(git_index_add(index, &entry), "git_index_add")
        }
    }

    private func objectDatabase() throws -> OpaquePointer {
        var odb: OpaquePointer?
        try check(git_repository_odb(&odb, repo), "git_repository_odb")
        return odb!
    }

    /// An in-memory index holding the tree of commit `id`.
    private func index(of id: ObjectID) throws -> OpaquePointer {
        var oid = try Self.oid(id)
        var commit: OpaquePointer?
        try check(git_commit_lookup(&commit, repo, &oid), "git_commit_lookup")
        defer { git_commit_free(commit) }
        var tree: OpaquePointer?
        try check(git_commit_tree(&tree, commit), "git_commit_tree")
        defer { git_tree_free(tree) }
        var index: OpaquePointer?
        try check(git_index_new(&index), "git_index_new")
        do {
            try check(git_index_read_tree(index, tree), "git_index_read_tree")
        } catch {
            git_index_free(index)
            throw error
        }
        return index!
    }

    static func oid(_ string: ObjectID) throws -> git_oid {
        var oid = git_oid()
        try check(git_oid_fromstr(&oid, string), "git_oid_fromstr")
        return oid
    }

    static func string(_ oid: inout git_oid) -> ObjectID {
        String(cString: git_oid_tostr_s(&oid))
    }
}
