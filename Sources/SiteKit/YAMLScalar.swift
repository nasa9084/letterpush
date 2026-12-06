import Foundation

/// The small part of YAML scalars that front matter needs: reading a value as written, and writing one back
/// in the same quoting style when possible.
enum YAMLScalar {
    enum Style: Equatable {
        case plain
        case singleQuoted
        case doubleQuoted
    }

    /// The value and style of `raw` (the text after "key:", trimmed). A trailing comment on a plain value is dropped.
    static func parse(_ raw: String) -> (value: String, style: Style) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("'"), let end = closingSingleQuote(in: text) {
            let inner = text[text.index(after: text.startIndex)..<end]
            return (inner.replacingOccurrences(of: "''", with: "'"), .singleQuoted)
        }
        if text.hasPrefix("\""), let (value, _) = parseDoubleQuoted(text) {
            return (value, .doubleQuoted)
        }
        // Plain: a comment starts at " #"
        if let comment = text.range(of: " #") {
            return (String(text[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces), .plain)
        }
        return (text, .plain)
    }

    /// `value` written as a YAML scalar, in `preferred` style unless that style cannot hold it.
    static func format(_ value: String, preferred: Style = .plain) -> String {
        switch preferred {
        case .plain where !needsQuotes(value): return value
        case .doubleQuoted: return doubleQuoted(value)
        case .plain, .singleQuoted:
            // Single quotes cannot hold line breaks
            return value.contains("\n") ? doubleQuoted(value) : "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
        }
    }

    /// Whether a plain (unquoted) scalar would be read back as something else.
    static func needsQuotes(_ value: String) -> Bool {
        if value.isEmpty { return true }
        if value != value.trimmingCharacters(in: .whitespaces) { return true }
        if let first = value.first, "-?:,[]{}#&*!|>'\"%@`".contains(first) { return true }
        if value.contains(": ") || value.contains(" #") || value.hasSuffix(":") || value.contains("\n") || value.contains("\t") { return true }
        let lower = value.lowercased()
        let reserved: Set<String> = ["true", "false", "yes", "no", "on", "off", "null", "~", "y", "n"]
        if reserved.contains(lower) { return true }
        // Numbers and dates would change type
        if Double(value) != nil || value.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// Splits the inside of a flow sequence ("a, 'b, c', d") into raw items.
    static func splitFlowSequence(_ inner: String) -> [String] {
        var items: [String] = []
        var current = ""
        var quote: Character?
        var iterator = inner.makeIterator()
        while let character = iterator.next() {
            if let open = quote {
                current.append(character)
                if character == "\\", open == "\"", let next = iterator.next() {
                    current.append(next)
                } else if character == open {
                    quote = nil
                }
            } else if character == "'" || character == "\"" {
                quote = character
                current.append(character)
            } else if character == "," {
                items.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { items.append(current) }
        return items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Private

    private static func closingSingleQuote(in text: String) -> String.Index? {
        var index = text.index(after: text.startIndex)
        while index < text.endIndex {
            if text[index] == "'" {
                let next = text.index(after: index)
                if next < text.endIndex, text[next] == "'" {
                    index = text.index(after: next)
                    continue
                }
                return index
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func parseDoubleQuoted(_ text: String) -> (String, String.Index)? {
        var value = ""
        var index = text.index(after: text.startIndex)
        while index < text.endIndex {
            let character = text[index]
            if character == "\"" { return (value, index) }
            if character == "\\" {
                index = text.index(after: index)
                guard index < text.endIndex else { return nil }
                switch text[index] {
                case "n": value.append("\n")
                case "t": value.append("\t")
                case "\"": value.append("\"")
                case "\\": value.append("\\")
                case "/": value.append("/")
                default: value.append("\\"); value.append(text[index])
                }
            } else {
                value.append(character)
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func doubleQuoted(_ value: String) -> String {
        var out = "\""
        for character in value {
            switch character {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default: out.append(character)
            }
        }
        return out + "\""
    }
}
