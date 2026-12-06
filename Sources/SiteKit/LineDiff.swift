import Foundation

/// Line-level difference between two texts
struct LineDiff {
    enum Line: Hashable {
        case same(String)
        case added(String)
        case removed(String)
    }

    let lines: [Line]
    var added: Int { lines.filter { if case .added = $0 { true } else { false } }.count }
    var removed: Int { lines.filter { if case .removed = $0 { true } else { false } }.count }

    init(old: String, new: String) {
        let oldLines = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let newLines = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let difference = newLines.difference(from: oldLines)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removedOffsets.insert(offset)
            case let .insert(offset, _, _): insertedOffsets.insert(offset)
            }
        }
        var result: [Line] = []
        var i = 0
        var j = 0
        while i < oldLines.count || j < newLines.count {
            if i < oldLines.count, removedOffsets.contains(i) {
                result.append(.removed(oldLines[i])); i += 1
            } else if j < newLines.count, insertedOffsets.contains(j) {
                result.append(.added(newLines[j])); j += 1
            } else if i < oldLines.count, j < newLines.count {
                result.append(.same(newLines[j])); i += 1; j += 1
            } else if i < oldLines.count {
                result.append(.removed(oldLines[i])); i += 1
            } else {
                result.append(.added(newLines[j])); j += 1
            }
        }
        lines = result
    }
}
