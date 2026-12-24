import Foundation

public struct URIListParser: Sendable {
    public init() {}

    public func parse(content: String, source: SubscriptionSource) -> ParseResult {
        let lines = ParserSupport.dataLines(content)
        var nodes: [ProxyNode] = []
        var warnings: [String] = []
        var order = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let scheme = ParserSupport.schemePrefix(of: trimmed) else {
                warnings.append("第 \(order + 1) 行无法识别为 URI，已跳过")
                order += 1
                continue
            }

            let outcome = parseLine(trimmed, scheme: scheme, source: source, order: order)
            if let node = outcome.node {
                nodes.append(node)
            }
            warnings.append(contentsOf: outcome.warnings)
            order += 1
        }

        if nodes.isEmpty, warnings.isEmpty {
            warnings.append("未解析到任何节点")
        }
        return ParseResult(format: .plainURIList, nodes: nodes, warnings: warnings)
    }

    private func parseLine(
        _ line: String,
        scheme: String,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        switch scheme {
        case "hysteria2", "hy2":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["hysteria2 URI 结构无效，已跳过"])
            }
            return parseHysteria2(uri, source: source, order: order)
        case "trojan":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["trojan URI 结构无效，已跳过"])
            }
            return parseTrojan(uri, source: source, order: order)
        case "ss":
            return parseShadowsocks(line: line, source: source, order: order)
        case "vmess":
            return parseVMess(line: line, source: source, order: order)
        case "vless":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["vless URI 结构无效，已跳过"])
            }
            return parseVLESS(uri, source: source, order: order)
        case "tuic", "tuic-v5":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["tuic URI 结构无效，已跳过"])
            }
            return parseTUIC(uri, source: source, order: order)
        case "anytls":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["anytls URI 结构无效，已跳过"])
            }
            return parseAnyTLS(uri, source: source, order: order)
        case "socks", "socks5", "socks5h", "socks5-tls", "http", "https":
            guard let uri = ParsedURI(line: line) else {
                return (nil, ["\(scheme) URI 结构无效，已跳过"])
            }
            return parseSocksOrHTTP(uri, source: source, order: order)
        default:
            return parseUnsupported(scheme: scheme, line: line, source: source, order: order)
        }
    }

    // MARK: - Node Helpers

    private func baseNode(
        source: SubscriptionSource,
        order: Int,
        name: String?,
        protocolType: ProxyProtocol,
        host: String,
        port: Int,
        warnings: inout [String]
    ) -> ProxyNode {
        let resolvedName: String
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedName = name
        } else {
            resolvedName = "未命名节点\(order + 1)"
            warnings.append("节点缺少名称，已使用默认名称")
        }
        return ProxyNode(
            sourceID: source.id,
            groupName: source.groupName,
            sourceOrder: order,
            originalName: resolvedName,
            protocolType: protocolType,
            host: host,
            port: port
        )
    }

    private func decodedName(_ fragment: String?) -> String? {
        guard let fragment else { return nil }
        let decoded = ParserSupport.percentDecode(fragment)
        return decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : decoded
    }

    private func splitList(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func resolvedIPVersion(_ query: QueryParameters, warnings: inout [String]) -> String? {
        guard let raw = query.nonEmpty("ip-version") else { return nil }
        guard let mapped = ParserSupport.mapIPVersion(raw) else {
            warnings.append("ip-version 值无法识别，已忽略")
            return nil
        }
        return mapped
    }

    private func makeTransport(
        typeRaw: String,
        host: String?,
        path: String?,
        serviceName: String?,
        mode: String?,
        context: String,
        warnings: inout [String]
    ) -> ProxyTransport {
        switch typeRaw.lowercased() {
        case "tcp":
            return ProxyTransport(type: .tcp)
        case "ws":
            return ProxyTransport(type: .ws, host: host, path: path)
        case "grpc":
            return ProxyTransport(type: .grpc, host: host, serviceName: serviceName ?? path)
        case "httpupgrade", "http-upgrade":
            return ProxyTransport(type: .httpUpgrade, host: host, path: path)
        case "xhttp":
            return ProxyTransport(type: .xhttp, host: host, path: path, mode: mode)
        default:
            warnings.append("\(context)不支持的传输类型: \(typeRaw)，已按 tcp 保留")
            return ProxyTransport(type: .tcp)
        }
    }

    // MARK: - Hysteria 2

    private func parseHysteria2(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("hysteria2 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("hysteria2 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let password = uri.userinfo.map(ParserSupport.percentDecode),
              !password.isEmpty else {
            warnings.append("hysteria2 节点缺少密码，已跳过")
            return (nil, warnings)
        }

        let query = uri.query
        let handled: Set<String> = [
            "insecure", "sni", "alpn", "obfs", "obfs-password",
            "mport", "ports", "hop-interval", "hopinterval", "udp",
            "fast-open", "tfo", "ip-version", "pinsha256",
            "down", "download-bandwidth", "up",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "hysteria2 "))

        var skipCertVerify = false
        if let raw = query.value("insecure") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("hysteria2 insecure 值无法识别，已忽略")
            }
        }

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: .hysteria2,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.obfs = query.nonEmpty("obfs")
        node.obfsPassword = query.nonEmpty("obfs-password")
        node.portHopping = query.nonEmpty("mport") ?? query.nonEmpty("ports")
        if let interval = Int(query.nonEmpty("hop-interval") ?? query.nonEmpty("hopinterval") ?? ""),
           interval > 0 {
            node.portHoppingInterval = interval
        }
        node.downloadBandwidthMbps = ParserSupport.parseBandwidthMbps(
            query.nonEmpty("down") ?? query.nonEmpty("download-bandwidth")
        )
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        if query.has("pinsha256") {
            warnings.append("hysteria2 参数 pinSHA256 暂不支持，已忽略")
        }
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: query.nonEmpty("sni"),
            skipCertVerify: skipCertVerify,
            alpn: splitList(query.nonEmpty("alpn"))
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - Trojan

    private func parseTrojan(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("trojan 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("trojan 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let password = uri.userinfo.map(ParserSupport.percentDecode),
              !password.isEmpty else {
            warnings.append("trojan 节点缺少密码，已跳过")
            return (nil, warnings)
        }

        let query = uri.query
        let handled: Set<String> = [
            "allowinsecure", "insecure", "skip-cert-verify", "sni", "peer",
            "alpn", "type", "host", "path", "servicename", "service-name",
            "fp", "client-fingerprint", "udp", "tfo", "fast-open", "ip-version",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "trojan "))

        var skipCertVerify = false
        if let raw = query.value("allowinsecure") ?? query.value("insecure")
            ?? query.value("skip-cert-verify") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("trojan skip-cert-verify 值无法识别，已忽略")
            }
        }

        let transport = makeTransport(
            typeRaw: query.nonEmpty("type") ?? "tcp",
            host: query.nonEmpty("host"),
            path: query.nonEmpty("path"),
            serviceName: query.nonEmpty("servicename") ?? query.nonEmpty("service-name"),
            mode: nil,
            context: "trojan ",
            warnings: &warnings
        )

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: .trojan,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: query.nonEmpty("sni") ?? query.nonEmpty("peer"),
            skipCertVerify: skipCertVerify,
            alpn: splitList(query.nonEmpty("alpn")),
            clientFingerprint: query.nonEmpty("fp") ?? query.nonEmpty("client-fingerprint")
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - VLESS

    private func parseVLESS(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("vless 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("vless 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let uuid = uri.userinfo.map(ParserSupport.percentDecode), !uuid.isEmpty else {
            warnings.append("vless 节点缺少 uuid，已跳过")
            return (nil, warnings)
        }

        let query = uri.query
        let handled: Set<String> = [
            "encryption", "flow", "security", "sni", "peer", "fp", "client-fingerprint",
            "pbk", "sid", "type", "path", "host", "servicename", "service-name",
            "alpn", "allowinsecure", "insecure", "skip-cert-verify", "udp",
            "tfo", "fast-open", "ip-version", "headertype", "mode", "packet-encoding",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "vless "))

        if let encryption = query.nonEmpty("encryption"), encryption.lowercased() != "none" {
            warnings.append("vless encryption 值不受支持，已忽略")
        }
        if let headerType = query.nonEmpty("headertype"), headerType.lowercased() != "none" {
            warnings.append("vless headerType 暂不支持，已忽略")
        }

        let security = query.nonEmpty("security")?.lowercased()
        let publicKey = query.nonEmpty("pbk")
        let shortID = query.nonEmpty("sid")
        let isReality = security == "reality" || publicKey != nil
        var tlsEnabled = security == "tls" || isReality
        if let security, !["tls", "reality", "none"].contains(security) {
            warnings.append("vless security 值无法识别，已按非 TLS 处理")
            tlsEnabled = false
        }
        if isReality {
            if publicKey == nil {
                warnings.append("vless reality 缺少 public-key")
            }
            if let shortID {
                if !ParserSupport.isValidRealityShortID(shortID) {
                    warnings.append("vless reality short-id 格式无效")
                }
            } else {
                warnings.append("vless reality 缺少 short-id")
            }
        }

        var skipCertVerify = false
        if let raw = query.value("allowinsecure") ?? query.value("insecure")
            ?? query.value("skip-cert-verify") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("vless skip-cert-verify 值无法识别，已忽略")
            }
        }

        let transport = makeTransport(
            typeRaw: query.nonEmpty("type") ?? "tcp",
            host: query.nonEmpty("host"),
            path: query.nonEmpty("path"),
            serviceName: query.nonEmpty("servicename") ?? query.nonEmpty("service-name"),
            mode: query.nonEmpty("mode"),
            context: "vless ",
            warnings: &warnings
        )

        let packetEncoding = query.nonEmpty("packet-encoding")
        if packetEncoding != nil {
            warnings.append("vless packet-encoding 仅作诊断记录，Surge 渲染将忽略")
        }

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: .vless,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.username = uuid
        node.flow = query.nonEmpty("flow")
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.packetEncoding = packetEncoding
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: tlsEnabled,
            sni: query.nonEmpty("sni") ?? query.nonEmpty("peer"),
            skipCertVerify: skipCertVerify,
            alpn: splitList(query.nonEmpty("alpn")),
            clientFingerprint: query.nonEmpty("fp") ?? query.nonEmpty("client-fingerprint"),
            realityPublicKey: publicKey,
            realityShortID: shortID
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - Shadowsocks

    private func parseShadowsocks(
        line: String,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard let schemeRange = line.range(of: "://") else {
            warnings.append("ss URI 结构无效，已跳过")
            return (nil, warnings)
        }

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
        let query = QueryParameters(queryRaw)

        let cipher: String
        let password: String
        let host: String
        let port: Int

        if let at = rest.lastIndex(of: "@") {
            let userinfoRaw = String(rest[..<at])
            var hostPart = String(rest[rest.index(after: at)...])
            while hostPart.hasSuffix("/") {
                hostPart.removeLast()
            }
            let hostPort = ParserSupport.splitHostPort(hostPart)
            guard !hostPort.host.isEmpty, let parsedPort = ParserSupport.parsePort(hostPort.portString) else {
                warnings.append("ss 节点主机或端口无效，已跳过")
                return (nil, warnings)
            }
            host = hostPort.host
            port = parsedPort

            let decodedUserinfo = ParserSupport.percentDecode(userinfoRaw)
            let credentials: String
            if decodedUserinfo.contains(":") {
                credentials = decodedUserinfo
            } else if let data = ParserSupport.decodeBase64(decodedUserinfo),
                      let text = String(data: data, encoding: .utf8),
                      text.contains(":") {
                credentials = text
            } else {
                warnings.append("ss 节点 userinfo 无法解析，已跳过")
                return (nil, warnings)
            }

            let parts = credentials.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            cipher = String(parts.first ?? "").trimmingCharacters(in: .whitespaces)
            password = parts.count > 1 ? String(parts[1]) : ""
        } else {
            let body = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = ParserSupport.decodeBase64(body),
                  let decoded = String(data: data, encoding: .utf8),
                  let at = decoded.lastIndex(of: "@") else {
                warnings.append("ss Legacy 节点 Base64 无法解析，已跳过")
                return (nil, warnings)
            }
            let credentials = String(decoded[..<at])
            var hostPart = String(decoded[decoded.index(after: at)...])
            while hostPart.hasSuffix("/") {
                hostPart.removeLast()
            }
            let hostPort = ParserSupport.splitHostPort(hostPart)
            guard !hostPort.host.isEmpty, let parsedPort = ParserSupport.parsePort(hostPort.portString) else {
                warnings.append("ss 节点主机或端口无效，已跳过")
                return (nil, warnings)
            }
            host = hostPort.host
            port = parsedPort

            let parts = credentials.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            cipher = String(parts.first ?? "").trimmingCharacters(in: .whitespaces)
            password = parts.count > 1 ? String(parts[1]) : ""
        }

        guard !cipher.isEmpty, !password.isEmpty else {
            warnings.append("ss 节点缺少 cipher 或密码，已跳过")
            return (nil, warnings)
        }

        var protocolType: ProxyProtocol = .ss
        var unsupportedReason: String?
        var obfs: String?
        var obfsHost: String?
        var obfsURI: String?
        var shadowTLSPassword: String?
        var shadowTLSVersion: Int?
        var shadowTLSSNI: String?

        if let pluginRaw = query.nonEmpty("plugin") {
            let tokens = pluginRaw
                .split(separator: ";", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let pluginName = (tokens.first ?? "").lowercased()
            var options: [String: String] = [:]
            for token in tokens.dropFirst() {
                let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let keyPart = parts.first else { continue }
                let key = keyPart.trimmingCharacters(in: .whitespaces).lowercased()
                guard !key.isEmpty else { continue }
                let value = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                options[key] = value
            }

            switch pluginName {
            case "":
                break
            case "obfs-local", "simple-obfs", "obfs":
                obfs = options["obfs"] ?? options["mode"]
                obfsHost = options["obfs-host"] ?? options["host"]
                obfsURI = options["obfs-uri"]
                let known: Set<String> = ["obfs", "mode", "obfs-host", "host", "obfs-uri"]
                for key in options.keys.sorted() where !known.contains(key) {
                    warnings.append("ss 插件参数暂不支持: \(key)")
                }
            case "shadow-tls":
                shadowTLSPassword = options["password"]
                if let versionRaw = options["version"] ?? options["v"] {
                    shadowTLSVersion = Int(versionRaw)
                }
                shadowTLSSNI = options["host"] ?? options["sni"]
                let known: Set<String> = ["password", "version", "v", "host", "sni"]
                for key in options.keys.sorted() where !known.contains(key) {
                    warnings.append("ss shadow-tls 插件参数暂不支持: \(key)")
                }
            default:
                protocolType = .unsupported
                unsupportedReason = "不支持的 SS 插件: \(pluginName)"
                warnings.append("SS 插件 \(pluginName) 暂不支持，节点已标记为不支持")
            }
        }

        let handled: Set<String> = ["plugin", "udp", "tfo", "fast-open", "ip-version"]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "ss "))

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(fragmentRaw),
            protocolType: protocolType,
            host: host,
            port: port,
            warnings: &warnings
        )
        node.cipher = cipher
        node.password = password
        node.obfs = obfs
        node.obfsHost = obfsHost
        node.obfsURI = obfsURI
        node.shadowTLSPassword = shadowTLSPassword
        node.shadowTLSVersion = shadowTLSVersion
        node.shadowTLSSNI = shadowTLSSNI
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.unsupportedReason = unsupportedReason
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - VMess

    private func parseVMess(
        line: String,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard let schemeRange = line.range(of: "://") else {
            warnings.append("vmess URI 结构无效，已跳过")
            return (nil, warnings)
        }

        var rest = String(line[schemeRange.upperBound...])
        var fragmentRaw: String?
        if let hash = rest.firstIndex(of: "#") {
            fragmentRaw = String(rest[rest.index(after: hash)...])
            rest = String(rest[..<hash])
        }
        let body = rest.filter { !$0.isWhitespace }
        guard let data = ParserSupport.decodeBase64(body),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            warnings.append("vmess 节点 Base64 JSON 无法解析，已跳过")
            return (nil, warnings)
        }

        guard let host = jsonString(json, "add"), !host.isEmpty else {
            warnings.append("vmess 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = ParserSupport.parsePort(jsonString(json, "port")) else {
            warnings.append("vmess 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let uuid = jsonString(json, "id"), !uuid.isEmpty else {
            warnings.append("vmess 节点缺少 uuid，已跳过")
            return (nil, warnings)
        }

        let name = jsonString(json, "ps").flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            ?? decodedName(fragmentRaw)
        let network = (jsonString(json, "net") ?? "tcp").lowercased()
        let headerType = (jsonString(json, "type") ?? "").lowercased()
        let hostHeader = jsonString(json, "host")
        let path = jsonString(json, "path")
        let mode = jsonString(json, "mode")

        let transport: ProxyTransport
        switch network {
        case "tcp":
            if headerType == "http" {
                transport = ProxyTransport(type: .tcp, host: hostHeader, path: path)
                warnings.append("vmess TCP HTTP 伪装暂未完整支持，已保留 TCP 传输")
            } else {
                transport = ProxyTransport(type: .tcp)
            }
        case "ws":
            transport = ProxyTransport(type: .ws, host: hostHeader, path: path)
        case "grpc":
            transport = ProxyTransport(type: .grpc, host: hostHeader, serviceName: path)
        case "httpupgrade", "http-upgrade":
            transport = ProxyTransport(type: .httpUpgrade, host: hostHeader, path: path)
        case "http", "h2":
            transport = ProxyTransport(type: .httpUpgrade, host: hostHeader, path: path)
        case "xhttp":
            transport = ProxyTransport(
                type: .xhttp,
                host: hostHeader,
                path: path,
                mode: mode ?? (headerType.isEmpty ? nil : headerType)
            )
        default:
            warnings.append("vmess 不支持的传输类型: \(network)，已按 tcp 保留")
            transport = ProxyTransport(type: .tcp)
        }

        var skipCertVerify = false
        if let raw = jsonBool(json, "allowInsecure") ?? jsonBool(json, "skip-cert-verify") {
            skipCertVerify = raw
        }

        var alterID: Int?
        if let rawAid = jsonString(json, "aid") {
            alterID = Int(rawAid)
        }
        var vmessAEAD: Bool?
        if let explicit = jsonBool(json, "vmess-aead") {
            vmessAEAD = explicit
        } else if let alterID {
            vmessAEAD = alterID == 0
        }

        var node = baseNode(
            source: source,
            order: order,
            name: name,
            protocolType: .vmess,
            host: host,
            port: port,
            warnings: &warnings
        )
        node.username = uuid
        node.alterID = alterID
        node.vmessAEAD = vmessAEAD
        node.cipher = jsonString(json, "scy") ?? jsonString(json, "security") ?? jsonString(json, "cipher")
        node.udpRelay = jsonBool(json, "udp")
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: (jsonString(json, "tls")?.lowercased() == "tls"),
            sni: jsonString(json, "sni"),
            skipCertVerify: skipCertVerify,
            alpn: jsonStringArray(json, "alpn"),
            clientFingerprint: jsonString(json, "fp") ?? jsonString(json, "client-fingerprint")
        )
        node.ipVersion = ParserSupport.mapIPVersion(jsonString(json, "ip-version"))
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - TUIC / AnyTLS

    private func parseTUIC(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("tuic 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("tuic 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let userinfo = uri.userinfo.map(ParserSupport.percentDecode) else {
            warnings.append("tuic 节点缺少 uuid 与密码，已跳过")
            return (nil, warnings)
        }
        let parts = userinfo.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let username = String(parts.first ?? "")
        let password = parts.count > 1 ? String(parts[1]) : ""
        guard !username.isEmpty, !password.isEmpty else {
            warnings.append("tuic 节点缺少 uuid 或密码，已跳过")
            return (nil, warnings)
        }

        let query = uri.query
        let handled: Set<String> = [
            "alpn", "sni", "allowinsecure", "insecure", "skip-cert-verify",
            "udp", "tfo", "fast-open", "ip-version",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "tuic "))

        var skipCertVerify = false
        if let raw = query.value("allowinsecure") ?? query.value("insecure")
            ?? query.value("skip-cert-verify") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("tuic skip-cert-verify 值无法识别，已忽略")
            }
        }

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: .tuicV5,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.username = username
        node.password = password
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: query.nonEmpty("sni"),
            skipCertVerify: skipCertVerify,
            alpn: splitList(query.nonEmpty("alpn"))
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseAnyTLS(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("anytls 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("anytls 节点端口无效，已跳过")
            return (nil, warnings)
        }
        guard let password = uri.userinfo.map(ParserSupport.percentDecode),
              !password.isEmpty else {
            warnings.append("anytls 节点缺少密码，已跳过")
            return (nil, warnings)
        }

        let query = uri.query
        let handled: Set<String> = [
            "sni", "allowinsecure", "insecure", "skip-cert-verify", "alpn",
            "reuse", "udp", "tfo", "fast-open", "ip-version",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "anytls "))

        var skipCertVerify = false
        if let raw = query.value("allowinsecure") ?? query.value("insecure")
            ?? query.value("skip-cert-verify") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("anytls skip-cert-verify 值无法识别，已忽略")
            }
        }

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: .anytls,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.reuse = ParserSupport.parseBool(query.value("reuse"))
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: query.nonEmpty("sni"),
            skipCertVerify: skipCertVerify,
            alpn: splitList(query.nonEmpty("alpn"))
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - SOCKS5 / HTTP

    private func parseSocksOrHTTP(
        _ uri: ParsedURI,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings: [String] = []
        guard !uri.host.isEmpty else {
            warnings.append("\(uri.scheme) 节点缺少主机，已跳过")
            return (nil, warnings)
        }
        guard let port = uri.port else {
            warnings.append("\(uri.scheme) 节点端口无效，已跳过")
            return (nil, warnings)
        }

        var username: String?
        var password: String?
        if let userinfo = uri.userinfo {
            let decoded = ParserSupport.percentDecode(userinfo)
            if decoded.contains(":") {
                let parts = decoded.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                username = String(parts[0])
                password = parts.count > 1 ? String(parts[1]) : nil
            } else if !decoded.isEmpty {
                if let data = ParserSupport.decodeBase64(decoded),
                   let text = String(data: data, encoding: .utf8),
                   text.contains(":") {
                    let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    username = String(parts[0])
                    password = parts.count > 1 ? String(parts[1]) : nil
                } else {
                    username = decoded
                }
            }
        }

        let query = uri.query
        let handled: Set<String> = [
            "sni", "allowinsecure", "insecure", "skip-cert-verify", "udp",
            "tfo", "fast-open", "ip-version", "tls",
        ]
        warnings.append(contentsOf: query.unknownKeyWarnings(handled: handled, context: "\(uri.scheme) "))

        var protocolType: ProxyProtocol
        var tlsEnabled = false
        switch uri.scheme {
        case "socks", "socks5", "socks5h":
            protocolType = .socks5
        case "socks5-tls":
            protocolType = .socks5TLS
            tlsEnabled = true
        case "http":
            protocolType = .http
        case "https":
            protocolType = .https
            tlsEnabled = true
        default:
            protocolType = .unsupported
        }
        if let tlsValue = ParserSupport.parseBool(query.value("tls")), tlsValue {
            if protocolType == .socks5 {
                protocolType = .socks5TLS
            } else if protocolType == .http {
                protocolType = .https
            }
            tlsEnabled = true
        }

        var skipCertVerify = false
        if let raw = query.value("allowinsecure") ?? query.value("insecure")
            ?? query.value("skip-cert-verify") {
            if let parsed = ParserSupport.parseBool(raw) {
                skipCertVerify = parsed
            } else {
                warnings.append("\(uri.scheme) skip-cert-verify 值无法识别，已忽略")
            }
        }

        var node = baseNode(
            source: source,
            order: order,
            name: decodedName(uri.fragment),
            protocolType: protocolType,
            host: uri.host,
            port: port,
            warnings: &warnings
        )
        node.username = username
        node.password = password
        node.udpRelay = ParserSupport.parseBool(query.value("udp"))
        node.tfo = ParserSupport.parseBool(query.value("fast-open") ?? query.value("tfo"))
        node.ipVersion = resolvedIPVersion(query, warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: tlsEnabled,
            sni: query.nonEmpty("sni"),
            skipCertVerify: skipCertVerify
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - Unsupported

    private func parseUnsupported(
        scheme: String,
        line: String,
        source: SubscriptionSource,
        order: Int
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings = ["不支持的协议 \(scheme)，已保留为不支持节点"]
        let uri = ParsedURI(line: line)
        let name = decodedName(uri?.fragment)
        let node = ProxyNode(
            sourceID: source.id,
            groupName: source.groupName,
            sourceOrder: order,
            originalName: name ?? "未命名节点\(order + 1)",
            protocolType: .unsupported,
            host: uri?.host ?? "",
            port: uri?.port ?? 0,
            unsupportedReason: "不支持的协议: \(scheme)",
            warnings: warnings
        )
        warnings.append("节点已标记为不支持")
        return (node, warnings)
    }

    // MARK: - JSON Helpers

    private func jsonString(_ dict: [String: Any], _ key: String) -> String? {
        if let value = dict[key] as? String {
            return value
        }
        if let value = dict[key] as? NSNumber {
            return value.stringValue
        }
        return nil
    }

    private func jsonBool(_ dict: [String: Any], _ key: String) -> Bool? {
        if let value = dict[key] as? NSNumber {
            return value.boolValue
        }
        if let value = dict[key] as? String {
            return ParserSupport.parseBool(value)
        }
        if let value = dict[key] as? Bool {
            return value
        }
        return nil
    }

    private func jsonStringArray(_ dict: [String: Any], _ key: String) -> [String] {
        if let array = dict[key] as? [Any] {
            return array.compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        if let string = dict[key] as? String {
            return splitList(string)
        }
        return []
    }
}
