import Foundation

public struct SurgeProxyParser: Sendable {
    public init() {}

    public func parse(content: String, source: SubscriptionSource) -> ParseResult {
        let lines = ParserSupport.splitLines(ParserSupport.stripBOMAndTrim(content))
        let hasSectionHeaders = lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("[") && trimmed.hasSuffix("]")
        }

        var inProxySection = !hasSectionHeaders
        var candidates: [String] = []
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inProxySection = trimmed.lowercased() == "[proxy]"
                continue
            }
            guard inProxySection, !trimmed.isEmpty, !isComment(trimmed) else { continue }
            candidates.append(trimmed)
        }

        var nodes: [ProxyNode] = []
        var warnings: [String] = []
        var order = 0

        for line in candidates {
            let outcome = parseLine(line, source: source, order: order)
            if let node = outcome.node {
                nodes.append(node)
            }
            warnings.append(contentsOf: outcome.warnings)
            order += 1
        }

        if nodes.isEmpty, warnings.isEmpty {
            warnings.append("未解析到任何 Surge 节点")
        }
        return ParseResult(format: .surgeProxy, nodes: nodes, warnings: warnings)
    }

    private func parseLine(
        _ line: String,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard let equals = line.firstIndex(of: "=") else {
            warnings.append("Surge 节点行格式无效，已跳过")
            return (nil, warnings)
        }
        let name = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            warnings.append("Surge 节点缺少名称，已跳过")
            return (nil, warnings)
        }

        let rest = String(line[line.index(after: equals)...])
        let tokens = rest
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard tokens.count >= 3 else {
            warnings.append("Surge 节点行字段不足，已跳过")
            return (nil, warnings)
        }

        let protocolRaw = tokens[0].lowercased()
        let host = tokens[1]
        guard !host.isEmpty, let port = ParserSupport.parsePort(tokens[2]) else {
            warnings.append("Surge 节点主机或端口无效，已跳过")
            return (nil, warnings)
        }

        var params: [String: String] = [:]
        for token in tokens.dropFirst(3) {
            guard let eq = token.firstIndex(of: "=") else {
                warnings.append("Surge 节点存在格式无效的参数，已忽略")
                continue
            }
            let key = token[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty else { continue }
            let value = token[token.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            params[key] = value
        }

        var protocolType: ProxyProtocol
        var unsupportedReason: String?
        switch protocolRaw {
        case "hysteria2", "hy2":
            protocolType = .hysteria2
        case "vless":
            protocolType = .vless
        case "trojan":
            protocolType = .trojan
        case "ss", "shadowsocks":
            protocolType = .ss
        case "vmess":
            protocolType = .vmess
        case "tuic", "tuic-v5":
            protocolType = .tuicV5
        case "anytls":
            protocolType = .anytls
        case "snell":
            protocolType = .snell
        case "socks5":
            protocolType = .socks5
        case "socks5-tls":
            protocolType = .socks5TLS
        case "http":
            protocolType = .http
        case "https":
            protocolType = .https
        default:
            protocolType = .unsupported
            unsupportedReason = "不支持的协议: \(protocolRaw.isEmpty ? "未知" : protocolRaw)"
            warnings.append(unsupportedReason ?? "不支持的协议")
        }

        var handled: Set<String> = [
            "tls", "skip-cert-verify", "sni", "alpn", "udp-relay", "udp",
            "tfo", "fast-open", "ip-version", "ws", "ws-path", "ws-headers",
            "grpc-service-name",
        ]

        var tlsEnabled = ParserSupport.parseBool(params["tls"]) ?? false
        if [.hysteria2, .trojan, .tuicV5, .anytls, .https, .socks5TLS].contains(protocolType) {
            tlsEnabled = true
        }

        let transport = surgeTransport(params: params)

        var node = ProxyNode(
            sourceID: source.id,
            groupName: source.groupName,
            sourceOrder: order,
            originalName: name,
            protocolType: protocolType,
            host: host,
            port: port
        )
        node.udpRelay = ParserSupport.parseBool(params["udp-relay"] ?? params["udp"])
        node.tfo = ParserSupport.parseBool(params["tfo"] ?? params["fast-open"])
        node.ipVersion = resolveIPVersion(params["ip-version"], warnings: &warnings)
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: tlsEnabled,
            sni: params["sni"].flatMap { $0.isEmpty ? nil : $0 },
            skipCertVerify: ParserSupport.parseBool(params["skip-cert-verify"]) ?? false,
            alpn: splitAlpn(params["alpn"]),
            clientFingerprint: params["client-fingerprint"].flatMap { $0.isEmpty ? nil : $0 },
            realityPublicKey: params["reality-public-key"].flatMap { $0.isEmpty ? nil : $0 },
            realityShortID: params["reality-short-id"].flatMap { $0.isEmpty ? nil : $0 }
        )
        node.unsupportedReason = unsupportedReason

        switch protocolType {
        case .hysteria2:
            handled.formUnion(["password", "auth", "obfs", "obfs-password", "download-bandwidth", "port-hopping", "port-hopping-interval"])
            node.password = params["password"] ?? params["auth"]
            node.obfs = params["obfs"]
            node.obfsPassword = params["obfs-password"]
            node.downloadBandwidthMbps = ParserSupport.parseBandwidthMbps(params["download-bandwidth"])
            node.portHopping = params["port-hopping"]
            node.portHoppingInterval = params["port-hopping-interval"].flatMap { Int($0) }
            if node.password == nil {
                warnings.append("hysteria2 缺少密码")
            }
        case .vless:
            handled.formUnion(["username", "flow", "packet-encoding"])
            node.username = params["username"]
            node.flow = params["flow"]
            node.packetEncoding = params["packet-encoding"]
            if node.username == nil {
                warnings.append("vless 缺少 username")
            }
        case .trojan:
            handled.formUnion(["password"])
            node.password = params["password"]
            if node.password == nil {
                warnings.append("trojan 缺少密码")
            }
        case .ss:
            handled.formUnion([
                "cipher", "password", "obfs", "obfs-host", "obfs-uri",
                "shadow-tls-password", "shadow-tls-version", "shadow-tls-sni",
            ])
            node.cipher = params["cipher"]
            node.password = params["password"]
            node.obfs = params["obfs"]
            node.obfsHost = params["obfs-host"]
            node.obfsURI = params["obfs-uri"]
            node.shadowTLSPassword = params["shadow-tls-password"]
            node.shadowTLSVersion = params["shadow-tls-version"].flatMap { Int($0) }
            node.shadowTLSSNI = params["shadow-tls-sni"]
        case .vmess:
            handled.formUnion(["username", "vmess-aead", "encrypt-method", "alterid"])
            node.username = params["username"]
            node.cipher = params["encrypt-method"]
            node.vmessAEAD = ParserSupport.parseBool(params["vmess-aead"])
            node.alterID = params["alterid"].flatMap { Int($0) }
            if node.username == nil {
                warnings.append("vmess 缺少 username")
            }
        case .tuicV5:
            handled.formUnion(["username", "password"])
            node.username = params["username"]
            node.password = params["password"]
        case .anytls:
            handled.formUnion(["password", "reuse"])
            node.password = params["password"]
            node.reuse = ParserSupport.parseBool(params["reuse"])
        case .snell:
            handled.formUnion(["psk", "version", "snell-version", "obfs", "obfs-host", "reuse"])
            node.password = params["psk"]
            node.snellVersion = (params["snell-version"] ?? params["version"]).flatMap { Int($0) }
            node.snellMode = params["obfs"]
            node.obfsHost = params["obfs-host"]
            node.reuse = ParserSupport.parseBool(params["reuse"])
        case .socks5, .socks5TLS, .http, .https:
            handled.formUnion(["username", "password"])
            node.username = params["username"]
            node.password = params["password"]
        default:
            break
        }

        for key in params.keys.sorted() where !handled.contains(key) {
            warnings.append("\(protocolRaw) 忽略未知参数: \(key)")
        }

        node.warnings = warnings
        return (node, warnings)
    }

    private func surgeTransport(params: [String: String]) -> ProxyTransport {
        if let grpc = params["grpc-service-name"], !grpc.isEmpty {
            return ProxyTransport(type: .grpc, serviceName: grpc)
        }
        if ParserSupport.parseBool(params["ws"]) == true {
            var headers: [String: String] = [:]
            if let rawHeaders = params["ws-headers"] {
                for part in rawHeaders.split(separator: "|") {
                    let pieces = part.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    guard pieces.count == 2 else { continue }
                    let key = pieces[0].trimmingCharacters(in: .whitespaces)
                    let value = pieces[1].trimmingCharacters(in: .whitespaces)
                    if !key.isEmpty {
                        headers[key] = value
                    }
                }
            }
            let host = headers["Host"] ?? headers["host"]
            return ProxyTransport(
                type: .ws,
                host: host,
                path: params["ws-path"].flatMap { $0.isEmpty ? nil : $0 },
                headers: headers
            )
        }
        return ProxyTransport(type: .tcp)
    }

    private func resolveIPVersion(_ raw: String?, warnings: inout [String]) -> String? {
        guard let raw else { return nil }
        guard let mapped = ParserSupport.mapIPVersion(raw) else {
            warnings.append("ip-version 值无法识别，已忽略")
            return nil
        }
        return mapped
    }

    private func splitAlpn(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw
            .split(whereSeparator: { $0 == "|" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func isComment(_ line: String) -> Bool {
        line.hasPrefix("#") || line.hasPrefix("//") || line.hasPrefix(";")
    }
}
