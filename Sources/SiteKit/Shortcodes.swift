import Foundation

/// A Hugo shortcode the editor can insert, with the parameters its template reads.
struct Shortcode: Equatable, Identifiable {
    enum Parameters: Equatable {
        /// `name="…"` pairs, in the order the template first reads them
        case named([String])
        /// Positional values (`.Get 0`, `.Get 1`, …): how many
        case positional(Int)
    }

    let name: String
    let parameters: Parameters
    /// Whether the template uses .Inner, so the shortcode is written as an opening and a closing tag
    let hasInner: Bool
    /// Shown in the menu next to the name (Hugo's built-ins only)
    var summary: String?

    var id: String { name }

    /// The text to insert, and where the cursor goes in it (UTF-16 offset).
    ///
    /// The selection, if any, becomes the content between the tags for a shortcode with .Inner,
    /// and the first parameter's value otherwise (select a URL, then insert web-embed).
    func snippet(selection: String = "") -> (text: String, cursor: Int) {
        var opening = "{{< \(name)"
        var cursor: Int?
        var usedSelection = selection.isEmpty || hasInner
        switch parameters {
        case let .named(keys):
            for key in keys {
                opening += " \(key)=\""
                if !usedSelection {
                    opening += selection.replacingOccurrences(of: "\"", with: "\\\"")
                    usedSelection = true
                } else if cursor == nil {
                    cursor = (opening as NSString).length
                }
                opening += "\""
            }
        case let .positional(count):
            for index in 0..<count {
                opening += " "
                if index == 0, !usedSelection {
                    opening += selection.contains(" ") ? "\"\(selection)\"" : selection
                    usedSelection = true
                } else if cursor == nil {
                    cursor = (opening as NSString).length
                }
            }
        }
        opening += " >}}"
        guard hasInner else {
            return (opening, cursor ?? (opening as NSString).length)
        }
        let text = opening + selection + "{{< /\(name) >}}"
        return (text, cursor ?? (opening as NSString).length + (selection as NSString).length)
    }
}

enum ShortcodeCatalog {
    /// Hugo's own shortcodes that posts commonly use. A site's shortcode of the same name replaces one of these.
    static let builtIns: [Shortcode] = [
        Shortcode(name: "youtube", parameters: .positional(1), hasInner: false, summary: String(localized: "YouTube の動画")),
        Shortcode(name: "x", parameters: .named(["user", "id"]), hasInner: false, summary: String(localized: "X のポスト")),
        Shortcode(name: "figure", parameters: .named(["src", "alt", "caption"]), hasInner: false, summary: String(localized: "キャプション付きの画像")),
        Shortcode(name: "instagram", parameters: .positional(1), hasInner: false, summary: String(localized: "Instagram の投稿")),
        Shortcode(name: "vimeo", parameters: .positional(1), hasInner: false, summary: String(localized: "Vimeo の動画")),
        Shortcode(name: "details", parameters: .named(["summary"]), hasInner: true, summary: String(localized: "折りたたみ")),
    ]

    /// The site's own shortcodes (layouts/shortcodes in the site and in any theme kept in the repository),
    /// sorted by name, followed by the built-ins the site does not replace.
    static func available(paths: [String], siteRoot: String, read: (String) -> Data?) -> [Shortcode] {
        let prefix = siteRoot.isEmpty ? "" : siteRoot + "/"
        let directoryNames: Set<String> = ["shortcodes", "_shortcodes"] // _shortcodes since Hugo 0.146
        var site: [String: Shortcode] = [:]
        var fromTheme: [String: Shortcode] = [:]
        for path in paths where path.hasPrefix(prefix) {
            let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            // layouts/shortcodes/name.html, or themes/<theme>/layouts/shortcodes/name.html (the site's own win)
            let isSite = parts.count == 3 && parts[0] == "layouts" && directoryNames.contains(parts[1])
            let isTheme = parts.count == 5 && parts[0] == "themes" && parts[2] == "layouts" && directoryNames.contains(parts[3])
            guard isSite || isTheme, let file = parts.last else { continue }
            guard file.hasSuffix(".html") else { continue } // .md or .json shortcodes are for other output formats
            // name.html, name.en.html, name.amp.html…: the name is up to the first dot
            let name = String(file.prefix { $0 != "." })
            guard !name.isEmpty else { continue }
            if isSite, site[name] != nil, file != name + ".html" { continue }
            if isTheme, fromTheme[name] != nil, file != name + ".html" { continue }
            let template = read(path).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let shortcode = parse(name: name, template: template)
            if isSite { site[name] = shortcode } else { fromTheme[name] = shortcode }
        }
        for (name, shortcode) in fromTheme where site[name] == nil { site[name] = shortcode }
        let own = site.values.sorted { $0.name < $1.name }
        return own + builtIns.filter { site[$0.name] == nil }
    }

    /// Works out a shortcode's parameters from its Go template: `.Get "key"` for named ones, `.Get 0` for positional ones.
    static func parse(name: String, template: String) -> Shortcode {
        var named: [String] = []
        var positional = 0
        let pattern = #"\.Get\s+(?:"([^"]+)"|`([^`]+)`|([0-9]+))"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(template.startIndex..., in: template)
        for match in regex.matches(in: template, range: range) {
            func group(_ index: Int) -> String? {
                Range(match.range(at: index), in: template).map { String(template[$0]) }
            }
            if let key = group(1) ?? group(2) {
                if !named.contains(key) { named.append(key) }
            } else if let number = group(3).flatMap(Int.init) {
                positional = max(positional, number + 1)
            }
        }
        // Hugo takes one style per call; named parameters say more about what goes where
        let parameters: Shortcode.Parameters = named.isEmpty ? .positional(positional) : .named(named)
        return Shortcode(name: name, parameters: parameters, hasInner: template.contains(".Inner"))
    }
}
