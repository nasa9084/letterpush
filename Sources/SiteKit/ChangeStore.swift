import Foundation

/// Uncommitted edits, kept as plain files next to the bare repository. There is no full working tree:
/// a file's current contents are its entry here if there is one, otherwise the blob in the local branch.
final class ChangeStore {
    struct Entry: Codable, Equatable {
        /// The blob at this path in the local branch when the edit started (nil: the file is new)
        var base: ObjectID?
        var deleted: Bool
    }

    enum StoreError: LocalizedError {
        case badPath(String)
        var errorDescription: String? {
            switch self { case let .badPath(path): "Not a valid file path: \(path)" }
        }
    }

    let root: URL
    private(set) var entries: [String: Entry]

    private var manifestURL: URL { root.appendingPathComponent("manifest.json") }
    private var filesURL: URL { root.appendingPathComponent("files", isDirectory: true) }

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root.appendingPathComponent("files"), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: root.appendingPathComponent("manifest.json")) {
            entries = try JSONDecoder().decode([String: Entry].self, from: data)
        } else {
            entries = [:]
        }
    }

    /// The edited contents, or nil when the path has no entry or is deleted.
    func contents(_ path: String) -> Data? {
        guard let entry = entries[path], !entry.deleted, let url = try? fileURL(path) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Records new contents. `base` is kept from the first edit if the path already has an entry.
    func write(_ path: String, _ data: Data, base: ObjectID?) throws {
        let url = try fileURL(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        entries[path] = Entry(base: entries[path]?.base ?? base, deleted: false)
        try save()
    }

    func delete(_ path: String, base: ObjectID?) throws {
        if let url = try? fileURL(path) { try? FileManager.default.removeItem(at: url) }
        if base == nil && entries[path]?.base == nil {
            // A new file that was never committed: deleting it is just dropping the entry
            entries[path] = nil
        } else {
            entries[path] = Entry(base: entries[path]?.base ?? base, deleted: true)
        }
        try save()
    }

    func discard(_ path: String) throws {
        if let url = try? fileURL(path) { try? FileManager.default.removeItem(at: url) }
        entries[path] = nil
        try save()
    }

    func setBase(_ path: String, _ base: ObjectID?) throws {
        guard entries[path] != nil else { return }
        entries[path]?.base = base
        try save()
    }

    func discardAll() throws {
        try? FileManager.default.removeItem(at: filesURL)
        try FileManager.default.createDirectory(at: filesURL, withIntermediateDirectories: true)
        entries = [:]
        try save()
    }

    // MARK: Private

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(entries).write(to: manifestURL, options: .atomic)
    }

    /// Repository-relative path → file under files/. Refuses paths that could leave the directory.
    private func fileURL(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw StoreError.badPath(path)
        }
        return parts.reduce(filesURL) { $0.appendingPathComponent(String($1)) }
    }
}
