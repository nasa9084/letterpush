import Foundation

/// A post as listed and edited in the app, read from its Markdown file.
struct Post: Identifiable, Equatable, Hashable {
    /// Repository path of the Markdown file
    let path: String
    let slug: String
    let year: Int?
    var title: String
    var dateText: String?
    var date: Date?
    var isDraft: Bool
    var tags: [String]
    /// Value of the cover key (e.g. "images/eyecatch.jpg"), if any
    var cover: String?
    /// False when the front matter cannot be read (the post is still listed and its body editable)
    var frontMatterReadable: Bool

    var id: String { path }
}

extension BlogWorkspace {
    // MARK: Posts

    func posts() throws -> [Post] {
        try allPaths().compactMap { path in
            guard let match = profile.matchPost(path) else { return nil }
            return post(at: path, slug: match.slug, year: match.year)
        }
        .sorted { ($0.date ?? .distantPast, $0.path) > ($1.date ?? .distantPast, $1.path) }
    }

    func post(at path: String) -> Post? {
        guard let match = profile.matchPost(path) else { return nil }
        return post(at: path, slug: match.slug, year: match.year)
    }

    private func post(at path: String, slug: String, year: Int?) -> Post {
        guard let data = read(path), let fm = try? FrontMatter(parsing: String(decoding: data, as: UTF8.self)) else {
            return Post(path: path, slug: slug, year: year, title: slug, dateText: nil, date: nil, isDraft: false, tags: [],
                        cover: nil, frontMatterReadable: false)
        }
        let dateText = fm.string("date")
        return Post(path: path, slug: slug, year: year, title: fm.string("title") ?? slug, dateText: dateText,
                    date: dateText.flatMap(PostDate.parse), isDraft: fm.bool(profile.draftKey) == true,
                    tags: fm.list(profile.tagsKey) ?? [], cover: profile.coverKey.flatMap { fm.string($0) },
                    frontMatterReadable: true)
    }

    /// Creates a post from the template (uncommitted). Returns its path.
    func createPost(title: String, slug: String, date: Date) throws -> String {
        guard SiteProfile.isValidSlug(slug) else { throw WorkspaceError.invalidSlug }
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        let path = profile.postFilePath(slug: slug, year: year)
        guard !exists(path) else { throw WorkspaceError.postExists(path) }
        var text = profile.renderTemplate(title: title, slug: slug, date: date)
        // No eyecatch yet: leave the template's cover settings out until one is set
        if profile.coverKey != nil, profile.defaultCover == nil, var fm = try? FrontMatter(parsing: text) {
            profile.removeCover(from: &fm)
            text = fm.text
        }
        try write(path, Data(text.utf8))
        return path
    }

    // MARK: Front matter and body

    func frontMatter(of path: String) throws -> FrontMatter {
        guard let data = read(path), let fm = try? FrontMatter(parsing: String(decoding: data, as: UTF8.self)) else {
            throw WorkspaceError.frontMatterUnreadable
        }
        return fm
    }

    /// Applies `edit` to a post's front matter and saves the file.
    func updateFrontMatter(of path: String, _ edit: (inout FrontMatter) -> Void) throws {
        var fm = try frontMatter(of: path)
        edit(&fm)
        try write(path, Data(fm.text.utf8))
    }

    /// The body (everything after the front matter), or the whole file when there is no readable front matter.
    func body(of path: String) -> String {
        guard let data = read(path) else { return "" }
        let text = String(decoding: data, as: UTF8.self)
        return (try? FrontMatter(parsing: text))?.body ?? text
    }

    /// Saves a new body, keeping the front matter exactly as it is in the file now.
    func saveBody(_ body: String, of path: String) throws {
        guard let data = read(path) else { return }
        let text = String(decoding: data, as: UTF8.self)
        if var fm = try? FrontMatter(parsing: text) {
            fm.body = body
            try write(path, Data(fm.text.utf8))
        } else {
            try write(path, Data(body.utf8))
        }
    }

    // MARK: Tags

    /// Every tag used by any post, with the number of posts, most used first.
    func tagCounts() throws -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for post in try posts() {
            for tag in Set(post.tags) where tag != profile.placeholderTag { counts[tag, default: 0] += 1 }
        }
        return counts.map { ($0.key, $0.value) }.sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
    }

    /// Sets a post's tags, dropping the template's placeholder tag once a real tag is present.
    func setTags(_ tags: [String], of path: String) throws {
        var result = tags
        if let placeholder = profile.placeholderTag, result.contains(where: { $0 != placeholder }) {
            result.removeAll { $0 == placeholder }
        }
        try updateFrontMatter(of: path) { $0.setList(profile.tagsKey, result) }
    }

    // MARK: Images

    /// Image file names in a post's images directory (existing now, whether or not they are on the device).
    func imageNames(ofPost path: String) throws -> [String] {
        let directory = profile.imagesDirectory(ofPost: path) + "/"
        return try allPaths().filter { $0.hasPrefix(directory) && !$0.dropFirst(directory.count).contains("/") }
            .map { String($0.dropFirst(directory.count)) }
            .filter { ImageNaming.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// Saves an image into a post's images directory (uncommitted). Returns the reference used in Markdown and front matter.
    func addImage(_ data: Data, fileName: String, toPost path: String) throws -> String {
        let target = profile.imagesDirectory(ofPost: path) + "/" + fileName
        guard !exists(target) else { throw WorkspaceError.fileExists(fileName) }
        try write(target, data)
        return profile.imageReference(fileName: fileName)
    }

    /// A free base name for a new image ("eyecatch", "eyecatch-2", …).
    func uniqueImageBaseName(_ base: String, extension ext: String, inPost path: String) throws -> String {
        ImageNaming.unique(base: base, extension: ext, existing: Set(try imageNames(ofPost: path)))
    }

    /// Repository path that an image reference (as written in the post) points to.
    func imagePath(reference: String, ofPost path: String) -> String {
        SiteProfile.postDirectory(of: path) + "/" + reference
    }

    // MARK: Eyecatch

    enum CoverState: Equatable {
        /// The site has no cover key
        case unsupported
        /// Absent, or still the template's placeholder
        case unset
        /// Points to a file that does not exist
        case missing(String)
        case set(String)
    }

    func coverState(ofPost path: String) -> CoverState {
        guard let key = profile.coverKey else { return .unsupported }
        guard let value = (try? frontMatter(of: path))?.string(key), !value.isEmpty, value != profile.coverPlaceholder,
              !value.hasSuffix("/") else { return .unset }
        // Absolute URLs and site-wide paths are not checked
        if value.contains("://") || value.hasPrefix("/") { return .set(value) }
        return exists(imagePath(reference: value, ofPost: path)) ? .set(value) : .missing(value)
    }

    /// Points the cover at `reference` (nil: back to the template's default image, or the cover settings
    /// are removed if it has none).
    func setCover(_ reference: String?, ofPost path: String) throws {
        guard let key = profile.coverKey else { return }
        try updateFrontMatter(of: path) { fm in
            let hadCover = fm.contains(key)
            if let value = reference ?? profile.defaultCover {
                if !hadCover, let parent = key.split(separator: ".").first, let template = try? FrontMatter(parsing: profile.template) {
                    fm.insertBlock(String(parent), from: template)
                }
                fm.setString(key, value)
                if !hadCover {
                    for (extraKey, raw) in profile.coverExtras.sorted(by: { $0.key < $1.key }) where !fm.contains(extraKey) {
                        fm.setRaw(extraKey, raw: raw)
                    }
                }
            } else {
                profile.removeCover(from: &fm)
            }
        }
    }

    // MARK: Posts with changes

    /// Post paths (Markdown files) touched by uncommitted changes, including changes to their images.
    func postsWithUncommittedChanges() throws -> Set<String> {
        try postPaths(forChangedPaths: Set(changes.entries.keys))
    }

    func postsWithUnpushedCommits() throws -> Set<String> {
        try postPaths(forChangedPaths: unpushedPaths())
    }

    /// Changed files grouped by the post they belong to (files outside any post are under "").
    func uncommittedChangesByPost() throws -> [String: [String: ChangeKind]] {
        let postFiles = try allPostFiles()
        var result: [String: [String: ChangeKind]] = [:]
        for (path, kind) in uncommittedChanges() {
            result[owningPost(of: path, postFiles: postFiles) ?? "", default: [:]][path] = kind
        }
        return result
    }

    private func postPaths(forChangedPaths paths: Set<String>) throws -> Set<String> {
        let postFiles = try allPostFiles()
        return Set(paths.compactMap { owningPost(of: $0, postFiles: postFiles) })
    }

    /// Post files now, plus deleted ones (so changes to a deleted post still group under it).
    private func allPostFiles() throws -> Set<String> {
        var files = Set(try allPaths().filter { profile.matchPost($0) != nil })
        for (path, entry) in changes.entries where entry.deleted && profile.matchPost(path) != nil { files.insert(path) }
        return files
    }

    private func owningPost(of path: String, postFiles: Set<String>) -> String? {
        if postFiles.contains(path) { return path }
        var directory = SiteProfile.postDirectory(of: path)
        while !directory.isEmpty {
            if let post = postFiles.first(where: { SiteProfile.postDirectory(of: $0) == directory }) { return post }
            directory = SiteProfile.postDirectory(of: directory)
        }
        return nil
    }
}

enum ImageNaming {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "svg", "avif", "heic"]

    /// Letters, digits, "-" and "_" only (the name goes into URLs).
    static func isValidBaseName(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_"
        }
    }

    static func unique(base: String, extension ext: String, existing: Set<String>) -> String {
        if !existing.contains("\(base).\(ext)") { return base }
        var number = 2
        while existing.contains("\(base)-\(number).\(ext)") { number += 1 }
        return "\(base)-\(number)"
    }
}
