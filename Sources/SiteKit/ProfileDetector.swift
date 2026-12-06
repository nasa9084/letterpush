import Foundation

/// Works out a `SiteProfile` from a repository's files, so nothing about a particular blog is built in.
/// Currently understands Hugo-style layouts (config file + content/ + archetypes/, page bundles).
enum ProfileDetector {
    struct Result {
        var profile: SiteProfile
        /// Things that could not be detected and fell back to defaults (shown to the user to check)
        var guesses: [String]
    }

    static let configNames: Set<String> = ["hugo.toml", "hugo.yaml", "hugo.yml", "hugo.json", "config.toml", "config.yaml",
                                           "config.yml", "config.json"]

    /// `paths`: every file in the repository. `read`: contents of a file (nil if not on the device).
    static func detect(paths: [String], read: (String) -> Data?) -> Result {
        var profile = SiteProfile.default
        var guesses: [String] = []

        // Site root: the shallowest directory with a Hugo config file
        let configs = paths.filter { configNames.contains(fileName($0)) && !$0.contains("/themes/") && !$0.hasPrefix("themes/") }
        if let config = configs.min(by: { depth($0) < depth($1) }) {
            profile.siteRoot = directory(config)
        } else {
            guesses.append("siteRoot")
        }
        let prefix = profile.siteRoot.isEmpty ? "" : profile.siteRoot + "/"

        // Post layout: the most common shape of page bundles (…/<slug>/index.md) under content/
        var shapes: [String: [String]] = [:]
        for path in paths where path.hasPrefix(prefix + "content/") && fileName(path) == "index.md" {
            let relative = String(path.dropFirst(prefix.count))
            var parts = relative.split(separator: "/").map(String.init)
            guard parts.count >= 4 else { continue } // content/<section>/<slug>/index.md at least
            parts[parts.count - 2] = "{slug}"
            for i in 1..<(parts.count - 2) where isYear(parts[i]) { parts[i] = "{year}" }
            shapes[parts.joined(separator: "/"), default: []].append(path)
        }
        let posts: [String]
        if let best = shapes.max(by: { $0.value.count < $1.value.count || ($0.value.count == $1.value.count && $0.key > $1.key) }) {
            profile.postPath = best.key
            posts = best.value
        } else {
            guesses.append("postPath")
            posts = []
        }

        // Template: the archetype for the posts' section, else the default archetype
        let section = profile.postPath.split(separator: "/").dropFirst().first.map(String.init) ?? "posts"
        let archetypes = ["archetypes/\(section)/index.md", "archetypes/\(section).md", "archetypes/default.md"].map { prefix + $0 }
        if let archetype = archetypes.compactMap({ read($0) }).first,
           let template = convertArchetype(String(decoding: archetype, as: UTF8.self)) {
            profile.template = template
        } else {
            guesses.append("template")
        }

        // Eyecatch and its companion keys: what most recent posts use
        let sample = posts.sorted().suffix(50).compactMap { read($0).flatMap { try? FrontMatter(parsing: String(decoding: $0, as: UTF8.self)) } }
        let templateFrontMatter = try? FrontMatter(parsing: profile.template)
        for key in ["cover.image", "image", "images", "featured_image", "thumbnail"] {
            let uses = sample.filter { $0.string(key) != nil }.count + (templateFrontMatter?.contains(key) == true ? 1 : 0)
            if uses > 0, uses * 2 >= sample.count {
                profile.coverKey = key
                break
            }
        }
        if profile.coverKey == "cover.image" {
            let relative = sample.filter { $0.string("cover.relative") == "true" }.count
            if relative * 2 >= sample.count, relative > 0 { profile.coverExtras = ["cover.relative": "true"] }
        }

        // A single tag in the template is a placeholder ("untagged")
        if let tags = templateFrontMatter?.list(profile.tagsKey), tags.count == 1 {
            profile.placeholderTag = tags[0]
        }
        return Result(profile: profile, guesses: guesses)
    }

    /// Turns a Hugo archetype (a Go template) into a Letterpush template: values built from .Name / .Date become
    /// {{slug}}, {{title}} and {{date}}, other template expressions are dropped. Ensures the post starts as a draft.
    static func convertArchetype(_ text: String) -> String? {
        guard var fm = try? FrontMatter(parsing: text) else { return nil }
        var lines: [String] = []
        for line in fm.lines {
            guard line.contains("{{") else { lines.append(line); continue }
            let key = line.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            guard !line.hasPrefix(" ") else { continue }
            switch key {
            case "title": lines.append("title: {{title}}")
            case "date": lines.append("date: {{date}}")
            case "slug": lines.append("slug: {{slug}}")
            default: continue
            }
        }
        fm = FrontMatter(lines: lines, body: fm.body.components(separatedBy: fm.newline).filter { !$0.contains("{{") }
            .joined(separator: fm.newline), newline: fm.newline, closing: fm.closing)
        if !fm.contains("title") { fm.setRaw("title", raw: "{{title}}") }
        if !fm.contains("date") { fm.setRaw("date", raw: "{{date}}") }
        if fm.bool("draft") != true { fm.setRaw("draft", raw: "true") }
        return fm.text
    }

    // MARK: Private

    private static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func directory(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    private static func depth(_ path: String) -> Int { path.split(separator: "/").count }

    private static func isYear(_ part: String) -> Bool {
        part.count == 4 && part.allSatisfy(\.isNumber) && (part.hasPrefix("19") || part.hasPrefix("20"))
    }
}
