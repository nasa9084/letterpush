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
            try check(git_indexer_append(indexer, buffer.baseAddress, buffer.count, &stats), "git_indexer_append")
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

    /// Number of files in the commit's tree, and how many of their blobs are not on the device.
    func blobCounts(commit id: ObjectID) throws -> (files: Int, missing: Int) {
        let index = try index(of: id)
        defer { git_index_free(index) }
        let odb = try objectDatabase()
        defer { git_odb_free(odb) }
        let count = git_index_entrycount(index)
        var missing = 0
        for position in 0..<count {
            guard var entry = git_index_get_byindex(index, position)?.pointee else { continue }
            if entry.mode == GIT_FILEMODE_COMMIT.rawValue { continue } // submodule
            if git_odb_exists(odb, &entry.id) != 1 { missing += 1 }
        }
        return (count, missing)
    }

    // MARK: Commit

    struct Author {
        var name: String
        var email: String
    }

    /// Creates a commit whose parent is `parent` and whose tree is the parent's tree with `files` added or replaced
    /// (path → contents). Only the new blobs and the trees on their paths are written; missing blobs are never read.
    func commit(onto parent: ObjectID, files: [String: Data], message: String, author: Author) throws -> ObjectID {
        var parentOID = try Self.oid(parent)
        var parentCommit: OpaquePointer?
        try check(git_commit_lookup(&parentCommit, repo, &parentOID), "git_commit_lookup")
        defer { git_commit_free(parentCommit) }

        let index = try index(of: parent)
        defer { git_index_free(index) }
        for (filePath, contents) in files {
            var blob = git_oid()
            try contents.withUnsafeBytes { buffer in
                try check(git_blob_create_from_buffer(&blob, repo, buffer.baseAddress, buffer.count), "git_blob_create_from_buffer")
            }
            var entry = git_index_entry()
            entry.mode = GIT_FILEMODE_BLOB.rawValue
            entry.id = blob
            entry.file_size = UInt32(clamping: contents.count)
            try filePath.withCString { cPath in
                entry.path = cPath
                try check(git_index_add(index, &entry), "git_index_add")
            }
        }
        var treeOID = git_oid()
        try check(git_index_write_tree_to(&treeOID, index, repo), "git_index_write_tree_to")
        var tree: OpaquePointer?
        try check(git_tree_lookup(&tree, repo, &treeOID), "git_tree_lookup")
        defer { git_tree_free(tree) }

        var signature: UnsafeMutablePointer<git_signature>?
        try check(git_signature_now(&signature, author.name, author.email), "git_signature_now")
        defer { git_signature_free(signature) }

        var commitOID = git_oid()
        var parents: [OpaquePointer?] = [parentCommit]
        try parents.withUnsafeMutableBufferPointer { buffer in
            try check(git_commit_create(&commitOID, repo, nil, UnsafePointer(signature), UnsafePointer(signature), nil, message, tree, 1,
                                    buffer.baseAddress),
                      "git_commit_create")
        }
        return Self.string(&commitOID)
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
