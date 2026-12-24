import Foundation

public enum DetectedSubscriptionFormat: String, Codable, Sendable, Equatable {
    case clashYAML
    case surgeProxy
    case base64URIList
    case plainURIList
    case unknown
}

public struct ParseResult: Codable, Sendable, Equatable {
    public var format: DetectedSubscriptionFormat
    public var nodes: [ProxyNode]
    public var warnings: [String]

    public init(
        format: DetectedSubscriptionFormat,
        nodes: [ProxyNode] = [],
        warnings: [String] = []
    ) {
        self.format = format
        self.nodes = nodes
        self.warnings = warnings
    }
}

public enum FormatDetector {
    public static func detect(_ content: String) -> DetectedSubscriptionFormat {
        let normalized = ParserSupport.stripBOMAndTrim(content)
        guard !normalized.isEmpty else { return .unknown }

        if isClashYAML(normalized) {
            return .clashYAML
        }
        if isSurgeProxy(normalized) {
            return .surgeProxy
        }
        if decodeBase64Subscription(normalized) != nil {
            return .base64URIList
        }
        if isPlainURIList(normalized) {
            return .plainURIList
        }
        return .unknown
    }

    public static func decodeBase64Subscription(_ content: String) -> String? {
        let normalized = ParserSupport.stripBOMAndTrim(content)
        guard !normalized.isEmpty else { return nil }
        guard let data = ParserSupport.decodeBase64(normalized, requireCanonical: true) else {
            return nil
        }
        guard let decoded = String(data: data, encoding: .utf8) else { return nil }
        let cleaned = ParserSupport.stripBOMAndTrim(decoded)
        guard !cleaned.isEmpty else { return nil }
        guard looksLikeURIOrSurgeContent(cleaned) else { return nil }
        return cleaned
    }

    static func looksLikeURIOrSurgeContent(_ content: String) -> Bool {
        for line in ParserSupport.dataLines(content) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let scheme = ParserSupport.schemePrefix(of: trimmed),
               ParserSupport.knownURISchemes.contains(scheme) {
                return true
            }
            if ParserSupport.looksLikeSurgeProxyLine(trimmed) {
                return true
            }
        }
        return false
    }

    static func isClashYAML(_ content: String) -> Bool {
        let lines = ParserSupport.splitLines(content)
        let firstNonEmpty = lines
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""

        if firstNonEmpty.hasPrefix("{") {
            var topLevelIndent: Int?
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("\""), let colon = trimmed.firstIndex(of: ":") else {
                    continue
                }
                let keyPart = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
                guard keyPart.hasPrefix("\""), keyPart.hasSuffix("\"") else { continue }
                let indent = line.prefix { $0 == " " || $0 == "\t" }.count
                if let current = topLevelIndent {
                    topLevelIndent = min(current, indent)
                } else {
                    topLevelIndent = indent
                }
            }
            guard let topLevelIndent else { return false }
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("\""),
                      let colon = trimmed.firstIndex(of: ":") else {
                    continue
                }
                let indent = line.prefix { $0 == " " || $0 == "\t" }.count
                guard indent == topLevelIndent else { continue }
                let key = trimmed[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if key == "proxies" || key == "Proxy" {
                    return true
                }
            }
            return false
        }

        for line in lines {
            guard let first = line.first, first != " ", first != "\t" else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if key == "proxies" || key == "Proxy" {
                return true
            }
        }
        return false
    }

    static func isSurgeProxy(_ content: String) -> Bool {
        ParserSupport.splitLines(content).contains { line in
            line.trimmingCharacters(in: .whitespaces).lowercased() == "[proxy]"
        }
    }

    static func isPlainURIList(_ content: String) -> Bool {
        ParserSupport.dataLines(content).contains { line in
            ParserSupport.schemePrefix(of: line.trimmingCharacters(in: .whitespaces)) != nil
        }
    }
}
