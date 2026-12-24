import Foundation

/// A Markdown file split into its YAML front matter and body, with line-level edits that leave everything
/// the app does not change exactly as it was (other keys, order, quoting, comments).
///
/// Only the YAML that blog front matter uses is understood: top-level `key: value`, nested `parent:` blocks
/// with indented `key: value` children, and sequences either as `[a, b]` or as `- item` lines.
struct FrontMatter: Equatable {
    /// Lines between the opening and closing `---`
    private(set) var lines: [String]
    /// Everything after the closing `---` line (starts right after its line break)
    var body: String
    /// Line break of the original file ("\n" or "\r\n")
    let newline: String
    /// The closing delimiter as written ("---" or "...")
    let closing: String

    enum ParseError: Error, Equatable {
        /// No front matter at all (the file does not start with ---)
        case missing
        /// Starts with --- but never closes
        case unterminated
    }

    init(lines: [String], body: String, newline: String = "\n", closing: String = "---") {
        self.lines = lines
        self.body = body
        self.newline = newline
        self.closing = closing
    }

    init(parsing text: String) throws {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        var all = text.components(separatedBy: newline)
        guard all.first?.trimmingCharacters(in: .whitespaces) == "---" else { throw ParseError.missing }
        all.removeFirst()
        guard let end = all.firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) else {
            throw ParseError.unterminated
        }
        self.init(lines: Array(all[..<end]), body: all[(end + 1)...].joined(separator: newline), newline: newline,
                  closing: all[end].trimmingCharacters(in: .whitespaces))
    }

    var text: String {
        (["---"] + lines + [closing]).joined(separator: newline) + newline + body
    }

    // MARK: Reading

    /// The scalar value of a top-level key, or of a nested key written as "parent.child".
    func string(_ key: String) -> String? {
        guard let location = locate(key), let raw = location.raw, !raw.isEmpty else { return nil }
        return YAMLScalar.parse(raw).value
    }

    func bool(_ key: String) -> Bool? {
        switch string(key)?.lowercased() {
        case "true", "yes", "on": true
        case "false", "no", "off": false
        default: nil
        }
    }

    /// The items of a top-level sequence (flow or block), or nil when the key is absent.
    func list(_ key: String) -> [String]? {
        guard let block = topLevelBlock(key) else { return nil }
        let value = block.value.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("[") {
            let inner = value.dropFirst().prefix { $0 != "]" }
            return YAMLScalar.splitFlowSequence(String(inner)).map { YAMLScalar.parse($0).value }
        }
        if !value.isEmpty { return [YAMLScalar.parse(value).value] }
        return lines[block.children].compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("- ") || trimmed == "-" else { return nil }
            return YAMLScalar.parse(String(trimmed.dropFirst(1))).value
        }
    }

    func contains(_ key: String) -> Bool { locate(key) != nil }

    /// Top-level keys in order (for showing the keys the app does not edit).
    var topLevelKeys: [String] {
        lines.compactMap { Self.keyLine($0).flatMap { $0.indent == 0 ? $0.key : nil } }
    }

    /// The raw lines of a top-level key and its children (for read-only display).
    func rawLines(_ key: String) -> [String] {
        guard let block = topLevelBlock(key) else { return [] }
        return Array(lines[block.line..<block.children.upperBound])
    }

    // MARK: Editing

    /// Sets a top-level or nested ("parent.child") scalar, keeping the old value's quoting style.
    /// Adds the key at the end (or inside its parent, creating the parent) when absent.
    mutating func setString(_ key: String, _ value: String) {
        setRaw(key) { old in YAMLScalar.format(value, preferred: old.map { YAMLScalar.parse($0).style } ?? .plain) }
    }

    /// Sets a scalar written exactly as `raw` (for values like booleans and dates that must not be quoted).
    mutating func setRaw(_ key: String, raw: String) {
        setRaw(key) { _ in raw }
    }

    /// Removes a top-level key and its children, or a nested child ("parent.child").
    mutating func remove(_ key: String) {
        let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            guard let parent = topLevelBlock(parts[0]),
                  let child = childLine(parts[1], in: parent.children) else { return }
            lines.remove(at: child)
        } else if let block = topLevelBlock(key) {
            lines.removeSubrange(block.line..<block.children.upperBound)
        }
    }

    /// Copies a top-level key and its children from `template` when absent here, placed after the keys that precede it there.
    /// Lines with a template expression ({{…}}) are left out.
    mutating func insertBlock(_ key: String, from template: FrontMatter) {
        let block = template.rawLines(key).filter { !$0.contains("{{") }
        guard !block.isEmpty, topLevelBlock(key) == nil else { return }
        let preceding = template.topLevelKeys.prefix { $0 != key }
        let position = preceding.compactMap { topLevelBlock($0)?.children.upperBound }.max()
        lines.insert(contentsOf: block, at: position ?? lines.count)
    }

    /// Replaces a top-level sequence, keeping its style (flow `[a, b]` or `- a` lines, and their indentation).
    /// A new key is written as `- a` lines.
    mutating func setList(_ key: String, _ items: [String]) {
        if let block = topLevelBlock(key) {
            let value = block.value.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") {
                let formatted = items.map { YAMLScalar.needsQuotes($0) || $0.contains(",") ? YAMLScalar.format($0) : $0 }
                lines[block.line] = "\(key): [\(formatted.joined(separator: ", "))]"
                lines.removeSubrange((block.line + 1)..<block.children.upperBound)
                return
            }
            let existingItem = lines[block.children].first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("-") }
            let indent = existingItem.map { String($0.prefix { $0 == " " }) } ?? "  "
            lines.replaceSubrange(block.line..<block.children.upperBound,
                                  with: ["\(key):"] + items.map { "\(indent)- \(YAMLScalar.format($0))" })
        } else {
            lines.append("\(key):")
            lines += items.map { "  - \(YAMLScalar.format($0))" }
        }
    }

    // MARK: Private

    private struct Block {
        /// Index of the "key: value" line
        let line: Int
        let value: String
        /// Lines that belong to the key (indented lines and "- " items right after it)
        let children: Range<Int>
    }

    private struct Location {
        /// Line of the key
        let line: Int
        /// Text after "key:" (nil for a nested key whose parent exists but the child does not)
        let raw: String?
    }

    private static func keyLine(_ line: String) -> (indent: Int, key: String, value: String)? {
        let indent = line.prefix { $0 == " " }.count
        let rest = line.dropFirst(indent)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let key = rest[..<colon]
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }), !key.hasPrefix("-") else {
            return nil
        }
        let after = rest[rest.index(after: colon)...]
        guard after.isEmpty || after.first == " " else { return nil }
        return (indent, String(key), String(after))
    }

    private func topLevelBlock(_ key: String) -> Block? {
        guard let line = lines.firstIndex(where: { Self.keyLine($0).map { $0.indent == 0 && $0.key == key } ?? false }) else {
            return nil
        }
        var end = line + 1
        while end < lines.count {
            let candidate = lines[end]
            let trimmed = candidate.trimmingCharacters(in: .whitespaces)
            let isChild = candidate.hasPrefix(" ") || candidate.hasPrefix("\t") || trimmed.hasPrefix("- ") || trimmed == "-"
            if trimmed.isEmpty || !isChild { break }
            end += 1
        }
        return Block(line: line, value: Self.keyLine(lines[line])!.value, children: (line + 1)..<end)
    }

    private func childLine(_ key: String, in range: Range<Int>) -> Int? {
        range.first { index in Self.keyLine(lines[index]).map { $0.indent > 0 && $0.key == key } ?? false }
    }

    private func locate(_ key: String) -> Location? {
        let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
        guard let block = topLevelBlock(parts[0]) else { return nil }
        if parts.count == 1 { return Location(line: block.line, raw: block.value.trimmingCharacters(in: .whitespaces)) }
        guard let child = childLine(parts[1], in: block.children) else { return nil }
        return Location(line: child, raw: Self.keyLine(lines[child])!.value.trimmingCharacters(in: .whitespaces))
    }

    private mutating func setRaw(_ key: String, makeValue: (_ oldRaw: String?) -> String) {
        let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            if let parent = topLevelBlock(parts[0]) {
                if let child = childLine(parts[1], in: parent.children) {
                    let old = Self.keyLine(lines[child])!
                    let raw = old.value.trimmingCharacters(in: .whitespaces)
                    lines[child] = String(repeating: " ", count: old.indent) + "\(parts[1]): " + makeValue(raw.isEmpty ? nil : raw)
                } else {
                    let current = lines
                    let indent = parent.children.lazy.compactMap { Self.keyLine(current[$0])?.indent }.first ?? 2
                    lines.insert(String(repeating: " ", count: indent) + "\(parts[1]): " + makeValue(nil), at: parent.line + 1)
                }
            } else {
                lines.append("\(parts[0]):")
                lines.append("  \(parts[1]): " + makeValue(nil))
            }
            return
        }
        if let block = topLevelBlock(key) {
            let raw = block.value.trimmingCharacters(in: .whitespaces)
            lines[block.line] = "\(key): " + makeValue(raw.isEmpty ? nil : raw)
            lines.removeSubrange((block.line + 1)..<block.children.upperBound)
        } else {
            lines.append("\(key): " + makeValue(nil))
        }
    }
}
