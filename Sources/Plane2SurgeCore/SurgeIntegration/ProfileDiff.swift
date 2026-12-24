import Foundation

public enum DiffLineKind: String, Codable, Hashable, Sendable {
    case unchanged
    case added
    case removed
}

public struct DiffLine: Identifiable, Hashable, Sendable {
    public typealias Kind = DiffLineKind

    public let kind: DiffLineKind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let text: String

    public var id: String {
        let oldNumber = oldLineNumber.map(String.init) ?? "-"
        let newNumber = newLineNumber.map(String.init) ?? "-"
        return "\(kind.rawValue):\(oldNumber):\(newNumber)"
    }

    public init(
        kind: DiffLineKind,
        oldLineNumber: Int?,
        newLineNumber: Int?,
        text: String
    ) {
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.text = text
    }
}

public struct ProfileDiffResult: Hashable, Sendable {
    public let lines: [DiffLine]
    public let addedCount: Int
    public let removedCount: Int
    public let unchangedCount: Int

    public var addedLineCount: Int { addedCount }
    public var removedLineCount: Int { removedCount }
    public var unchangedLineCount: Int { unchangedCount }

    public init(lines: [DiffLine]) {
        self.lines = lines

        var addedCount = 0
        var removedCount = 0
        var unchangedCount = 0
        for line in lines {
            switch line.kind {
            case .unchanged:
                unchangedCount += 1
            case .added:
                addedCount += 1
            case .removed:
                removedCount += 1
            }
        }

        self.addedCount = addedCount
        self.removedCount = removedCount
        self.unchangedCount = unchangedCount
    }
}

public enum ProfileDiff {
    public static func diff(old: String, new: String) -> [DiffLine] {
        compare(old: old, new: new).lines
    }

    public static func diff(from oldContent: String, to newContent: String) -> [DiffLine] {
        compare(old: oldContent, new: newContent).lines
    }

    public static func compare(old: String, new: String) -> ProfileDiffResult {
        let oldLines = splitLines(old)
        let newLines = splitLines(new)

        if oldLines == newLines {
            let unchanged = oldLines.enumerated().map { index, text in
                DiffLine(
                    kind: .unchanged,
                    oldLineNumber: index + 1,
                    newLineNumber: index + 1,
                    text: text
                )
            }
            return ProfileDiffResult(lines: unchanged)
        }

        let oldCount = oldLines.count
        let newCount = newLines.count
        let minimumCount = min(oldCount, newCount)

        var prefixCount = 0
        while
            prefixCount < minimumCount,
            oldLines[prefixCount] == newLines[prefixCount]
        {
            prefixCount += 1
        }

        var suffixCount = 0
        while
            suffixCount < minimumCount - prefixCount,
            oldLines[oldCount - 1 - suffixCount]
                == newLines[newCount - 1 - suffixCount]
        {
            suffixCount += 1
        }

        let oldMiddle = Array(
            oldLines[prefixCount..<(oldCount - suffixCount)]
        )
        let newMiddle = Array(
            newLines[prefixCount..<(newCount - suffixCount)]
        )

        var result: [DiffLine] = []
        result.reserveCapacity(oldCount + newCount)

        for index in 0..<prefixCount {
            result.append(
                DiffLine(
                    kind: .unchanged,
                    oldLineNumber: index + 1,
                    newLineNumber: index + 1,
                    text: oldLines[index]
                )
            )
        }

        appendMiddleDiff(
            oldLines: oldMiddle,
            newLines: newMiddle,
            oldStartOffset: prefixCount,
            newStartOffset: prefixCount,
            to: &result
        )

        let oldSuffixStart = oldCount - suffixCount
        let newSuffixStart = newCount - suffixCount
        for offset in 0..<suffixCount {
            result.append(
                DiffLine(
                    kind: .unchanged,
                    oldLineNumber: oldSuffixStart + offset + 1,
                    newLineNumber: newSuffixStart + offset + 1,
                    text: oldLines[oldSuffixStart + offset]
                )
            )
        }

        return ProfileDiffResult(lines: result)
    }

    public static func compare(from oldContent: String, to newContent: String) -> ProfileDiffResult {
        compare(old: oldContent, new: newContent)
    }

    private static func appendMiddleDiff(
        oldLines: [String],
        newLines: [String],
        oldStartOffset: Int,
        newStartOffset: Int,
        to result: inout [DiffLine]
    ) {
        if oldLines.isEmpty {
            for (index, line) in newLines.enumerated() {
                result.append(
                    DiffLine(
                        kind: .added,
                        oldLineNumber: nil,
                        newLineNumber: newStartOffset + index + 1,
                        text: line
                    )
                )
            }
            return
        }

        if newLines.isEmpty {
            for (index, line) in oldLines.enumerated() {
                result.append(
                    DiffLine(
                        kind: .removed,
                        oldLineNumber: oldStartOffset + index + 1,
                        newLineNumber: nil,
                        text: line
                    )
                )
            }
            return
        }

        if oldLines.count + newLines.count >= 512 {
            let oldLineSet = Set(oldLines)
            if !newLines.contains(where: oldLineSet.contains) {
                for (index, line) in oldLines.enumerated() {
                    result.append(
                        DiffLine(
                            kind: .removed,
                            oldLineNumber: oldStartOffset + index + 1,
                            newLineNumber: nil,
                            text: line
                        )
                    )
                }
                for (index, line) in newLines.enumerated() {
                    result.append(
                        DiffLine(
                            kind: .added,
                            oldLineNumber: nil,
                            newLineNumber: newStartOffset + index + 1,
                            text: line
                        )
                    )
                }
                return
            }
        }

        let difference = newLines.difference(from: oldLines)
        var removedOldLines = [Bool](repeating: false, count: oldLines.count)
        var insertedNewLines = [Bool](repeating: false, count: newLines.count)

        for change in difference {
            switch change {
            case .remove(let offset, _, _):
                if removedOldLines.indices.contains(offset) {
                    removedOldLines[offset] = true
                }
            case .insert(let offset, _, _):
                if insertedNewLines.indices.contains(offset) {
                    insertedNewLines[offset] = true
                }
            }
        }

        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldLines.count || newIndex < newLines.count {
            if oldIndex < oldLines.count, removedOldLines[oldIndex] {
                result.append(
                    DiffLine(
                        kind: .removed,
                        oldLineNumber: oldStartOffset + oldIndex + 1,
                        newLineNumber: nil,
                        text: oldLines[oldIndex]
                    )
                )
                oldIndex += 1
            } else if newIndex < newLines.count, insertedNewLines[newIndex] {
                result.append(
                    DiffLine(
                        kind: .added,
                        oldLineNumber: nil,
                        newLineNumber: newStartOffset + newIndex + 1,
                        text: newLines[newIndex]
                    )
                )
                newIndex += 1
            } else if oldIndex < oldLines.count, newIndex < newLines.count {
                if oldLines[oldIndex] == newLines[newIndex] {
                    result.append(
                        DiffLine(
                            kind: .unchanged,
                            oldLineNumber: oldStartOffset + oldIndex + 1,
                            newLineNumber: newStartOffset + newIndex + 1,
                            text: oldLines[oldIndex]
                        )
                    )
                } else {
                    result.append(
                        DiffLine(
                            kind: .removed,
                            oldLineNumber: oldStartOffset + oldIndex + 1,
                            newLineNumber: nil,
                            text: oldLines[oldIndex]
                        )
                    )
                    result.append(
                        DiffLine(
                            kind: .added,
                            oldLineNumber: nil,
                            newLineNumber: newStartOffset + newIndex + 1,
                            text: newLines[newIndex]
                        )
                    )
                }
                oldIndex += 1
                newIndex += 1
            } else if oldIndex < oldLines.count {
                result.append(
                    DiffLine(
                        kind: .removed,
                        oldLineNumber: oldStartOffset + oldIndex + 1,
                        newLineNumber: nil,
                        text: oldLines[oldIndex]
                    )
                )
                oldIndex += 1
            } else {
                result.append(
                    DiffLine(
                        kind: .added,
                        oldLineNumber: nil,
                        newLineNumber: newStartOffset + newIndex + 1,
                        text: newLines[newIndex]
                    )
                )
                newIndex += 1
            }
        }
    }

    private static func splitLines(_ content: String) -> [String] {
        guard !content.isEmpty else {
            return []
        }

        var lines = content
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        if content.hasSuffix("\n") {
            lines.removeLast()
        }

        for index in lines.indices where lines[index].hasSuffix("\r") {
            lines[index].removeLast()
        }

        return lines
    }
}
