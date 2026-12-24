import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("Parser")
struct ParserTests {
    private let sourceID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!

    private func makeSource() -> SubscriptionSource {
        SubscriptionSource(
            id: sourceID,
            groupName: "测试分组",
            url: "https://example.com/subscription"
        )
    }

    private func parse(_ content: String) -> ParseResult {
        SubscriptionParser().parse(content: content, source: makeSource())
    }

    private func base64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    private func urlSafeBase64(_ text: String, stripPadding: Bool = true) -> String {
        var value = base64(text)
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        if stripPadding {
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        }
        return value
    }

    // MARK: - 5.1 Base64 与格式探测

    @Test("Base64 标准、URL-safe、无 padding、CRLF 与 BOM")
    func base64Variants() {
        let firstURI = "hysteria2://pass@example.com:443/?insecure=1&sni=sni.example.com#n1"
        let secondURI = "trojan://pass@example.org:443?allowInsecure=0&peer=a.example.org&sni=a.example.org&type=tcp#Trojan%20Node"
        let raw = firstURI + "\r\n" + secondURI + "\r\n"

        let padded = base64(raw)
        let unpadded = padded.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        #expect(FormatDetector.detect(padded) == .base64URIList)
        #expect(FormatDetector.detect(unpadded) == .base64URIList)

        let paddedResult = parse(padded)
        #expect(paddedResult.format == .base64URIList)
        #expect(paddedResult.nodes.count == 2)
        #expect(paddedResult.warnings.isEmpty)
        #expect(paddedResult.nodes[0].protocolType == .hysteria2)
        #expect(paddedResult.nodes[1].protocolType == .trojan)
        #expect(paddedResult.nodes[1].originalName == "Trojan Node")

        let unpaddedResult = parse(unpadded)
        #expect(unpaddedResult.nodes.count == 2)

        // 多行 Base64 + BOM + 前后空白
        let wrapped = "\u{FEFF}  " + padded.enumerated().map { index, character in
            index > 0 && index % 24 == 0 ? "\r\n\(character)" : String(character)
        }.joined() + "\r\n "
        #expect(FormatDetector.detect(wrapped) == .base64URIList)
        #expect(parse(wrapped).nodes.count == 2)

        // URL-safe Base64：内容含 Emoji，其 Base64 含 "+"
        let emojiRaw = "hysteria2://pass@example.com:443/?insecure=1&sni=sni.example.com#>>>"
        let emojiBase64 = base64(emojiRaw)
        #expect(emojiBase64.contains("+"))
        let urlSafe = urlSafeBase64(emojiRaw)
        #expect(urlSafe.contains("-") || urlSafe.contains("_"))
        let urlSafeResult = parse(urlSafe)
        #expect(urlSafeResult.format == .base64URIList)
        #expect(urlSafeResult.nodes.count == 1)
        #expect(urlSafeResult.nodes[0].originalName == ">>>")
    }

    @Test("非法 Base64、非 UTF-8、空白内容与明文 URI")
    func invalidBase64AndPlainDetection() {
        #expect(FormatDetector.detect("!!!not-base64!!!") == .unknown)
        #expect(FormatDetector.detect("a") == .unknown)

        let invalidUTF8 = Data([0xFF, 0xFE, 0xFD]).base64EncodedString()
        #expect(FormatDetector.detect(invalidUTF8) == .unknown)

        let whitespaceOnly = base64("   \r\n\t  ")
        #expect(FormatDetector.detect(whitespaceOnly) == .unknown)

        // Base64 解码后不是 URI/Surge 内容，不应识别为 base64URIList
        let yamlBase64 = base64("proxies:\n  - name: n\n")
        #expect(FormatDetector.detect(yamlBase64) == .unknown)

        let plain = "hysteria2://pass@example.com:443/?insecure=1&sni=sni.example.com#Node"
        #expect(FormatDetector.detect(plain) == .plainURIList)
        let plainResult = parse(plain)
        #expect(plainResult.format == .plainURIList)
        #expect(plainResult.nodes.count == 1)

        // 解码后混合不支持 scheme 也应解析为不支持节点而非静默丢弃
        let mixed = base64("hysteria2://pass@example.com:443/?insecure=1&sni=s#ok\nssr://YWJj#ssr")
        let mixedResult = parse(mixed)
        #expect(mixedResult.nodes.count == 2)
        #expect(mixedResult.nodes[0].protocolType == .hysteria2)
        #expect(mixedResult.nodes[1].protocolType == .unsupported)
        #expect(mixedResult.nodes[1].unsupportedReason?.contains("ssr") == true)
    }

    @Test("URI 列表支持 CR、LF、CRLF、注释与空行")
    func uriLineEndingsAndComments() {
        let content = "# comment\r// another\r\n\r"
            + "hysteria2://pass@example.com:443/?insecure=1&sni=s#A\r"
            + "trojan://pass@example.org:443?allowInsecure=0&sni=s&type=tcp#B\n"
            + "   \r\n"
        let result = parse(content)
        #expect(result.nodes.count == 2)
        #expect(result.nodes[0].originalName == "A")
        #expect(result.nodes[1].originalName == "B")
        #expect(result.warnings.isEmpty)
    }

    // MARK: - 5.3 Hysteria 2 / Trojan URI

    @Test("Hysteria2 URI 根路径、hy2、IPv6 与字段解析")
    func hysteria2URIParsing() {
        let line = "hysteria2://p%40ss@example.com:443/?insecure=1&sni=sni.example.com"
            + "&alpn=h3,h2&obfs=salamander&obfs-password=obfs-pass"
            + "&mport=20000-30000&hop-interval=30&udp=1&tfo=1&ip-version=ipv6-prefer"
            + "&down=100%20Mbps#%E6%B5%8B%E8%AF%95%2B1"
        let result = parse(line)
        #expect(result.nodes.count == 1)
        #expect(result.warnings.isEmpty)
        let node = result.nodes[0]
        #expect(node.protocolType == .hysteria2)
        #expect(node.host == "example.com")
        #expect(node.port == 443)
        #expect(node.password == "p@ss")
        #expect(node.tls.enabled)
        #expect(node.tls.sni == "sni.example.com")
        #expect(node.tls.skipCertVerify)
        #expect(node.tls.alpn == ["h3", "h2"])
        #expect(node.obfs == "salamander")
        #expect(node.obfsPassword == "obfs-pass")
        #expect(node.portHopping == "20000-30000")
        #expect(node.portHoppingInterval == 30)
        #expect(node.udpRelay == true)
        #expect(node.tfo == true)
        #expect(node.ipVersion == "prefer-v6")
        #expect(node.downloadBandwidthMbps == 100)
        // "+" 不能被当作空格
        #expect(node.originalName == "测试+1")

        let alias = parse("hy2://pass@example.com:8443?insecure=false&sni=s.example.com#hy2")
        #expect(alias.nodes.count == 1)
        #expect(alias.nodes[0].protocolType == .hysteria2)
        #expect(alias.nodes[0].port == 8443)
        #expect(alias.nodes[0].tls.skipCertVerify == false)

        let ipv6 = parse("hysteria2://pass@[2001:db8::1]:443/?insecure=0&sni=example.com#v6")
        #expect(ipv6.nodes.count == 1)
        #expect(ipv6.nodes[0].host == "2001:db8::1")
        #expect(ipv6.nodes[0].port == 443)
        #expect(ipv6.nodes[0].tls.skipCertVerify == false)

        let pin = parse("hysteria2://pass@example.com:443/?insecure=1&sni=s&pinSHA256=abc#pin")
        #expect(pin.nodes.count == 1)
        #expect(pin.warnings.contains { $0.contains("pinSHA256") })

        let missingPassword = parse("hysteria2://@example.com:443/?insecure=1&sni=s#x")
        #expect(missingPassword.nodes.isEmpty)
        #expect(missingPassword.warnings.contains { $0.contains("缺少密码") })

        let badPort = parse("hysteria2://pass@example.com:notaport/?insecure=1&sni=s#x")
        #expect(badPort.nodes.isEmpty)
        #expect(badPort.warnings.contains { $0.contains("端口无效") })
    }

    @Test("Trojan URI allowInsecure、sni/peer 优先级、传输类型与校验")
    func trojanURIParsing() {
        let both = parse(
            "trojan://secret@example.com:443?allowInsecure=0&peer=peer.example.com&sni=sni.example.com&type=tcp#Trojan%20Node"
        )
        #expect(both.nodes.count == 1)
        #expect(both.warnings.isEmpty)
        #expect(both.nodes[0].protocolType == .trojan)
        #expect(both.nodes[0].password == "secret")
        #expect(both.nodes[0].tls.enabled)
        #expect(both.nodes[0].tls.sni == "sni.example.com")
        #expect(both.nodes[0].tls.skipCertVerify == false)
        #expect(both.nodes[0].transport.type == .tcp)
        #expect(both.nodes[0].originalName == "Trojan Node")

        let onlyPeer = parse("trojan://secret@example.com:443?allowInsecure=1&peer=peer.example.com&type=tcp#p")
        #expect(onlyPeer.nodes[0].tls.sni == "peer.example.com")
        #expect(onlyPeer.nodes[0].tls.skipCertVerify)

        let insecureAlias = parse("trojan://secret@example.com:443?insecure=true&sni=s.example.com#i")
        #expect(insecureAlias.nodes[0].tls.skipCertVerify)

        let ws = parse("trojan://secret@example.com:443?allowInsecure=0&sni=s&type=ws&host=ws.example.com&path=%2Fws#ws")
        #expect(ws.nodes[0].transport.type == .ws)
        #expect(ws.nodes[0].transport.host == "ws.example.com")
        #expect(ws.nodes[0].transport.path == "/ws")

        let grpc = parse("trojan://secret@example.com:443?allowInsecure=0&sni=s&type=grpc&serviceName=svc#grpc")
        #expect(grpc.nodes[0].transport.type == .grpc)
        #expect(grpc.nodes[0].transport.serviceName == "svc")

        let ipv6 = parse("trojan://secret@[2001:db8::2]:443?allowInsecure=0&sni=s&type=tcp#v6")
        #expect(ipv6.nodes[0].host == "2001:db8::2")
        #expect(ipv6.nodes[0].port == 443)

        let missingPassword = parse("trojan://@example.com:443?allowInsecure=0&sni=s&type=tcp#x")
        #expect(missingPassword.nodes.isEmpty)
        #expect(missingPassword.warnings.contains { $0.contains("缺少密码") })

        let missingHost = parse("trojan://secret@:443?allowInsecure=0&sni=s&type=tcp#x")
        #expect(missingHost.nodes.isEmpty)
        #expect(missingHost.warnings.contains { $0.contains("缺少主机") })

        let badPort = parse("trojan://secret@example.com:abc?allowInsecure=0&sni=s&type=tcp#x")
        #expect(badPort.nodes.isEmpty)
        #expect(badPort.warnings.contains { $0.contains("端口无效") })

        let emptyFragment = parse("trojan://secret@example.com:443?allowInsecure=0&sni=s&type=tcp#")
        #expect(emptyFragment.nodes.count == 1)
        #expect(emptyFragment.nodes[0].originalName == "未命名节点1")
        #expect(emptyFragment.warnings.contains { $0.contains("缺少名称") })
    }

    // MARK: - 5.2 Shadowsocks 与 SIP003

    @Test("SS SIP002 明文与 Base64 userinfo、Legacy 格式")
    func shadowsocksVariants() {
        let plain = parse("ss://aes-128-gcm:PASS_SS_URI@example.com:8388#SS%20Plain")
        #expect(plain.nodes.count == 1)
        #expect(plain.nodes[0].protocolType == .ss)
        #expect(plain.nodes[0].cipher == "aes-128-gcm")
        #expect(plain.nodes[0].password == "PASS_SS_URI")
        #expect(plain.nodes[0].host == "example.com")
        #expect(plain.nodes[0].port == 8388)
        #expect(plain.nodes[0].originalName == "SS Plain")

        let credential = "SYNTH_SS_CIPHER:SYNTH_SS_PASS2"
        let padded = base64(credential)
        let noPadding = padded.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        let safe = urlSafeBase64(credential)
        for encoded in [padded, noPadding, safe] {
            let result = parse("ss://\(encoded)@example.com:8388#b64")
            #expect(result.nodes.count == 1)
            #expect(result.nodes[0].cipher == "SYNTH_SS_CIPHER")
            #expect(result.nodes[0].password == "SYNTH_SS_PASS2")
        }

        let legacyPayload = base64("chacha20-ietf-poly1305:legacy@example.com:443")
        let legacy = parse("ss://\(legacyPayload)#Legacy%20Node")
        #expect(legacy.nodes.count == 1)
        #expect(legacy.nodes[0].cipher == "chacha20-ietf-poly1305")
        #expect(legacy.nodes[0].password == "legacy")
        #expect(legacy.nodes[0].host == "example.com")
        #expect(legacy.nodes[0].port == 443)
        #expect(legacy.nodes[0].originalName == "Legacy Node")
    }

    @Test("SS SIP003 插件：obfs-local、simple-obfs、shadow-tls 与不支持插件")
    func shadowsocksPlugins() {
        let userinfo = base64("aes-128-gcm:secret")

        let obfsLocal = parse(
            "ss://\(userinfo)@example.com:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dobfs.example.com#obfs"
        )
        #expect(obfsLocal.nodes.count == 1)
        #expect(obfsLocal.nodes[0].protocolType == .ss)
        #expect(obfsLocal.nodes[0].obfs == "http")
        #expect(obfsLocal.nodes[0].obfsHost == "obfs.example.com")

        // 参数值包含逗号、等号、百分号
        let simpleObfs = parse(
            "ss://\(userinfo)@example.com:8388?plugin=simple-obfs%3Bobfs%3Dtls%3Bobfs-host%3Dex%2Cample%3Dhost%25.example.com%3Bobfs-uri%3Dhttps%3A%2F%2Fexample.com%2Fobfs#simple"
        )
        #expect(simpleObfs.nodes.count == 1)
        #expect(simpleObfs.nodes[0].obfs == "tls")
        #expect(simpleObfs.nodes[0].obfsHost == "ex,ample=host%.example.com")
        #expect(simpleObfs.nodes[0].obfsURI == "https://example.com/obfs")

        let shadowTLS = parse(
            "ss://\(userinfo)@example.com:8388?plugin=shadow-tls%3Bhost%3Dshadow.example.com%3Bpassword%3Dshadowpass%3Bversion%3D3#stls"
        )
        #expect(shadowTLS.nodes.count == 1)
        #expect(shadowTLS.nodes[0].protocolType == .ss)
        #expect(shadowTLS.nodes[0].shadowTLSPassword == "shadowpass")
        #expect(shadowTLS.nodes[0].shadowTLSVersion == 3)
        #expect(shadowTLS.nodes[0].shadowTLSSNI == "shadow.example.com")

        let v2ray = parse(
            "ss://\(userinfo)@example.com:8388?plugin=v2ray-plugin%3Bmode%3Dwebsocket%3Btls%3Dtrue%3Bhost%3Dexample.com%3Bmux%3D1#v2ray"
        )
        #expect(v2ray.nodes.count == 1)
        #expect(v2ray.nodes[0].protocolType == .unsupported)
        #expect(v2ray.nodes[0].unsupportedReason?.contains("v2ray-plugin") == true)
        #expect(v2ray.warnings.contains { $0.contains("v2ray-plugin") })

        let unknownPlugin = parse(
            "ss://\(userinfo)@example.com:8388?plugin=custom-plugin%3Bfoo%3Dbar#custom"
        )
        #expect(unknownPlugin.nodes.count == 1)
        #expect(unknownPlugin.nodes[0].protocolType == .unsupported)
        #expect(unknownPlugin.warnings.contains { $0.contains("custom-plugin") })
    }

    @Test("SS fragment 百分号解码（含特殊字符）且不转义 +")
    func shadowsocksFragmentDecoding() {
        let userinfo = base64("aes-128-gcm:secret")
        let encodedName = "%E6%B5%8B%E8%AF%95%3D%2C%23%3B%F0%9F%98%80%22%5C%0A%2B"
        let result = parse("ss://\(userinfo)@example.com:8388#\(encodedName)")
        #expect(result.nodes.count == 1)
        #expect(result.nodes[0].originalName == "测试=,#;😀\"\\\n+")
    }

    // MARK: - 5.3 VMess / VLESS / TUIC / AnyTLS / SOCKS / HTTP

    @Test("VMess Base64 JSON 解析")
    func vmessURIParsing() {
        let json = """
        {"v":"2","ps":"VMess Node","add":"example.com","port":"443","id":"11111111-1111-4111-8111-111111111111","aid":"0","scy":"auto","net":"ws","type":"none","host":"ws.example.com","path":"/ws","tls":"tls","sni":"sni.example.com","alpn":"h2,http/1.1"}
        """
        let result = parse("vmess://\(base64(json))#ignored")
        #expect(result.nodes.count == 1)
        let node = result.nodes[0]
        #expect(node.protocolType == .vmess)
        #expect(node.originalName == "VMess Node")
        #expect(node.username == "11111111-1111-4111-8111-111111111111")
        #expect(node.alterID == 0)
        #expect(node.vmessAEAD == true)
        #expect(node.cipher == "auto")
        #expect(node.transport.type == .ws)
        #expect(node.transport.host == "ws.example.com")
        #expect(node.transport.path == "/ws")
        #expect(node.tls.enabled)
        #expect(node.tls.sni == "sni.example.com")
        #expect(node.tls.alpn == ["h2", "http/1.1"])

        let grpcJSON = """
        {"ps":"VMess gRPC","add":"example.org","port":443,"id":"uuid-grpc","aid":0,"net":"grpc","path":"svc","tls":"tls"}
        """
        let grpc = parse("vmess://\(base64(grpcJSON))")
        #expect(grpc.nodes.count == 1)
        #expect(grpc.nodes[0].port == 443)
        #expect(grpc.nodes[0].transport.type == .grpc)
        #expect(grpc.nodes[0].transport.serviceName == "svc")
        #expect(grpc.nodes[0].vmessAEAD == true)

        let invalid = parse("vmess://not-valid-base64!!!")
        #expect(invalid.nodes.isEmpty)
        #expect(invalid.warnings.contains { $0.contains("vmess") })
    }

    @Test("VLESS URI REALITY 与传输")
    func vlessURIParsing() {
        let line = "vless://uuid-1234@example.com:443?encryption=none&flow=xtls-rprx-vision"
            + "&security=reality&sni=sni.example.com&fp=chrome&pbk=test-public-key&sid=abcd"
            + "&type=tcp&alpn=h2#VLESS%20Node"
        let result = parse(line)
        #expect(result.nodes.count == 1)
        #expect(result.warnings.isEmpty)
        let node = result.nodes[0]
        #expect(node.protocolType == .vless)
        #expect(node.username == "uuid-1234")
        #expect(node.flow == "xtls-rprx-vision")
        #expect(node.transport.type == .tcp)
        #expect(node.tls.enabled)
        #expect(node.tls.sni == "sni.example.com")
        #expect(node.tls.clientFingerprint == "chrome")
        #expect(node.tls.realityPublicKey == "test-public-key")
        #expect(node.tls.realityShortID == "abcd")
        #expect(node.tls.alpn == ["h2"])
        #expect(node.originalName == "VLESS Node")

        let ws = parse(
            "vless://uuid@example.com:443?security=tls&sni=s&type=ws&host=ws.example.com&path=%2Fws&packet-encoding=xudp#ws"
        )
        #expect(ws.nodes.count == 1)
        #expect(ws.nodes[0].transport.type == .ws)
        #expect(ws.nodes[0].transport.host == "ws.example.com")
        #expect(ws.nodes[0].transport.path == "/ws")
        #expect(ws.nodes[0].packetEncoding == "xudp")
        #expect(ws.warnings.contains { $0.contains("packet-encoding") })

        let grpc = parse("vless://uuid@example.com:443?security=tls&sni=s&type=grpc&serviceName=svc#grpc")
        #expect(grpc.nodes[0].transport.type == .grpc)
        #expect(grpc.nodes[0].transport.serviceName == "svc")

        let badShortID = parse("vless://uuid@example.com:443?security=reality&sni=s&pbk=pk&sid=zzzz#bad")
        #expect(badShortID.nodes.count == 1)
        #expect(badShortID.warnings.contains { $0.contains("short-id") })
    }

    @Test("TUIC、AnyTLS、SOCKS 与 HTTP URI")
    func otherURIParsing() {
        let tuic = parse("tuic://uuid-tuic:PASS_TUIC_URI@example.com:443?alpn=h3&sni=sni.example.com&udp=1#TUIC")
        #expect(tuic.nodes.count == 1)
        #expect(tuic.nodes[0].protocolType == .tuicV5)
        #expect(tuic.nodes[0].username == "uuid-tuic")
        #expect(tuic.nodes[0].password == "PASS_TUIC_URI")
        #expect(tuic.nodes[0].tls.enabled)
        #expect(tuic.nodes[0].tls.alpn == ["h3"])
        #expect(tuic.nodes[0].udpRelay == true)

        let anytls = parse("anytls://any-pass@example.com:443?sni=sni.example.com&insecure=1&reuse=1#AnyTLS")
        #expect(anytls.nodes.count == 1)
        #expect(anytls.nodes[0].protocolType == .anytls)
        #expect(anytls.nodes[0].password == "any-pass")
        #expect(anytls.nodes[0].tls.skipCertVerify)
        #expect(anytls.nodes[0].reuse == true)

        let socks = parse("socks5://user:PASS_SOCKS_URI@example.com:1080#Socks")
        #expect(socks.nodes.count == 1)
        #expect(socks.nodes[0].protocolType == .socks5)
        #expect(socks.nodes[0].username == "user")
        #expect(socks.nodes[0].password == "PASS_SOCKS_URI")

        let socksTLS = parse("socks5://example.com:1080?tls=1&sni=s.example.com#SocksTLS")
        #expect(socksTLS.nodes[0].protocolType == .socks5TLS)
        #expect(socksTLS.nodes[0].tls.enabled)

        let socksBase64 = parse("socks://\(base64("u:p"))@example.com:1080#SocksB64")
        #expect(socksBase64.nodes[0].username == "u")
        #expect(socksBase64.nodes[0].password == "p")

        let https = parse("https://user:PASS_HTTPS_URI@example.com:443?sni=s.example.com#HTTPS")
        #expect(https.nodes[0].protocolType == .https)
        #expect(https.nodes[0].tls.enabled)

        let http = parse("http://example.com:80?tls=1#HTTP")
        #expect(http.nodes[0].protocolType == .https)
        #expect(http.nodes[0].tls.enabled)

        let ssr = parse("ssr://YWJj#SSR")
        #expect(ssr.nodes.count == 1)
        #expect(ssr.nodes[0].protocolType == .unsupported)
        #expect(ssr.nodes[0].unsupportedReason?.contains("ssr") == true)

        let hysteria1 = parse("hysteria://example.com:443?auth=pass#HY1")
        #expect(hysteria1.nodes.count == 1)
        #expect(hysteria1.nodes[0].protocolType == .unsupported)
        #expect(hysteria1.nodes[0].unsupportedReason?.contains("hysteria") == true)
    }

    // MARK: - 5.4 Clash YAML

    @Test("Clash YAML VLESS 与 Hysteria2 完整字段及无关顶层段")
    func clashFullFields() {
        let yaml = """
        proxies:
          - name: "VLESS Reality"
            type: vless
            server: example.com
            port: 443
            uuid: 11111111-1111-4111-8111-111111111111
            flow: xtls-rprx-vision
            network: tcp
            tls: true
            servername: sni.example.com
            client-fingerprint: chrome
            skip-cert-verify: false
            udp: true
            packet-encoding: xudp
            ip-version: ipv6-prefer
            reality-opts:
              public-key: test-public-key
              short-id: a1b2
              support-x25519mlkem768: true
          - name: "Hysteria2 Node"
            type: hysteria2
            server: hy.example.com
            port: 8443
            password: test-pass
            sni: hy-sni.example.com
            skip-cert-verify: false
            alpn: ["h3"]
            obfs: salamander
            obfs-password: obfs-pass
            down: "100 Mbps"
            ports: "20000-30000"
            hop-interval: 30
            udp: true
            fast-open: true
            ip-version: ipv4
        rules:
          - MATCH,DIRECT
          - DOMAIN-SUFFIX,example.com,DIRECT
        proxy-groups:
          - name: Proxy
            type: select
            proxies: [VLESS Reality, Hysteria2 Node]
        rule-providers:
          test:
            type: http
            behavior: classical
            url: https://example.com/rules.yaml
            interval: 86400
        """

        #expect(FormatDetector.detect(yaml) == .clashYAML)
        let result = parse(yaml)
        #expect(result.format == .clashYAML)
        #expect(result.nodes.count == 2)

        let vless = result.nodes[0]
        #expect(vless.protocolType == .vless)
        #expect(vless.username == "11111111-1111-4111-8111-111111111111")
        #expect(vless.flow == "xtls-rprx-vision")
        #expect(vless.transport.type == .tcp)
        #expect(vless.tls.enabled)
        #expect(vless.tls.sni == "sni.example.com")
        #expect(vless.tls.clientFingerprint == "chrome")
        #expect(vless.tls.skipCertVerify == false)
        #expect(vless.tls.realityPublicKey == "test-public-key")
        #expect(vless.tls.realityShortID == "a1b2")
        #expect(vless.udpRelay == true)
        #expect(vless.packetEncoding == "xudp")
        #expect(vless.ipVersion == "prefer-v6")
        #expect(vless.realitySupportX25519MLKEM768 == true)

        let hy = result.nodes[1]
        #expect(hy.protocolType == .hysteria2)
        #expect(hy.password == "test-pass")
        #expect(hy.tls.sni == "hy-sni.example.com")
        #expect(hy.tls.alpn == ["h3"])
        #expect(hy.obfs == "salamander")
        #expect(hy.obfsPassword == "obfs-pass")
        #expect(hy.downloadBandwidthMbps == 100)
        #expect(hy.portHopping == "20000-30000")
        #expect(hy.portHoppingInterval == 30)
        #expect(hy.udpRelay == true)
        #expect(hy.tfo == true)
        #expect(hy.ipVersion == "v4-only")

        #expect(result.warnings.contains { $0.contains("packet-encoding") })
        #expect(result.warnings.contains { $0.contains("ML-KEM") })
        #expect(result.warnings.count == 2)
    }

    @Test("Clash YAML 类型归一化与 ip-version 映射")
    func clashTypeNormalizationAndIPVersion() {
        let yaml = """
        proxies:
          - name: "HY String Port"
            type: hysteria2
            server: a.example.com
            port: "443"
            password: p
            sni: s.example.com
            alpn: h2,http/1.1
            skip-cert-verify: "true"
            udp: "1"
            tfo: "0"
            ip-version: ipv4
          - name: "HY v6"
            type: hysteria2
            server: b.example.com
            port: 443
            auth: p
            ip-version: ipv6
          - name: "HY dual"
            type: hysteria2
            server: c.example.com
            port: 443
            password: p
            ip-version: dual
          - name: "HY prefer v4"
            type: hysteria2
            server: d.example.com
            port: 443
            password: p
            ip-version: ipv4-prefer
          - name: "HY prefer v6"
            type: hysteria2
            server: e.example.com
            port: 443
            password: p
            ip-version: ipv6-prefer
          - name: "HY no ip"
            type: hysteria2
            server: f.example.com
            port: 443
            password: p
        """

        let result = parse(yaml)
        #expect(result.nodes.count == 6)
        let first = result.nodes[0]
        #expect(first.port == 443)
        #expect(first.tls.alpn == ["h2", "http/1.1"])
        #expect(first.tls.skipCertVerify)
        #expect(first.udpRelay == true)
        #expect(first.tfo == false)
        #expect(first.ipVersion == "v4-only")
        #expect(result.nodes[1].ipVersion == "v6-only")
        #expect(result.nodes[2].ipVersion == "dual")
        #expect(result.nodes[3].ipVersion == "prefer-v4")
        #expect(result.nodes[4].ipVersion == "prefer-v6")
        #expect(result.nodes[5].ipVersion == nil)

        let invalidPorts = """
        proxies:
          - {name: zero, type: hysteria2, server: a.example.com, port: 0, "password": p}
          - {name: huge, type: hysteria2, server: b.example.com, port: 65536, "password": p}
          - {name: negative, type: hysteria2, server: c.example.com, port: -1, "password": p}
          - {name: text, type: hysteria2, server: d.example.com, port: abc, "password": p}
          - {name: ok, type: hysteria2, server: e.example.com, port: 443, "password": p}
        """
        let invalidResult = parse(invalidPorts)
        #expect(invalidResult.nodes.count == 1)
        #expect(invalidResult.nodes[0].originalName == "ok")
        #expect(invalidResult.warnings.filter { $0.contains("端口无效") }.count == 4)
    }

    @Test("Clash YAML VLESS reality-opts 校验与传输选项")
    func clashVLESSRealityAndTransports() {
        let yaml = """
        proxies:
          - name: missing-pub
            type: vless
            server: a.example.com
            port: 443
            uuid: u1
            reality-opts:
              short-id: abcd
          - name: missing-sid
            type: vless
            server: b.example.com
            port: 443
            uuid: u2
            reality-opts:
              public-key: pk
          - name: empty-sid
            type: vless
            server: c.example.com
            port: 443
            uuid: u3
            reality-opts:
              public-key: pk
              short-id: ""
          - name: invalid-sid
            type: vless
            server: d.example.com
            port: 443
            uuid: u4
            reality-opts:
              public-key: pk
              short-id: zzzz
          - name: valid-no-support
            type: vless
            server: e.example.com
            port: 443
            uuid: u5
            reality-opts:
              public-key: pk
              short-id: abcd
              support-x25519mlkem768: false
          - name: ws
            type: vless
            server: f.example.com
            port: 443
            uuid: u6
            network: ws
            ws-opts:
              path: /ws
              headers:
                Host: ws.example.com
          - name: grpc
            type: vless
            server: g.example.com
            port: 443
            uuid: u7
            network: grpc
            grpc-opts:
              grpc-service-name: svc
          - name: xhttp
            type: vless
            server: h.example.com
            port: 443
            uuid: u8
            network: xhttp
            xhttp-opts:
              path: /x
              host: x.example.com
              mode: auto
          - name: tcp
            type: vless
            server: i.example.com
            port: 443
            uuid: u9
            network: tcp
        """

        let result = parse(yaml)
        #expect(result.nodes.count == 9)
        #expect(result.warnings.contains { $0.contains("缺少 public-key") })
        #expect(result.warnings.contains { $0.contains("缺少 short-id") })
        #expect(result.warnings.contains { $0.contains("short-id 为空") })
        #expect(result.warnings.contains { $0.contains("short-id 格式无效") })
        #expect(!result.warnings.contains { $0.contains("ML-KEM") })

        #expect(result.nodes[4].tls.enabled)
        #expect(result.nodes[4].realitySupportX25519MLKEM768 == false)
        #expect(result.nodes[4].tls.realityPublicKey == "pk")
        #expect(result.nodes[4].tls.realityShortID == "abcd")

        #expect(result.nodes[5].transport.type == .ws)
        #expect(result.nodes[5].transport.host == "ws.example.com")
        #expect(result.nodes[5].transport.path == "/ws")

        #expect(result.nodes[6].transport.type == .grpc)
        #expect(result.nodes[6].transport.serviceName == "svc")

        #expect(result.nodes[7].transport.type == .xhttp)
        #expect(result.nodes[7].transport.host == "x.example.com")
        #expect(result.nodes[7].transport.path == "/x")
        #expect(result.nodes[7].transport.mode == "auto")

        #expect(result.nodes[8].transport.type == .tcp)
    }

    @Test("Clash YAML SS、VMess、Trojan、TUIC、AnyTLS、Snell、SOCKS/HTTP 与不支持协议")
    func clashOtherProtocols() {
        let yaml = """
        proxies:
          - name: "SS Obfs"
            type: ss
            server: ss.example.com
            port: 8388
            cipher: aes-128-gcm
            password: ss-pass
            plugin: obfs
            plugin-opts:
              mode: tls
              host: obfs.example.com
            udp: true
            tfo: true
            ip-version: ipv4
          - name: "SS ShadowTLS"
            type: ss
            server: st.example.com
            port: 8388
            cipher: SYNTH_SS_CIPHER
            password: ss-pass
            plugin: shadow-tls
            plugin-opts:
              host: shadow.example.com
              password: shadow-pass
              version: 3
          - name: "SS v2ray"
            type: ss
            server: v2.example.com
            port: 8388
            cipher: aes-128-gcm
            password: ss-pass
            plugin: v2ray-plugin
            plugin-opts:
              mode: websocket
              tls: true
          - name: "VMess WS"
            type: vmess
            server: vm.example.com
            port: 443
            uuid: uuid-vmess
            alterId: 0
            cipher: auto
            tls: true
            servername: vm-sni.example.com
            network: ws
            ws-opts:
              path: /ws
              headers:
                Host: ws.example.com
            udp: true
            fast-open: true
            client-fingerprint: chrome
            ip-version: ipv4-prefer
          - name: "Trojan WS"
            type: trojan
            server: tr.example.com
            port: 443
            password: tr-pass
            sni: tr-sni.example.com
            skip-cert-verify: true
            network: ws
            ws-opts:
              path: /tr
              headers:
                Host: tr-ws.example.com
            udp: true
            alpn: h2
            ip-version: dual
          - name: "TUIC Node"
            type: tuic
            server: tuic.example.com
            port: 443
            uuid: uuid-tuic
            password: PASS_TUIC_URI
            sni: tuic-sni.example.com
            alpn: [h3]
            skip-cert-verify: true
            udp: true
            ip-version: ipv6
          - name: "AnyTLS Node"
            type: anytls
            server: any.example.com
            port: 443
            password: any-pass
            sni: any-sni.example.com
            skip-cert-verify: false
            alpn: h2
            reuse: true
            udp: true
          - name: "Snell Node"
            type: snell
            server: snell.example.com
            port: 443
            psk: snell-pass
            version: 4
            obfs-opts:
              mode: tls
              host: snell-obfs.example.com
            reuse: true
            udp: true
          - name: "SOCKS Node"
            type: socks5
            server: socks.example.com
            port: 1080
            username: user
            password: pass
            udp: true
            tls: true
            sni: socks-sni.example.com
            skip-cert-verify: true
          - name: "HTTP Node"
            type: http
            server: http.example.com
            port: 80
            username: user
            password: pass
          - name: "SSR Node"
            type: ssr
            server: ssr.example.com
            port: 8388
            cipher: aes-256-cfb
            password: p
          - name: "HY1 Node"
            type: hysteria
            server: hy1.example.com
            port: 443
        """

        let result = parse(yaml)
        #expect(result.nodes.count == 12)

        let ss = result.nodes[0]
        #expect(ss.protocolType == .ss)
        #expect(ss.cipher == "aes-128-gcm")
        #expect(ss.obfs == "tls")
        #expect(ss.obfsHost == "obfs.example.com")
        #expect(ss.udpRelay == true)
        #expect(ss.tfo == true)
        #expect(ss.ipVersion == "v4-only")

        let shadow = result.nodes[1]
        #expect(shadow.shadowTLSPassword == "shadow-pass")
        #expect(shadow.shadowTLSVersion == 3)
        #expect(shadow.shadowTLSSNI == "shadow.example.com")

        let v2ray = result.nodes[2]
        #expect(v2ray.protocolType == .unsupported)
        #expect(v2ray.unsupportedReason?.contains("v2ray-plugin") == true)
        #expect(result.warnings.contains { $0.contains("v2ray-plugin") })

        let vmess = result.nodes[3]
        #expect(vmess.protocolType == .vmess)
        #expect(vmess.username == "uuid-vmess")
        #expect(vmess.alterID == 0)
        #expect(vmess.vmessAEAD == true)
        #expect(vmess.cipher == "auto")
        #expect(vmess.transport.type == .ws)
        #expect(vmess.transport.host == "ws.example.com")
        #expect(vmess.transport.path == "/ws")
        #expect(vmess.tls.enabled)
        #expect(vmess.tls.sni == "vm-sni.example.com")
        #expect(vmess.tls.clientFingerprint == "chrome")
        #expect(vmess.udpRelay == true)
        #expect(vmess.tfo == true)
        #expect(vmess.ipVersion == "prefer-v4")

        let trojan = result.nodes[4]
        #expect(trojan.protocolType == .trojan)
        #expect(trojan.password == "tr-pass")
        #expect(trojan.tls.sni == "tr-sni.example.com")
        #expect(trojan.tls.skipCertVerify)
        #expect(trojan.tls.alpn == ["h2"])
        #expect(trojan.transport.type == .ws)
        #expect(trojan.transport.host == "tr-ws.example.com")
        #expect(trojan.transport.path == "/tr")
        #expect(trojan.ipVersion == "dual")

        let tuic = result.nodes[5]
        #expect(tuic.protocolType == .tuicV5)
        #expect(tuic.username == "uuid-tuic")
        #expect(tuic.password == "PASS_TUIC_URI")
        #expect(tuic.tls.alpn == ["h3"])
        #expect(tuic.tls.skipCertVerify)
        #expect(tuic.ipVersion == "v6-only")

        let anytls = result.nodes[6]
        #expect(anytls.protocolType == .anytls)
        #expect(anytls.password == "any-pass")
        #expect(anytls.tls.alpn == ["h2"])
        #expect(anytls.reuse == true)
        #expect(anytls.udpRelay == true)

        let snell = result.nodes[7]
        #expect(snell.protocolType == .snell)
        #expect(snell.password == "snell-pass")
        #expect(snell.snellVersion == 4)
        #expect(snell.snellMode == "tls")
        #expect(snell.obfsHost == "snell-obfs.example.com")
        #expect(snell.reuse == true)
        #expect(snell.udpRelay == true)

        let socks = result.nodes[8]
        #expect(socks.protocolType == .socks5TLS)
        #expect(socks.username == "user")
        #expect(socks.password == "pass")
        #expect(socks.tls.enabled)
        #expect(socks.tls.sni == "socks-sni.example.com")
        #expect(socks.tls.skipCertVerify)
        #expect(socks.udpRelay == true)

        let http = result.nodes[9]
        #expect(http.protocolType == .http)
        #expect(http.username == "user")

        let ssr = result.nodes[10]
        #expect(ssr.protocolType == .unsupported)
        #expect(ssr.unsupportedReason?.contains("ssr") == true)
        #expect(ssr.host == "ssr.example.com")
        #expect(ssr.port == 8388)

        let hysteria1 = result.nodes[11]
        #expect(hysteria1.protocolType == .unsupported)
        #expect(hysteria1.unsupportedReason?.contains("hysteria") == true)
    }

    @Test("Clash YAML 锚点、别名、重复键、flow、literal、多文档、BOM 与 CRLF")
    func clashYAMLSyntaxFeatures() {
        let yaml = """
        ---
        x-sni: &sni sni.example.com
        x-reality: &reality
          public-key: alias-pub
          short-id: abcd
        proxies:
          - name: 'Alias Node'
            type: vless
            server: alias.example.com
            port: 443
            uuid: uuid-alias
            tls: true
            sni: *sni
            reality-opts: *reality
          - {name: 'Flow Node', type: hysteria2, server: flow.example.com, port: 443, "password": p, sni: s}
          - name: |-
              Literal Node
            type: hysteria2
            server: literal.example.com
            port: 443
            password: p
          - name: First
            name: Second
            type: hysteria2
            server: dup.example.com
            port: 443
            password: p
        ...
        """

        let content = "\u{FEFF}" + yaml.replacingOccurrences(of: "\n", with: "\r\n")
        let result = parse(content)
        #expect(result.nodes.count == 4)

        let aliasNode = result.nodes[0]
        #expect(aliasNode.tls.sni == "sni.example.com")
        #expect(aliasNode.tls.realityPublicKey == "alias-pub")
        #expect(aliasNode.tls.realityShortID == "abcd")

        let flow = result.nodes[1]
        #expect(flow.originalName == "Flow Node")
        #expect(flow.protocolType == .hysteria2)
        #expect(flow.port == 443)

        let literal = result.nodes[2]
        #expect(literal.originalName == "Literal Node")

        let duplicate = result.nodes[3]
        #expect(duplicate.protocolType == .hysteria2)
        #expect(result.warnings.contains { $0.contains("重复键") })
    }

    // MARK: - Surge [Proxy]

    @Test("Surge [Proxy] 片段解析并忽略其他 section")
    func surgeProxyParsing() {
        let content = """
        [General]
        lcd = false

        [Proxy]
        HY2 = hysteria2, hy.example.com, 443, password=hy-pass, sni=hy-sni.example.com, skip-cert-verify=true, alpn=h3|h2, udp-relay=true, tfo=true, ip-version=prefer-v6
        VLESS = vless, vl.example.com, 443, username=uuid-vless, tls=true, sni=vl-sni.example.com, client-fingerprint=chrome, flow=xtls-rprx-vision, reality-public-key=pub, reality-short-id=abcd, udp-relay=true, ip-version=ipv6-prefer
        VMESS = vmess, vm.example.com, 443, username=uuid-vmess, ws=true, ws-path=/ws, ws-headers=Host:ws.example.com, tls=true, vmess-aead=true
        UNKNOWN = wireguard, wg.example.com, 51820, private-key=secret

        [Rule]
        FINAL,DIRECT
        """

        #expect(FormatDetector.detect(content) == .surgeProxy)
        let result = parse(content)
        #expect(result.format == .surgeProxy)
        #expect(result.nodes.count == 4)

        let hy = result.nodes[0]
        #expect(hy.protocolType == .hysteria2)
        #expect(hy.password == "hy-pass")
        #expect(hy.tls.sni == "hy-sni.example.com")
        #expect(hy.tls.skipCertVerify)
        #expect(hy.tls.alpn == ["h3", "h2"])
        #expect(hy.udpRelay == true)
        #expect(hy.tfo == true)
        #expect(hy.ipVersion == "prefer-v6")

        let vless = result.nodes[1]
        #expect(vless.protocolType == .vless)
        #expect(vless.username == "uuid-vless")
        #expect(vless.flow == "xtls-rprx-vision")
        #expect(vless.tls.sni == "vl-sni.example.com")
        #expect(vless.tls.clientFingerprint == "chrome")
        #expect(vless.tls.realityPublicKey == "pub")
        #expect(vless.tls.realityShortID == "abcd")
        #expect(vless.ipVersion == "prefer-v6")

        let vmess = result.nodes[2]
        #expect(vmess.protocolType == .vmess)
        #expect(vmess.username == "uuid-vmess")
        #expect(vmess.transport.type == .ws)
        #expect(vmess.transport.path == "/ws")
        #expect(vmess.transport.host == "ws.example.com")
        #expect(vmess.vmessAEAD == true)

        let unknown = result.nodes[3]
        #expect(unknown.protocolType == .unsupported)
        #expect(unknown.unsupportedReason?.contains("wireguard") == true)
        #expect(result.warnings.contains { $0.contains("wireguard") })
    }

    // MARK: - 过滤词

    @Test("默认排除词覆盖公告、套餐、频道与会员")
    func defaultJunkKeywords() {
        let keywords = FilterConfig.commonJunkExcludeKeywords
        for keyword in ["公告", "套餐", "频道", "会员"] {
            #expect(keywords.contains(keyword))
        }
        #expect(FilterConfig.default.excludeKeywords == keywords)
    }

    @Test("JSON 风格 Clash YAML 也能被探测和解析")
    func jsonStyleClashDetection() {
        let content = """
        {
          "mode": "rule",
          "proxies": [
            {
              "name": "JSON Node",
              "type": "hysteria2",
              "server": "json.example.com",
              "port": 443,
              "password": "json-pass",
              "sni": "sni.example.com"
            }
          ],
          "rules": ["MATCH,DIRECT"]
        }
        """
        #expect(FormatDetector.detect(content) == .clashYAML)
        let result = parse(content)
        #expect(result.format == .clashYAML)
        #expect(result.nodes.count == 1)
        #expect(result.nodes[0].protocolType == .hysteria2)
        #expect(result.nodes[0].password == "json-pass")
        #expect(result.nodes[0].host == "json.example.com")
    }
}
