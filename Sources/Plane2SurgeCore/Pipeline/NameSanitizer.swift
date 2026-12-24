import Foundation

public struct NameSanitizer: Sendable {
    public static let reservedPolicyNames: Set<String> = [
        "DIRECT",
        "REJECT",
        "REJECT-TINYGIF",
        "REJECT-DROP",
        "COMPATIBLE",
    ]

    public init() {}

    public func sanitize(_ raw: String) -> String {
        var value = raw.precomposedStringWithCanonicalMapping

        var normalizedScalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            if scalar.properties.isWhitespace {
                normalizedScalars.append(contentsOf: " ".unicodeScalars)
            } else if scalar.properties.generalCategory == .control {
                continue
            } else {
                normalizedScalars.append(scalar)
            }
        }
        value = String(normalizedScalars)
        value = value
            .replacingOccurrences(of: "=", with: "-")
            .replacingOccurrences(of: ",", with: "-")
        value = collapseWhitespace(value)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        value = stripLeadingCommentMarkers(value)

        value = value
            .replacingOccurrences(of: " #", with: " ")
            .replacingOccurrences(of: " ;", with: " ")
            .replacingOccurrences(of: " //", with: " ")
            .replacingOccurrences(of: "\"", with: "")
        value = collapseWhitespace(value)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        value = stripLeadingCommentMarkers(value)

        if value.isEmpty {
            return "未命名节点"
        }
        return value
    }

    public func sanitizeUnique(_ raw: String, usedNames: inout Set<String>) -> String {
        let base = sanitize(raw)
        var candidate = base
        var suffix = 2

        while usedNames.contains(candidate) || isReserved(candidate) {
            candidate = "\(base) \(suffix)"
            suffix += 1
        }

        usedNames.insert(candidate)
        return candidate
    }

    public func sanitizeAll(_ names: [String]) -> [String] {
        var usedNames = Set<String>()
        return names.map { sanitizeUnique($0, usedNames: &usedNames) }
    }

    public func isReserved(_ name: String) -> Bool {
        Self.reservedPolicyNames.contains(name.uppercased())
    }

    private func stripLeadingCommentMarkers(_ input: String) -> String {
        var value = input
        while true {
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("//") {
                value = String(value.dropFirst(2))
            } else if value.hasPrefix("#") || value.hasPrefix(";") {
                value.removeFirst()
            } else {
                break
            }
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collapseWhitespace(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        var lastWasWhitespace = false
        for character in value {
            if character.isWhitespace {
                if !lastWasWhitespace {
                    result.append(" ")
                    lastWasWhitespace = true
                }
            } else {
                result.append(character)
                lastWasWhitespace = false
            }
        }
        return result
    }
}
