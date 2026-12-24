import Foundation

/// How one site lays out its posts. Filled in by `ProfileDetector` from the repository, then editable by the user;
/// nothing here is specific to one blog.
struct SiteProfile: Codable, Equatable {
    /// Directory of the site inside the repository ("" for the repository root), without a trailing slash
    var siteRoot: String
    /// Path of a post's Markdown file relative to `siteRoot`, with {year} and {slug} (e.g. content/post/{year}/{slug}/index.md)
    var postPath: String
    /// Directory for a post's images, relative to the post's directory
    var imagesDirectory: String
    /// New-post template: a Markdown file with {{title}}, {{date}} and {{slug}}
    var template: String
    var draftKey: String
    var tagsKey: String
    /// Front matter key of the eyecatch image ("cover.image"), or nil when the site has none
    var coverKey: String?
    /// Raw lines added with the cover key when the post has none yet (key → raw YAML value), e.g. cover.relative: true
    var coverExtras: [String: String]
    /// The tag a new post starts with until real tags are chosen ("untagged"), if the template has one
    var placeholderTag: String?

    static let `default` = SiteProfile(
        siteRoot: "", postPath: "content/posts/{slug}/index.md", imagesDirectory: "images",
        template: "---\ntitle: {{title}}\ndate: {{date}}\ndraft: true\n---\n\n",
        draftKey: "draft", tagsKey: "tags", coverKey: nil, coverExtras: [:], placeholderTag: nil)

    // MARK: Paths

    /// Repository path of the post with this slug, created in `year`.
    func postFilePath(slug: String, year: Int) -> String {
        join(siteRoot, postPath.replacingOccurrences(of: "{year}", with: String(year)).replacingOccurrences(of: "{slug}", with: slug))
    }

    /// Whether `path` (repository-relative) is a post, and its slug and year (nil if the pattern has no {year}).
    func matchPost(_ path: String) -> (slug: String, year: Int?)? {
        guard let regex = postRegex,
              let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) else { return nil }
        func group(_ name: String) -> String? {
            let range = match.range(withName: name)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: path) else { return nil }
            return String(path[swiftRange])
        }
        guard let slug = group("slug") else { return nil }
        return (slug, group("year").flatMap(Int.init))
    }

    /// Directory of a post file ("…/slug" for "…/slug/index.md").
    static func postDirectory(of postFile: String) -> String {
        guard let slash = postFile.lastIndex(of: "/") else { return "" }
        return String(postFile[..<slash])
    }

    /// The images directory of a post, repository-relative.
    func imagesDirectory(ofPost postFile: String) -> String {
        join(Self.postDirectory(of: postFile), imagesDirectory)
    }

    /// How the body links an image in the images directory.
    func imageReference(fileName: String) -> String {
        join(imagesDirectory, fileName)
    }

    /// The cover value that means "no image yet" (the template's own value, e.g. "images/"), or nil.
    var coverPlaceholder: String? {
        guard let coverKey, let fm = try? FrontMatter(parsing: template) else { return nil }
        return fm.string(coverKey)
    }

    /// The template's cover value when it is a real image every post starts with, rather than an empty value or
    /// a bare directory ("images/").
    var defaultCover: String? {
        coverPlaceholder.flatMap { $0.isEmpty || $0.hasSuffix("/") ? nil : $0 }
    }

    /// Removes the cover settings from a post's front matter: the whole block (`cover:` with its image, relative, …),
    /// or only the app's own keys under `params:`, which Hugo sites share with unrelated settings.
    func removeCover(from fm: inout FrontMatter) {
        guard let coverKey else { return }
        let parent = coverKey.split(separator: ".").first.map(String.init) ?? coverKey
        guard parent == "params", parent != coverKey else { return fm.remove(parent) }
        for key in [coverKey] + coverExtras.keys { fm.remove(key) }
        if fm.rawLines(parent).count == 1 { fm.remove(parent) }
    }

    // MARK: New posts

    /// The new post's file contents.
    func renderTemplate(title: String, slug: String, date: Date) -> String {
        template
            .replacingOccurrences(of: "{{title}}", with: YAMLScalar.format(title))
            .replacingOccurrences(of: "{{slug}}", with: YAMLScalar.format(slug))
            .replacingOccurrences(of: "{{date}}", with: PostDate.format(date))
    }

    static func isValidSlug(_ slug: String) -> Bool {
        !slug.isEmpty && slug.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
            && !slug.hasPrefix("-") && !slug.hasSuffix("-")
    }

    // MARK: Private

    private var postRegex: NSRegularExpression? {
        var pattern = NSRegularExpression.escapedPattern(for: join(siteRoot, postPath))
        pattern = pattern.replacingOccurrences(of: "\\{year\\}", with: "(?<year>[0-9]{4})")
            .replacingOccurrences(of: "\\{slug\\}", with: "(?<slug>[^/]+)")
        return try? NSRegularExpression(pattern: "^" + pattern + "$")
    }

    private func join(_ a: String, _ b: String) -> String {
        a.isEmpty ? b : (b.isEmpty ? a : a + "/" + b)
    }
}

/// Dates as Hugo front matter writes them (2026-12-07T02:29:00+09:00).
enum PostDate {
    static func format(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }

    static func parse(_ text: String) -> Date? {
        let formats = ["yyyy-MM-dd'T'HH:mm:ssxxx", "yyyy-MM-dd'T'HH:mm:ss.SSSxxx", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss xx",
                       "yyyy-MM-dd HH:mm:ssxxx", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mmxxx", "yyyy-MM-dd"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text.trimmingCharacters(in: .whitespaces)) { return date }
        }
        return nil
    }
}
