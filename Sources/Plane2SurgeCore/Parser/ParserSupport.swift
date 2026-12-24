import Foundation

enum ParserSupport {
    static let knownURISchemes: Set<String> = [
        "ss",
        "ssr",
        "vmess",
        "vless",
        "trojan",
        "hysteria2",
        "hy2",
        "hysteria",
        "tuic",
        "tuic-v5",
        "anytls",
        "snell",
        "socks",
        "socks5",
        "socks5-tls",
        "socks5h",
        "http",
        "https",
    ]

    static let surgeProxyProtocols: Set<String> = [
        "hysteria2",
        "hy2",
        "vless",
        "trojan",
        "ss",
        "shadowsocks",
        "vmess",
        "tuic",
        "tuic-v5",
        "anytls",
        "snell",
        "socks5",
        "socks5-tls",
        "http",
        "https",
    ]

    static let surgeIPVersions: Set<String> = [
        "dual",
        "v4-only",
        "v6-only",
        "prefer-v4",
        "prefer-v6",
    ]

    static func stripBOMAndTrim(_ content: String) -> String {
        var result = content
        if result.hasPrefix("\u{FEFF}") {
            result.removeFirst()
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func splitLines(_ content: String) -> [String] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    static func dataLines(_ content: String) -> [String] {
        splitLines(content).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return false }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix("//") || trimmed.hasPrefix(";") {
                return false
            }
            return true
        }
    }

    static func percentDecode(_ value: String) -> String {
        value.removingPercentEncoding ?? value
    }

    static func parseBool(_ raw: String?) -> Bool? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        case "0", "false", "no", "off":
            return false
        default:
            return nil
        }
    }

    static func parsePort(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), (1...65535).contains(value) else { return nil }
        return value
    }

    static func parseBandwidthMbps(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let scanner = Scanner(string: trimmed)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        guard let value = scanner.scanDouble(), value.isFinite, value >= 0 else { return nil }

        let unit = trimmed[scanner.currentIndex...].trimmingCharacters(in: .whitespaces)
        if unit.isEmpty || unit == "m" || unit == "mbps" || unit.contains("mbps") {
            return value
        }
        if unit == "g" || unit.contains("gbps") {
            return value * 1000
        }
        if unit == "k" || unit.contains("kbps") {
            return value / 1000
        }
        if unit.contains("bps") {
            return value / 1_000_000
        }
        return value
    }

    static func mapIPVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch value {
        case "dual", "v4-only", "v6-only", "prefer-v4", "prefer-v6":
            return value
        case "ipv4", "v4":
            return "v4-only"
        case "ipv6", "v6":
            return "v6-only"
        case "ipv4-prefer", "prefer-ipv4":
            return "prefer-v4"
        case "ipv6-prefer", "prefer-ipv6":
            return "prefer-v6"
        default:
            return nil
        }
    }

    /// 严格 Base64/Base64URL 解码：支持标准与 URL-safe 字母表、自动补齐 padding、忽略空白。
    static func decodeBase64(_ raw: String, requireCanonical: Bool = false) -> Data? {
        let compact = raw.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return nil }

        var body = compact
        var padding = 0
        while body.hasSuffix("=") {
            body.removeLast()
            padding += 1
        }
        guard padding <= 2, !body.contains("=") else { return nil }
        guard !body.isEmpty, body.count % 4 != 1 else { return nil }
        if padding > 0, compact.count % 4 != 0 {
            return nil
        }
        guard body.unicodeScalars.allSatisfy({ scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "+", "/", "-", "_":
                return true
            default:
                return false
            }
        }) else {
            return nil
        }

        let standard = body
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = standard.count % 4
        let padded = remainder == 0
            ? standard
            : standard + String(repeating: "=", count: 4 - remainder)
        guard let data = Data(base64Encoded: padded) else { return nil }

        if requireCanonical {
            let canonical = data.base64EncodedString()
                .trimmingCharacters(in: CharacterSet(charactersIn: "="))
            guard canonical == standard else { return nil }
        }
        return data
    }

    static func schemePrefix(of line: String) -> String? {
        guard let range = line.range(of: "://") else { return nil }
        let prefix = String(line[..<range.lowerBound])
        guard let first = prefix.first, first.isASCII, first.isLetter else { return nil }
        guard prefix.allSatisfy({ character in
            character.isASCII
                && (character.isLetter || character.isNumber || character == "+" || character == "-"
                    || character == ".")
        }) else {
            return nil
        }
        return prefix.lowercased()
    }

    static func looksLikeSurgeProxyLine(_ line: String) -> Bool {
        guard let equals = line.firstIndex(of: "=") else { return false }
        let name = line[..<equals].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return false }
        let rest = line[line.index(after: equals)...]
        let firstToken = rest
            .split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
        return surgeProxyProtocols.contains(firstToken)
    }

    static func isValidRealityShortID(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 16, value.count % 2 == 0 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "0"..."9", "a"..."f", "A"..."F":
                return true
            default:
                return false
            }
        }
    }

    static func splitHostPort(_ raw: String) -> (host: String, portString: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }

        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let after = trimmed[trimmed.index(after: close)...]
            if after.hasPrefix(":") {
                return (host, String(after.dropFirst()))
            }
            return (host, nil)
        }

        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount == 1, let colon = trimmed.firstIndex(of: ":") {
            return (
                String(trimmed[..<colon]),
                String(trimmed[trimmed.index(after: colon)...])
            )
        }
        return (trimmed, nil)
    }
}

struct QueryParameters {
    private var storage: [String: String] = [:]
    private(set) var keys: [String] = []

    init(_ raw: String) {
        guard !raw.isEmpty else { return }
        for pair in raw.split(separator: "&", omittingEmptySubsequences: true) {
            let text = String(pair)
            let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = ParserSupport.percentDecode(String(parts.first ?? "")).lowercased()
            guard !key.isEmpty else { continue }
            let value = parts.count > 1 ? ParserSupport.percentDecode(String(parts[1])) : ""
            keys.append(key)
            storage[key] = value
        }
    }

    func value(_ key: String) -> String? {
        storage[key.lowercased()]
    }

    func nonEmpty(_ key: String) -> String? {
        guard let value = value(key), !value.isEmpty else { return nil }
        return value
    }

    func has(_ key: String) -> Bool {
        storage[key.lowercased()] != nil
    }

    func unknownKeyWarnings(handled: Set<String>, context: String) -> [String] {
        var seen = Set<String>()
        var warnings: [String] = []
        for key in keys where !handled.contains(key) && !seen.contains(key) {
            seen.insert(key)
            warnings.append("\(context)忽略未知参数: \(key)")
        }
        return warnings
    }
}

struct ParsedURI {
    let scheme: String
    let userinfo: String?
    let host: String
    let portString: String?
    let port: Int?
    let path: String
    let query: QueryParameters
    let fragment: String?

    init?(line: String) {
        guard let scheme = ParserSupport.schemePrefix(of: line),
              let schemeRange = line.range(of: "://") else {
            return nil
        }
        self.scheme = scheme

        var rest = String(line[schemeRange.upperBound...])

        var fragmentRaw: String?
        if let hash = rest.firstIndex(of: "#") {
            fragmentRaw = String(rest[rest.index(after: hash)...])
            rest = String(rest[..<hash])
        }

        var queryRaw = ""
        if let question = rest.firstIndex(of: "?") {
            queryRaw = String(rest[rest.index(after: question)...])
            rest = String(rest[..<question])
        }

        var path = ""
        if let slash = rest.firstIndex(of: "/") {
            path = String(rest[slash...])
            rest = String(rest[..<slash])
        }

        var userinfoRaw: String?
        if let at = rest.lastIndex(of: "@") {
            userinfoRaw = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
        }

        let hostPort = ParserSupport.splitHostPort(rest)
        self.userinfo = userinfoRaw
        self.host = hostPort.host
        self.portString = hostPort.portString
        self.port = ParserSupport.parsePort(hostPort.portString)
        self.path = path
        self.query = QueryParameters(queryRaw)
        self.fragment = fragmentRaw
    }
}
