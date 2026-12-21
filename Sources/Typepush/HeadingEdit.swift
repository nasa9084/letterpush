import Foundation

/// Sets or changes the ATX heading marker ("## ") of the line that holds the cursor.
enum HeadingEdit {
    /// The level a tap on the heading button gives a line at `level` (0 for no heading):
    /// none → ## → ### → #### → none. # moves on to ##; ##### and ###### go back to none.
    static func nextLevel(after level: Int) -> Int {
        switch level {
        case 0, 1: 2
        case 2, 3: level + 1
        default: 0
        }
    }

    /// The heading level of a line (0 for none) and the length of its marker, including the space after it.
    static func level(ofLine line: String) -> (level: Int, markerLength: Int) {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return (0, 0) }
        let rest = line.dropFirst(hashes)
        if rest.isEmpty || rest.first == "\n" || rest.first == "\r" { return (hashes, hashes) }
        guard rest.first == " " || rest.first == "\t" else { return (0, 0) } // "#tag" is not a heading
        return (hashes, hashes + 1)
    }

    struct Change: Equatable {
        /// The range of the old marker (empty when the line had none)
        let range: NSRange
        let replacement: String
        /// The selection after the edit, moved with the line's text
        let selection: NSRange
    }

    /// The current level of the line at `location` in `text`.
    static func currentLevel(in text: String, at location: Int) -> Int {
        let (_, line) = lineAt(text, location)
        return level(ofLine: line).level
    }

    /// The edit that makes the line holding `selection.location` a heading of `level` (0 removes the marker).
    static func change(in text: String, selection: NSRange, toLevel level: Int) -> Change {
        let (lineStart, line) = lineAt(text, selection.location)
        let markerLength = Self.level(ofLine: line).markerLength
        let replacement = level == 0 ? "" : String(repeating: "#", count: min(level, 6)) + " "
        let delta = (replacement as NSString).length - markerLength
        let markerEnd = lineStart + markerLength
        func moved(_ position: Int) -> Int {
            // Positions inside the old marker go to the end of the new one
            position < lineStart ? position : max(position, markerEnd) + delta
        }
        let start = moved(selection.location)
        let end = max(start, moved(selection.location + selection.length))
        return Change(range: NSRange(location: lineStart, length: markerLength), replacement: replacement,
                      selection: NSRange(location: start, length: end - start))
    }

    private static func lineAt(_ text: String, _ location: Int) -> (start: Int, line: String) {
        let nsText = text as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: min(location, nsText.length), length: 0))
        return (lineRange.location, nsText.substring(with: lineRange))
    }
}
