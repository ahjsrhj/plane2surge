import Foundation
import Yams

final class YAMLNodeAccess {
    private var anchors: [ObjectIdentifier: Node] = [:]

    init(root: Node) {
        collect(root)
    }

    func resolve(_ node: Node, depth: Int = 0) -> Node {
        guard depth < 32 else { return node }
        if case .alias(let alias) = node,
           let target = anchors[ObjectIdentifier(alias.anchor)] {
            return resolve(target, depth: depth + 1)
        }
        return node
    }

    private func collect(_ node: Node) {
        if let anchor = node.anchor {
            anchors[ObjectIdentifier(anchor)] = node
        }
        switch node {
        case .mapping(let mapping):
            for (key, value) in mapping {
                collect(key)
                collect(value)
            }
        case .sequence(let sequence):
            for item in sequence {
                collect(item)
            }
        case .scalar, .alias:
            break
        }
    }
}

struct YAMLValueReader {
    let mapping: Node.Mapping
    let access: YAMLNodeAccess

    func node(_ key: String) -> Node? {
        guard let value = mapping[key] else { return nil }
        return access.resolve(value)
    }

    func rawString(_ key: String) -> String? {
        guard let node = node(key), node.null == nil, let scalar = node.scalar else {
            return nil
        }
        return scalar.string
    }

    func string(_ key: String) -> String? {
        guard let value = rawString(key), !value.isEmpty else { return nil }
        return value
    }

    func int(_ key: String) -> Int? {
        guard let node = node(key) else { return nil }
        if let value = node.int {
            return value
        }
        guard let scalar = node.scalar else { return nil }
        return Int(scalar.string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func bool(_ key: String) -> Bool? {
        guard let node = node(key) else { return nil }
        if let value = node.bool {
            return value
        }
        guard let scalar = node.scalar else { return nil }
        return ParserSupport.parseBool(scalar.string)
    }

    func stringArray(_ key: String) -> [String]? {
        guard let node = node(key) else { return nil }
        if let sequence = node.sequence {
            let values = sequence.compactMap { item -> String? in
                let resolved = access.resolve(item)
                return resolved.scalar?.string
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            return values
        }
        if let scalar = node.scalar {
            let values = scalar.string
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return values
        }
        return nil
    }

    func mapping(_ key: String) -> Node.Mapping? {
        node(key)?.mapping
    }
}

public struct ClashYAMLParser: Sendable {
    public init() {}

    public func parse(content: String, source: SubscriptionSource) -> ParseResult {
        let cleaned = ParserSupport.stripBOMAndTrim(content)
        guard !cleaned.isEmpty else {
            return ParseResult(format: .clashYAML, warnings: ["YAML 内容为空"])
        }

        let root: Node
        var yamlWarnings: [String] = []
        do {
            guard let composed = try Yams.compose(yaml: cleaned) else {
                return ParseResult(format: .clashYAML, warnings: ["YAML 内容为空"])
            }
            root = composed
        } catch YamlError.duplicatedKeysInMapping {
            let sanitized = deduplicateYAMLKeys(cleaned)
            do {
                guard let composed = try Yams.compose(yaml: sanitized.yaml) else {
                    return ParseResult(format: .clashYAML, warnings: ["YAML 内容为空"])
                }
                root = composed
                yamlWarnings = sanitized.removed.map {
                    "YAML 存在重复键，已忽略后续重复项: \($0)"
                }
            } catch {
                return ParseResult(format: .clashYAML, warnings: ["YAML 解析失败，已跳过订阅"])
            }
        } catch {
            return ParseResult(format: .clashYAML, warnings: ["YAML 解析失败，已跳过订阅"])
        }

        let access = YAMLNodeAccess(root: root)
        guard let rootMapping = access.resolve(root).mapping else {
            return ParseResult(format: .clashYAML, warnings: ["YAML 顶层不是映射，无法读取 proxies"])
        }
        guard let proxiesNode = rootMapping["proxies"] ?? rootMapping["Proxy"],
              let sequence = access.resolve(proxiesNode).sequence else {
            return ParseResult(format: .clashYAML, warnings: ["未找到 proxies/Proxy 节点数组"])
        }

        var nodes: [ProxyNode] = []
        var warnings: [String] = yamlWarnings
        var order = 0

        for item in sequence {
            let resolved = access.resolve(item)
            guard let mapping = resolved.mapping else {
                warnings.append("第 \(order + 1) 个节点不是映射，已跳过")
                order += 1
                continue
            }
            let reader = YAMLValueReader(mapping: mapping, access: access)
            let outcome = parseProxy(reader: reader, index: order, source: source)
            if let node = outcome.node {
                nodes.append(node)
            }
            warnings.append(contentsOf: outcome.warnings.map { "节点 \(order + 1): \($0)" })
            order += 1
        }

        if nodes.isEmpty, warnings.isEmpty {
            warnings.append("未解析到任何节点")
        }
        return ParseResult(format: .clashYAML, nodes: nodes, warnings: warnings)
    }

    // MARK: - Proxy Dispatch

    private func parseProxy(
        reader: YAMLValueReader,
        index: Int,
        source: SubscriptionSource
    ) -> (node: ProxyNode?, warnings: [String]) {
        var warnings = duplicateKeyWarnings(reader.mapping)
        let type = reader.string("type")?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let name = reader.string("name")
        let server = reader.string("server")?.trimmingCharacters(in: .whitespaces) ?? ""
        let rawPort = reader.int("port")
        let validPort = rawPort.flatMap { (1...65535).contains($0) ? $0 : nil }

        let knownTypes: Set<String> = [
            "hysteria2", "hy2", "vless", "trojan", "ss", "shadowsocks", "vmess",
            "tuic", "tuic-v5", "anytls", "snell", "socks5", "socks5-tls",
            "http", "https",
        ]
        guard knownTypes.contains(type) else {
            let reason = "不支持的协议: \(type.isEmpty ? "未知" : type)"
            let node = makeBaseNode(
                source: source,
                index: index,
                name: name,
                protocolType: .unsupported,
                host: server,
                port: validPort ?? 0,
                warnings: &warnings
            )
            warnings.append(reason)
            var result = node
            result.unsupportedReason = reason
            result.warnings = warnings
            return (result, warnings)
        }

        guard !server.isEmpty else {
            warnings.append("缺少 server，已跳过")
            return (nil, warnings)
        }
        guard let port = validPort else {
            warnings.append("端口无效，已跳过")
            return (nil, warnings)
        }

        switch type {
        case "hysteria2", "hy2":
            return parseHysteria2(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "vless":
            return parseVLESS(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "trojan":
            return parseTrojan(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "ss", "shadowsocks":
            return parseShadowsocks(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "vmess":
            return parseVMess(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "tuic", "tuic-v5":
            return parseTUIC(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "anytls":
            return parseAnyTLS(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "snell":
            return parseSnell(reader, source: source, index: index, name: name, server: server, port: port, warnings: &warnings)
        case "socks5", "socks5-tls", "http", "https":
            return parseSocksOrHTTP(reader, source: source, index: index, name: name, server: server, port: port, type: type, warnings: &warnings)
        default:
            return (nil, warnings)
        }
    }

    // MARK: - Protocol Parsers

    private func parseHysteria2(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let password = reader.string("password") ?? reader.string("auth"),
              !password.isEmpty else {
            warnings.append("hysteria2 缺少密码，已跳过")
            return (nil, warnings)
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .hysteria2,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.obfs = reader.string("obfs")
        node.obfsPassword = reader.string("obfs-password")
        node.portHopping = reader.string("ports") ?? reader.string("mport")
        node.portHoppingInterval = reader.int("hop-interval") ?? reader.int("hopinterval")
        node.downloadBandwidthMbps = ParserSupport.parseBandwidthMbps(
            reader.string("down") ?? reader.string("download-bandwidth")
        )
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: reader.string("sni") ?? reader.string("servername"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? []
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseVLESS(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let uuid = reader.string("uuid"), !uuid.isEmpty else {
            warnings.append("vless 缺少 uuid，已跳过")
            return (nil, warnings)
        }

        let network = reader.string("network")?.lowercased() ?? "tcp"
        let transport = clashTransport(reader: reader, network: network, warnings: &warnings)
        let tlsFlag = reader.bool("tls") ?? false

        var realityPublicKey: String?
        var realityShortID: String?
        var realitySupport: Bool?
        var hasReality = false
        if let realityMapping = reader.mapping("reality-opts") {
            hasReality = true
            let realityReader = YAMLValueReader(mapping: realityMapping, access: reader.access)
            let publicKey = realityReader.rawString("public-key")
            let shortID = realityReader.rawString("short-id")
            realitySupport = realityReader.bool("support-x25519mlkem768")
                ?? realityReader.bool("support-x25519mlkem768")

            if let publicKey {
                if publicKey.isEmpty {
                    warnings.append("reality-opts.public-key 为空")
                } else {
                    realityPublicKey = publicKey
                }
            } else {
                warnings.append("reality-opts 缺少 public-key")
            }

            if let shortID {
                if shortID.isEmpty {
                    warnings.append("reality-opts.short-id 为空")
                } else if ParserSupport.isValidRealityShortID(shortID) {
                    realityShortID = shortID
                } else {
                    warnings.append("reality-opts.short-id 格式无效")
                }
            } else {
                warnings.append("reality-opts 缺少 short-id")
            }

            if realitySupport == true {
                warnings.append("reality-opts 的 ML-KEM 支持标记仅作诊断记录，Surge 渲染将忽略")
            }
        }

        let packetEncoding = reader.string("packet-encoding")
        if packetEncoding != nil {
            warnings.append("packet-encoding 仅作诊断记录，Surge 渲染将忽略")
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .vless,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.username = uuid
        node.flow = reader.string("flow")
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.packetEncoding = packetEncoding
        node.realitySupportX25519MLKEM768 = realitySupport
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: tlsFlag || hasReality,
            sni: reader.string("servername") ?? reader.string("sni"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? [],
            clientFingerprint: reader.string("client-fingerprint") ?? reader.string("fingerprint"),
            realityPublicKey: realityPublicKey,
            realityShortID: realityShortID
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseTrojan(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let password = reader.string("password"), !password.isEmpty else {
            warnings.append("trojan 缺少密码，已跳过")
            return (nil, warnings)
        }

        let network = reader.string("network")?.lowercased() ?? "tcp"
        let transport = clashTransport(reader: reader, network: network, warnings: &warnings)

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .trojan,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: reader.string("sni") ?? reader.string("servername"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? []
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseShadowsocks(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let cipher = reader.string("cipher"), !cipher.isEmpty else {
            warnings.append("ss 缺少 cipher，已跳过")
            return (nil, warnings)
        }
        guard let password = reader.string("password"), !password.isEmpty else {
            warnings.append("ss 缺少密码，已跳过")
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

        if let plugin = reader.string("plugin")?.lowercased() {
            let optionsMapping = reader.mapping("plugin-opts")
            let options = optionsMapping.map { YAMLValueReader(mapping: $0, access: reader.access) }
            switch plugin {
            case "obfs", "obfs-local", "simple-obfs":
                obfs = options?.string("mode") ?? options?.string("obfs")
                obfsHost = options?.string("host") ?? options?.string("obfs-host")
                obfsURI = options?.string("obfs-uri")
                warnUnknownPluginOptions(options, allowed: ["mode", "obfs", "host", "obfs-host", "obfs-uri"], context: "ss obfs", warnings: &warnings)
            case "shadow-tls":
                shadowTLSPassword = options?.string("password")
                shadowTLSVersion = options?.int("version")
                shadowTLSSNI = options?.string("host") ?? options?.string("sni")
                if shadowTLSPassword == nil {
                    warnings.append("ss shadow-tls 缺少密码")
                }
                warnUnknownPluginOptions(options, allowed: ["password", "version", "host", "sni"], context: "ss shadow-tls", warnings: &warnings)
            default:
                protocolType = .unsupported
                unsupportedReason = "不支持的 SS 插件: \(plugin)"
                warnings.append("SS 插件 \(plugin) 暂不支持，节点已标记为不支持")
            }
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: protocolType,
            host: server,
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
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.unsupportedReason = unsupportedReason
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseVMess(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let uuid = reader.string("uuid"), !uuid.isEmpty else {
            warnings.append("vmess 缺少 uuid，已跳过")
            return (nil, warnings)
        }

        let network = reader.string("network")?.lowercased() ?? "tcp"
        let transport = clashTransport(reader: reader, network: network, warnings: &warnings)
        let alterID = reader.int("alterId") ?? reader.int("alterid") ?? reader.int("aid")
        let aead: Bool?
        if let explicit = reader.bool("vmess-aead") {
            aead = explicit
        } else if let alterID {
            aead = alterID == 0
        } else {
            aead = nil
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .vmess,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.username = uuid
        node.alterID = alterID
        node.vmessAEAD = aead
        node.cipher = reader.string("cipher") ?? reader.string("scy")
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.transport = transport
        node.tls = ProxyTLSConfig(
            enabled: reader.bool("tls") ?? false,
            sni: reader.string("servername") ?? reader.string("sni"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? [],
            clientFingerprint: reader.string("client-fingerprint") ?? reader.string("fingerprint")
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseTUIC(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let uuid = reader.string("uuid"), !uuid.isEmpty else {
            warnings.append("tuic 缺少 uuid，已跳过")
            return (nil, warnings)
        }
        guard let password = reader.string("password"), !password.isEmpty else {
            warnings.append("tuic 缺少密码，已跳过")
            return (nil, warnings)
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .tuicV5,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.username = uuid
        node.password = password
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: reader.string("sni"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? []
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseAnyTLS(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let password = reader.string("password"), !password.isEmpty else {
            warnings.append("anytls 缺少密码，已跳过")
            return (nil, warnings)
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .anytls,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.password = password
        node.reuse = reader.bool("reuse")
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: reader.string("sni"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false,
            alpn: reader.stringArray("alpn") ?? []
        )
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseSnell(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        guard let psk = reader.string("psk"), !psk.isEmpty else {
            warnings.append("snell 缺少 psk，已跳过")
            return (nil, warnings)
        }

        let obfsOpts = reader.mapping("obfs-opts").map {
            YAMLValueReader(mapping: $0, access: reader.access)
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: .snell,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.password = psk
        node.snellVersion = reader.int("version")
        node.snellMode = obfsOpts?.string("mode")
        node.obfsHost = obfsOpts?.string("host")
        node.reuse = reader.bool("reuse")
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.warnings = warnings
        return (node, warnings)
    }

    private func parseSocksOrHTTP(
        _ reader: YAMLValueReader,
        source: SubscriptionSource,
        index: Int,
        name: String?,
        server: String,
        port: Int,
        type: String,
        warnings: inout [String]
    ) -> (node: ProxyNode?, warnings: [String]) {
        var protocolType: ProxyProtocol
        var tlsEnabled = false
        switch type {
        case "socks5":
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

        let tlsFlag = reader.bool("tls") ?? false
        if tlsFlag {
            if protocolType == .socks5 {
                protocolType = .socks5TLS
            } else if protocolType == .http {
                protocolType = .https
            }
            tlsEnabled = true
        }

        var node = makeBaseNode(
            source: source,
            index: index,
            name: name,
            protocolType: protocolType,
            host: server,
            port: port,
            warnings: &warnings
        )
        node.username = reader.string("username")
        node.password = reader.string("password")
        node.udpRelay = reader.bool("udp")
        node.tfo = reader.bool("fast-open") ?? reader.bool("tfo")
        node.ipVersion = resolveIPVersion(reader.string("ip-version"), warnings: &warnings)
        node.tls = ProxyTLSConfig(
            enabled: tlsEnabled,
            sni: reader.string("sni"),
            skipCertVerify: reader.bool("skip-cert-verify") ?? false
        )
        node.warnings = warnings
        return (node, warnings)
    }

    // MARK: - Transport

    private func clashTransport(
        reader: YAMLValueReader,
        network: String,
        warnings: inout [String]
    ) -> ProxyTransport {
        switch network {
        case "tcp":
            return ProxyTransport(type: .tcp)
        case "ws":
            let wsReader = reader.mapping("ws-opts").map {
                YAMLValueReader(mapping: $0, access: reader.access)
            }
            var headers: [String: String] = [:]
            if let headersMapping = wsReader?.mapping("headers") {
                for (key, value) in headersMapping {
                    if let keyString = reader.access.resolve(key).scalar?.string,
                       let valueString = reader.access.resolve(value).scalar?.string {
                        headers[keyString] = valueString
                    }
                }
            }
            if let maxEarly = wsReader?.string("max-early-data") {
                headers["max-early-data"] = maxEarly
            }
            if let earlyName = wsReader?.string("early-data-header-name") {
                headers["early-data-header-name"] = earlyName
            }
            let host = wsReader?.string("host") ?? headers["Host"] ?? headers["host"]
            return ProxyTransport(
                type: .ws,
                host: host,
                path: wsReader?.string("path"),
                headers: headers
            )
        case "grpc":
            let grpcReader = reader.mapping("grpc-opts").map {
                YAMLValueReader(mapping: $0, access: reader.access)
            }
            return ProxyTransport(
                type: .grpc,
                serviceName: grpcReader?.string("grpc-service-name")
            )
        case "xhttp":
            let xhttpReader = reader.mapping("xhttp-opts").map {
                YAMLValueReader(mapping: $0, access: reader.access)
            }
            var headers: [String: String] = [:]
            if let headersMapping = xhttpReader?.mapping("headers") {
                for (key, value) in headersMapping {
                    if let keyString = reader.access.resolve(key).scalar?.string,
                       let valueString = reader.access.resolve(value).scalar?.string {
                        headers[keyString] = valueString
                    }
                }
            }
            let host = xhttpReader?.string("host") ?? headers["Host"] ?? headers["host"]
            return ProxyTransport(
                type: .xhttp,
                host: host,
                path: xhttpReader?.string("path"),
                headers: headers,
                mode: xhttpReader?.string("mode")
            )
        case "httpupgrade", "http-upgrade":
            let optsMapping = reader.mapping("http-upgrade-opts") ?? reader.mapping("ws-opts")
            let optsReader = optsMapping.map {
                YAMLValueReader(mapping: $0, access: reader.access)
            }
            return ProxyTransport(
                type: .httpUpgrade,
                host: optsReader?.string("host"),
                path: optsReader?.string("path")
            )
        case "h2", "http":
            let optsMapping = reader.mapping("h2-opts") ?? reader.mapping("http-opts")
            let optsReader = optsMapping.map {
                YAMLValueReader(mapping: $0, access: reader.access)
            }
            let host = optsReader?.stringArray("host")?.first ?? optsReader?.string("host")
            let path = optsReader?.stringArray("path")?.first ?? optsReader?.string("path")
            return ProxyTransport(type: .httpUpgrade, host: host, path: path)
        default:
            warnings.append("不支持的传输类型: \(network)，已按 tcp 保留")
            return ProxyTransport(type: .tcp)
        }
    }

    // MARK: - Helpers

    private func makeBaseNode(
        source: SubscriptionSource,
        index: Int,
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
            resolvedName = "未命名节点\(index + 1)"
            warnings.append("节点缺少名称，已使用默认名称")
        }
        return ProxyNode(
            sourceID: source.id,
            groupName: source.groupName,
            sourceOrder: index,
            originalName: resolvedName,
            protocolType: protocolType,
            host: host,
            port: port
        )
    }

    private func resolveIPVersion(_ raw: String?, warnings: inout [String]) -> String? {
        guard let raw else { return nil }
        guard let mapped = ParserSupport.mapIPVersion(raw) else {
            warnings.append("ip-version 值无法识别，已忽略")
            return nil
        }
        return mapped
    }

    private func deduplicateYAMLKeys(_ yaml: String) -> (yaml: String, removed: [String]) {
        var scopes: [(indent: Int, keys: Set<String>)] = []
        var removed: [String] = []
        var output: [String] = []
        var skippingIndent: Int?
        var blockScalarIndent: Int?

        func indentation(_ line: String) -> Int {
            var count = 0
            for character in line {
                if character == " " || character == "\t" {
                    count += 1
                } else {
                    break
                }
            }
            return count
        }

        for line in ParserSupport.splitLines(yaml) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = indentation(line)

            if let skip = skippingIndent {
                if trimmed.isEmpty || indent > skip {
                    continue
                }
                skippingIndent = nil
            }
            if let block = blockScalarIndent {
                if trimmed.isEmpty || indent > block {
                    output.append(line)
                    continue
                }
                blockScalarIndent = nil
            }
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                output.append(line)
                continue
            }

            var content = trimmed
            var effectiveIndent = indent
            if content.hasPrefix("- ") || content == "-" {
                content = content.hasPrefix("- ")
                    ? String(content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    : ""
                effectiveIndent = indent + 2
            }

            while let last = scopes.last, last.indent > indent {
                scopes.removeLast()
            }

            guard !content.isEmpty,
                  !content.hasPrefix("{"),
                  !content.hasPrefix("["),
                  !content.hasPrefix("|"),
                  !content.hasPrefix(">"),
                  let colon = content.firstIndex(of: ":") else {
                output.append(line)
                continue
            }

            let afterColon = content[content.index(after: colon)...]
            guard afterColon.isEmpty || afterColon.first?.isWhitespace == true else {
                output.append(line)
                continue
            }

            var key = content[..<colon].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  !key.hasPrefix("&"),
                  !key.hasPrefix("*"),
                  !key.hasPrefix("?") else {
                output.append(line)
                continue
            }
            if key.count >= 2,
               (key.hasPrefix("\"") && key.hasSuffix("\"")
                   || key.hasPrefix("'") && key.hasSuffix("'")) {
                key = String(key.dropFirst().dropLast())
            }

            let value = afterColon.trimmingCharacters(in: .whitespaces)
            if let index = scopes.lastIndex(where: { $0.indent == effectiveIndent }) {
                if scopes[index].keys.contains(key) {
                    removed.append(key)
                    if value.isEmpty {
                        skippingIndent = effectiveIndent
                    }
                    continue
                }
                scopes[index].keys.insert(key)
            } else {
                scopes.append((effectiveIndent, [key]))
            }

            if value.hasPrefix("|") || value.hasPrefix(">") {
                blockScalarIndent = effectiveIndent
            }
            output.append(line)
        }

        return (output.joined(separator: "\n"), removed)
    }

    private func duplicateKeyWarnings(_ mapping: Node.Mapping) -> [String] {
        var counts: [String: Int] = [:]
        for (key, _) in mapping {
            if let name = key.scalar?.string {
                counts[name, default: 0] += 1
            }
        }
        return counts
            .filter { $0.value > 1 }
            .keys
            .sorted()
            .map { "存在重复键: \($0)" }
    }

    private func warnUnknownPluginOptions(
        _ reader: YAMLValueReader?,
        allowed: Set<String>,
        context: String,
        warnings: inout [String]
    ) {
        guard let reader else { return }
        for (key, _) in reader.mapping {
            guard let name = key.scalar?.string else { continue }
            if !allowed.contains(name) {
                warnings.append("\(context) 插件参数暂不支持: \(name)")
            }
        }
    }

}
