import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("管线与渲染器", .serialized)
struct PipelineAndRendererTests {
    private let sourceAID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let sourceBID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    // MARK: - Helpers

    private func makeSource(
        id: UUID = UUID(),
        groupName: String = "小众",
        url: String = "https://example.com/sub",
        isEnabled: Bool = true,
        showCountryEmoji: Bool = true,
        renameRules: [RenameRule] = [],
        filter: FilterConfig = FilterConfig(
            includeKeywords: [],
            excludeKeywords: [],
            useRegex: false
        )
    ) -> SubscriptionSource {
        SubscriptionSource(
            id: id,
            groupName: groupName,
            url: url,
            isEnabled: isEnabled,
            showCountryEmoji: showCountryEmoji,
            renameRules: renameRules,
            filter: filter
        )
    }

    private func makeNode(
        name: String = "节点",
        protocolType: ProxyProtocol = .ss,
        sourceID: UUID? = nil,
        groupName: String = "测试",
        sourceOrder: Int = 0,
        host: String = "192.0.2.1",
        port: Int = 443,
        password: String? = "pass",
        username: String? = nil,
        cipher: String? = nil
    ) -> ProxyNode {
        ProxyNode(
            sourceID: sourceID ?? sourceAID,
            groupName: groupName,
            sourceOrder: sourceOrder,
            originalName: name,
            protocolType: protocolType,
            host: host,
            port: port,
            password: password,
            username: username,
            cipher: cipher
        )
    }

    private func renderLine(_ node: ProxyNode) -> RenderResult {
        Surge6Renderer().render(nodes: [node], generatedAt: testTimestamp())
    }

    private func firstNodeLine(_ result: RenderResult) -> String {
        result.content
            .split(separator: "\n")
            .map(String.init)
            .first { !$0.isEmpty && !$0.hasPrefix("[") && !$0.hasPrefix("#") } ?? ""
    }

    // MARK: - FilterStage

    @Test("过滤：排除优先于包含并记录命中关键字")
    func filterExcludeWinsOverInclude() {
        let filter = FilterConfig(
            includeKeywords: ["香港"],
            excludeKeywords: ["剩余流量"],
            useRegex: false
        )
        let stage = FilterStage()

        let excluded = stage.evaluate(name: "香港 剩余流量", config: filter)
        #expect(!excluded.isAccepted)
        #expect(excluded.reason == "excludedKeyword")
        #expect(excluded.matchedKeyword == "剩余流量")

        let kept = stage.evaluate(name: "香港01", config: filter)
        #expect(kept.isAccepted)
        #expect(kept.matchedKeyword == "香港")
    }

    @Test("过滤：include 为空保留全部，非空至少命中一个")
    func filterIncludeSemantics() {
        let stage = FilterStage()
        let emptyInclude = FilterConfig(
            includeKeywords: [],
            excludeKeywords: [],
            useRegex: false
        )
        #expect(stage.evaluate(name: "任意节点", config: emptyInclude).isAccepted)

        let include = FilterConfig(
            includeKeywords: ["香港", "日本"],
            excludeKeywords: [],
            useRegex: false
        )
        #expect(stage.evaluate(name: "日本02", config: include).isAccepted)

        let rejected = stage.evaluate(name: "新加坡01", config: include)
        #expect(!rejected.isAccepted)
        #expect(rejected.reason == "notIncluded")
    }

    @Test("过滤：普通模式不区分大小写子串匹配")
    func filterCaseInsensitiveSubstring() {
        let filter = FilterConfig(
            includeKeywords: ["expire"],
            excludeKeywords: [],
            useRegex: false
        )
        let decision = FilterStage().evaluate(
            name: "US EXPIRE 01",
            config: filter
        )
        #expect(decision.isAccepted)
        #expect(decision.matchedKeyword == "expire")
    }

    @Test("过滤：正则模式与非法正则警告不崩溃")
    func filterRegexAndInvalidPattern() {
        let stage = FilterStage()
        let regexFilter = FilterConfig(
            includeKeywords: [#"^(香港|日本)\d+$"#],
            excludeKeywords: [#"到期|过期"#],
            useRegex: true
        )
        #expect(stage.evaluate(name: "香港01", config: regexFilter).isAccepted)

        let excluded = stage.evaluate(name: "日本02 到期", config: regexFilter)
        #expect(!excluded.isAccepted)
        #expect(excluded.reason == "excludedKeyword")

        let invalid = FilterConfig(
            includeKeywords: ["["],
            excludeKeywords: ["("],
            useRegex: true
        )
        let decision = stage.evaluate(name: "香港01", config: invalid)
        #expect(decision.isAccepted)
        #expect(decision.warnings.count == 2)
        #expect(decision.warnings.allSatisfy { $0.contains("正则无效") })
    }

    @Test("过滤：批量统计公告词并过滤垃圾节点")
    func filterBatchAnnouncementKeywords() {
        let source = makeSource(filter: .default)
        let nodes = [
            makeNode(name: "剩余流量", sourceID: source.id),
            makeNode(name: "套餐到期", sourceID: source.id),
            makeNode(name: "公告", sourceID: source.id),
            makeNode(name: "香港01", sourceID: source.id),
        ]

        let result = FilterStage().filter(nodes: nodes, source: source)
        #expect(result.keptNodes.map(\.originalName) == ["香港01"])
        #expect(result.filteredNodes.count == 3)
        #expect(result.filteredNodes.allSatisfy { $0.reason == "excludedKeyword" })
        #expect(
            result.filteredNodes
                .compactMap(\.matchedKeyword)
                .contains("剩余流量")
        )
    }

    // MARK: - EmojiProcessor

    @Test("Emoji：国旗、ZWJ、变体选择符与组合 Emoji 剥离")
    func emojiStripping() {
        let processor = EmojiProcessor()

        let flag = processor.stripLeadingEmojis("🇯🇵 日本02｜高级专线")
        #expect(flag.leadingEmoji == "🇯🇵")
        #expect(flag.strippedText == "日本02｜高级专线")

        let family = processor.stripLeadingEmojis("👨‍👩‍👧‍👦 家庭01")
        #expect(family.leadingEmoji == "👨‍👩‍👧‍👦")
        #expect(family.strippedText == "家庭01")

        let heart = processor.stripLeadingEmojis("❤️ 美国01")
        #expect(heart.leadingEmoji == "❤️")
        #expect(heart.strippedText == "美国01")

        let sun = processor.stripLeadingEmojis("☀️ 太阳01")
        #expect(sun.leadingEmoji == "☀️")
        #expect(sun.strippedText == "太阳01")

        let thumb = processor.stripLeadingEmojis("👍🏽 测试01")
        #expect(thumb.leadingEmoji == "👍🏽")
        #expect(thumb.strippedText == "测试01")

        let keycap = processor.stripLeadingEmojis("1️⃣ 节点01")
        #expect(keycap.leadingEmoji == "1️⃣")
        #expect(keycap.strippedText == "节点01")

        let multiple = processor.stripLeadingEmojis("🇭🇰🔥  香港01")
        #expect(multiple.leadingEmoji == "🇭🇰🔥")
        #expect(multiple.strippedText == "香港01")

        let onlyEmoji = processor.stripLeadingEmojis("🇯🇵")
        #expect(onlyEmoji.leadingEmoji == "🇯🇵")
        #expect(onlyEmoji.strippedText == "🇯🇵")

        let plain = processor.stripLeadingEmojis("日本02")
        #expect(plain.leadingEmoji == nil)
        #expect(plain.strippedText == "日本02")

        let symbol = processor.stripLeadingEmojis("© 2024")
        #expect(symbol.leadingEmoji == nil)
        #expect(symbol.strippedText == "© 2024")
    }

    @Test("Emoji：国家识别与英文短代码词边界")
    func countryDetection() {
        let processor = EmojiProcessor()
        let rules = CountryRule.builtInPresets

        #expect(processor.detectCountry(in: "香港02", rules: rules)?.code == "HK")
        #expect(processor.detectCountry(in: "日本02｜高级专线", rules: rules)?.code == "JP")
        #expect(processor.detectCountry(in: "台湾01", rules: rules)?.code == "TW")
        #expect(processor.detectCountry(in: "新加坡01", rules: rules)?.code == "SG")
        #expect(processor.detectCountry(in: "美国01", rules: rules)?.code == "US")
        #expect(processor.detectCountry(in: "Germany 01", rules: rules)?.code == "DE")
        #expect(processor.detectCountry(in: "HK01", rules: rules)?.code == "HK")
        #expect(processor.detectCountry(in: "HKG01", rules: rules)?.code == "HK")
        #expect(processor.detectCountry(in: "hk01", rules: rules)?.code == "HK")
        #expect(processor.detectCountry(in: "US Node", rules: rules)?.code == "US")
        #expect(processor.detectCountry(in: "Russia 01", rules: rules)?.code == "RU")
        #expect(processor.detectCountry(in: "India 01", rules: rules)?.code == "IN")
        #expect(processor.detectCountry(in: "MY01", rules: rules)?.code == "MY")
        #expect(processor.detectCountry(in: "IN01", rules: rules)?.code == "IN")
        #expect(processor.detectCountry(in: "DE01", rules: rules)?.code == "DE")

        #expect(processor.detectCountry(in: "My Node", rules: rules) == nil)
        #expect(processor.detectCountry(in: "my node", rules: rules) == nil)
        #expect(processor.detectCountry(in: "us node", rules: rules) == nil)
        #expect(processor.detectCountry(in: "in the cloud", rules: rules) == nil)
        #expect(processor.detectCountry(in: "business", rules: rules) == nil)

        let customRules = [
            CountryRule(code: "HK", name: "香港", emoji: "🇭🇰", keywords: ["港"]),
            CountryRule(code: "JP", name: "日本", emoji: "🇯🇵", keywords: ["日"]),
        ]
        #expect(processor.detectCountry(in: "港01", rules: customRules)?.code == "HK")
        #expect(processor.detectCountry(in: "日01", rules: customRules)?.code == "JP")
    }

    @Test("Emoji：国家 Emoji 优先、旗帜回退与关闭开关")
    func composeCountryEmoji() {
        let processor = EmojiProcessor()
        let rules = CountryRule.builtInPresets

        #expect(
            processor.composeName(
                cleanName: "日本02",
                originalLeadingEmoji: "🇭🇰",
                showCountryEmoji: true,
                countryRules: rules
            ) == "🇯🇵 日本02"
        )
        #expect(
            processor.composeName(
                cleanName: "Node01",
                originalLeadingEmoji: "🇭🇰",
                showCountryEmoji: true,
                countryRules: rules
            ) == "🇭🇰 Node01"
        )
        #expect(
            processor.composeName(
                cleanName: "日本02",
                originalLeadingEmoji: "🇯🇵",
                showCountryEmoji: false,
                countryRules: rules
            ) == "日本02"
        )
        #expect(
            processor.composeName(
                cleanName: "Node01",
                originalLeadingEmoji: "not-emoji",
                showCountryEmoji: true,
                countryRules: rules
            ) == "Node01"
        )
    }

    // MARK: - RenameStage

    @Test("重命名：用户原题示例 showCountryEmoji 开/关")
    func renameUserExample() {
        let stage = RenameStage()
        let rules = CountryRule.builtInPresets

        let sourceWithEmoji = makeSource(
            groupName: "小众",
            showCountryEmoji: true,
            renameRules: [.userExample]
        )
        let previewWithEmoji = stage.previewRename(
            sampleName: "🇯🇵 日本02｜高级专线",
            source: sourceWithEmoji,
            index: 1,
            countryRules: rules
        )
        #expect(previewWithEmoji.leadingEmoji == "🇯🇵")
        #expect(previewWithEmoji.afterEmojiRemoval == "日本02｜高级专线")
        #expect(previewWithEmoji.afterRename == "日本02[小众]")
        #expect(previewWithEmoji.finalName == "🇯🇵 日本02[小众]")

        let sourceWithoutEmoji = makeSource(
            groupName: "小众",
            showCountryEmoji: false,
            renameRules: [.userExample]
        )
        let previewWithoutEmoji = stage.previewRename(
            sampleName: "🇯🇵 日本02｜高级专线",
            source: sourceWithoutEmoji,
            index: 1,
            countryRules: rules
        )
        #expect(previewWithoutEmoji.finalName == "日本02[小众]")
    }

    @Test("重命名：占位符、捕获组与特殊字符安全转义")
    func renamePlaceholdersAndEscaping() {
        let stage = RenameStage()
        let rule = RenameRule(
            pattern: #"^(.+)$"#,
            replacement: "{groupName}-{protocol}-{index}-{index2}-$1-$0"
        )
        let outcome = stage.rename(
            name: "节点",
            rules: [rule],
            groupName: "组",
            protocolName: "vless",
            index: 7
        )
        #expect(outcome.name == "组-vless-7-07-节点-节点")
        #expect(outcome.appliedRuleIDs == [rule.id])

        let specialRule = RenameRule(
            pattern: #"^(.+)$"#,
            replacement: "$1[{groupName}]"
        )
        let specialOutcome = stage.rename(
            name: "节点",
            rules: [specialRule],
            groupName: "A$1B\\C",
            protocolName: "ss",
            index: 1
        )
        #expect(specialOutcome.name == "节点[A$1B\\C]")
    }

    @Test("重命名：顺序执行、禁用规则、空结果回退与非法正则")
    func renameChainAndFallback() {
        let stage = RenameStage()
        let first = RenameRule(pattern: #"^A"#, replacement: "B")
        let disabled = RenameRule(
            pattern: #"^B"#,
            replacement: "X",
            isEnabled: false
        )
        let second = RenameRule(pattern: #"B$"#, replacement: "C")

        let outcome = stage.rename(
            name: "A",
            rules: [first, disabled, second],
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(outcome.name == "C")
        #expect(outcome.appliedRuleIDs == [first.id, second.id])

        let emptyRule = RenameRule(pattern: #"^.+$"#, replacement: "")
        let fallback = stage.rename(
            name: "香港01",
            rules: [emptyRule],
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(fallback.name == "香港01")
        #expect(fallback.warnings.contains { $0.contains("结果为空") })

        let invalid = RenameRule(pattern: "[", replacement: "X")
        let invalidOutcome = stage.rename(
            name: "香港01",
            rules: [invalid],
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(invalidOutcome.name == "香港01")
        #expect(invalidOutcome.warnings.contains { $0.contains("正则无效") })
        #expect(invalidOutcome.appliedRuleIDs.isEmpty)
    }

    // MARK: - SortStage

    @Test("排序：国家优先、默认顺序与未识别地区最后")
    func sortCountryPriority() {
        let nodes = [
            makeNode(name: "未知节点", sourceID: sourceAID, sourceOrder: 0),
            makeNode(name: "德国01", sourceID: sourceAID, sourceOrder: 1),
            makeNode(name: "美国01", sourceID: sourceAID, sourceOrder: 2),
            makeNode(name: "日本01", sourceID: sourceAID, sourceOrder: 3),
            makeNode(name: "香港01", sourceID: sourceAID, sourceOrder: 4),
            makeNode(name: "台湾01", sourceID: sourceAID, sourceOrder: 5),
        ]

        let sorted = SortStage().sort(
            nodes,
            config: SortConfig(
                primaryMode: .countryPriority,
                secondaryMode: .sourceOrder
            ),
            subscriptionOrder: [sourceAID: 0],
            countryRules: CountryRule.builtInPresets
        )
        #expect(
            sorted.map(\.originalName)
                == ["香港01", "台湾01", "日本01", "美国01", "德国01", "未知节点"]
        )
    }

    @Test("排序：分组顺序与自然名称次排序")
    func sortGroupOrder() {
        let nodes = [
            makeNode(name: "B组A节点", sourceID: sourceBID, sourceOrder: 0),
            makeNode(name: "A组Z节点", sourceID: sourceAID, sourceOrder: 0),
            makeNode(name: "B组B节点", sourceID: sourceBID, sourceOrder: 1),
        ]
        let sorted = SortStage().sort(
            nodes,
            config: SortConfig(
                primaryMode: .groupOrder,
                secondaryMode: .nameNatural
            ),
            subscriptionOrder: [sourceAID: 0, sourceBID: 1]
        )
        #expect(
            sorted.map(\.originalName)
                == ["A组Z节点", "B组A节点", "B组B节点"]
        )
    }

    @Test("排序：自然数字序忽略开头 Emoji（香港02 < 香港10）")
    func sortNameNatural() {
        let nodes = [
            makeNode(name: "🇭🇰 香港10", sourceID: sourceAID, sourceOrder: 0),
            makeNode(name: "🇭🇰 香港02", sourceID: sourceAID, sourceOrder: 1),
            makeNode(name: "🇭🇰 香港1", sourceID: sourceAID, sourceOrder: 2),
        ]
        let sorted = SortStage().sort(
            nodes,
            config: SortConfig(
                primaryMode: .nameNatural,
                secondaryMode: .sourceOrder
            ),
            subscriptionOrder: [sourceAID: 0]
        )
        #expect(
            sorted.map(\.originalName)
                == ["🇭🇰 香港1", "🇭🇰 香港02", "🇭🇰 香港10"]
        )
        let names = sorted.map(\.originalName)
        #expect(names.firstIndex(of: "🇭🇰 香港02")! < names.firstIndex(of: "🇭🇰 香港10")!)
    }

    @Test("排序：同国家按源顺序，支持识别结果覆盖")
    func sortSourceOrderAndCountryOverride() {
        let first = makeNode(name: "节点A", sourceID: sourceAID, sourceOrder: 2)
        let second = makeNode(name: "节点B", sourceID: sourceAID, sourceOrder: 0)
        let third = makeNode(name: "节点C", sourceID: sourceAID, sourceOrder: 1)

        let sorted = SortStage().sort(
            [first, second],
            config: SortConfig(
                primaryMode: .countryPriority,
                secondaryMode: .sourceOrder
            ),
            subscriptionOrder: [sourceAID: 0],
            countryCodeByNodeID: [first.id: "JP", second.id: "HK"]
        )
        #expect(sorted.map(\.id) == [second.id, first.id])

        let sameCountry = SortStage().sort(
            [first, second, third],
            config: SortConfig(
                primaryMode: .countryPriority,
                secondaryMode: .sourceOrder
            ),
            subscriptionOrder: [sourceAID: 0],
            countryCodeByNodeID: [
                first.id: "HK",
                second.id: "HK",
                third.id: "HK",
            ]
        )
        #expect(sameCountry.map(\.id) == [second.id, third.id, first.id])
    }

    @Test("排序：主次键相同时按订阅顺序与源顺序稳定兜底")
    func sortStableFallback() {
        let nodeB = makeNode(name: "同名节点", sourceID: sourceBID, sourceOrder: 0)
        let nodeA = makeNode(name: "同名节点", sourceID: sourceAID, sourceOrder: 0)

        let sorted = SortStage().sort(
            [nodeB, nodeA],
            config: SortConfig(
                primaryMode: .nameNatural,
                secondaryMode: .nameNatural
            ),
            subscriptionOrder: [sourceAID: 0, sourceBID: 1]
        )
        #expect(sorted.map(\.sourceID) == [sourceAID, sourceBID])
    }

    // MARK: - NameSanitizer

    @Test("名称净化：NFC、控制字符、非法分隔符与注释触发")
    func sanitizerCleansNames() {
        let sanitizer = NameSanitizer()
        #expect(sanitizer.sanitize("e\u{0301}") == "é")
        #expect(sanitizer.sanitize("  香港\n\t01   ") == "香港 01")
        #expect(sanitizer.sanitize("香港=01,测试") == "香港-01-测试")
        #expect(sanitizer.sanitize("#香港") == "香港")
        #expect(sanitizer.sanitize(";香港") == "香港")
        #expect(sanitizer.sanitize("// 香港") == "香港")
        #expect(sanitizer.sanitize("// # 香港") == "香港")
        #expect(sanitizer.sanitize("香港 # 注释") == "香港 注释")
        #expect(sanitizer.sanitize("香港 ; 注释") == "香港 注释")
        #expect(sanitizer.sanitize("香港 // 注释") == "香港 注释")
        #expect(sanitizer.sanitize("香\"港\"") == "香港")
        #expect(sanitizer.sanitize("###") == "未命名节点")
        #expect(sanitizer.sanitize("  A=B,C # D  ") == "A-B-C D")

        let cleaned = sanitizer.sanitize("香港 # 注释 // 更多")
        #expect(!cleaned.contains(" #"))
        #expect(!cleaned.contains(" //"))
    }

    @Test("名称净化：全局去重与 Surge 保留策略名规避")
    func sanitizerGlobalDeduplication() {
        let sanitizer = NameSanitizer()
        #expect(
            sanitizer.sanitizeAll(["香港01", "香港01", "香港01"])
                == ["香港01", "香港01 2", "香港01 3"]
        )
        #expect(
            sanitizer.sanitizeAll(["DIRECT", "DIRECT", "Node", "Node"])
                == ["DIRECT 2", "DIRECT 3", "Node", "Node 2"]
        )

        for reserved in ["REJECT", "REJECT-TINYGIF", "REJECT-DROP", "COMPATIBLE"] {
            var usedNames = Set<String>()
            let result = sanitizer.sanitizeUnique(
                reserved,
                usedNames: &usedNames
            )
            #expect(result == "\(reserved) 2")
        }

        var usedNames = Set<String>()
        #expect(
            sanitizer.sanitizeUnique("direct", usedNames: &usedNames)
                == "direct 2"
        )
    }

    // MARK: - Surge6Renderer

    @Test("渲染：头部时间戳开关与 [Proxy] 首行")
    func renderHeader() {
        let node = makeNode(name: "香港01", cipher: "aes-128-gcm")

        let plain = Surge6Renderer().render(
            nodes: [node],
            includeHeaderTimestamp: false,
            generatedAt: testTimestamp()
        )
        #expect(plain.content.hasPrefix("[Proxy]\n"))
        #expect(plain.content.contains("香港01 = ss, 192.0.2.1, 443"))

        let withHeader = Surge6Renderer().render(
            nodes: [node],
            includeHeaderTimestamp: true,
            generatedAt: testTimestamp()
        )
        let lines = withHeader.content
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        #expect(lines[0].hasPrefix("# Generated by Plane2Surge at "))
        #expect(lines[1] == "[Proxy]")
    }

    @Test("渲染：Shadowsocks 完整参数与 Shadow TLS")
    func renderShadowsocks() {
        var node = makeNode(
            name: "SS节点",
            protocolType: .ss,
            host: "192.0.2.1",
            port: 8388,
            password: "ss-pass",
            cipher: "chacha20-ietf-poly1305"
        )
        node.obfs = "http"
        node.obfsHost = "obfs.example.com"
        node.obfsURI = "/probe"
        node.udpRelay = true
        node.tfo = true
        node.shadowTLSPassword = "stls-pass"
        node.shadowTLSVersion = 3
        node.shadowTLSSNI = "stls.example.com"
        node.ipVersion = "prefer-v4"

        let result = renderLine(node)
        let line = firstNodeLine(result)
        #expect(
            line.hasPrefix(
                "SS节点 = ss, 192.0.2.1, 8388, encrypt-method=chacha20-ietf-poly1305"
            )
        )
        #expect(line.contains("password=ss-pass"))
        #expect(line.contains("obfs=http"))
        #expect(line.contains("obfs-host=obfs.example.com"))
        #expect(line.contains("obfs-uri=/probe"))
        #expect(line.contains("shadow-tls-password=stls-pass"))
        #expect(line.contains("shadow-tls-version=3"))
        #expect(line.contains("shadow-tls-sni=stls.example.com"))
        #expect(line.contains("udp-relay=true"))
        #expect(line.contains("tfo=true"))
        #expect(line.contains("ip-version=prefer-v4"))
        #expect(result.renderedNodeCount == 1)
    }

    @Test("渲染：Hysteria 2 参数与 salamander/gecko")
    func renderHysteria2() {
        var node = makeNode(
            name: "HY2节点",
            protocolType: .hysteria2,
            host: "192.0.2.2",
            password: "hy2-pass"
        )
        node.obfs = "salamander"
        node.obfsPassword = "obfs-pass"
        node.downloadBandwidthMbps = 100
        node.portHopping = "20000-30000"
        node.portHoppingInterval = 30
        node.udpRelay = true
        node.tfo = true
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "hy2.example.com",
            skipCertVerify: true,
            alpn: ["h3"]
        )
        node.ipVersion = "prefer-v6"

        let line = firstNodeLine(renderLine(node))
        #expect(line.hasPrefix("HY2节点 = hysteria2, 192.0.2.2, 443"))
        #expect(line.contains("password=hy2-pass"))
        #expect(line.contains("sni=hy2.example.com"))
        #expect(line.contains("alpn=h3"))
        #expect(line.contains("download-bandwidth=100"))
        #expect(line.contains("port-hopping=20000-30000"))
        #expect(line.contains("port-hopping-interval=30"))
        #expect(line.contains("salamander-password=obfs-pass"))
        #expect(line.contains("skip-cert-verify=true"))
        #expect(line.contains("tfo=true"))
        #expect(line.contains("udp-relay=true"))
        #expect(line.contains("ip-version=prefer-v6"))
        #expect(!line.contains("tls=true"))

        var geckoNode = node
        geckoNode.obfs = "gecko"
        let geckoLine = firstNodeLine(renderLine(geckoNode))
        #expect(geckoLine.contains("gecko-password=obfs-pass"))
        #expect(!geckoLine.contains("salamander-password"))
    }

    @Test("渲染：VMess 参数、加密方式与 client-fingerprint 兼容映射")
    func renderVMess() {
        var node = makeNode(
            name: "VMess节点",
            protocolType: .vmess,
            host: "192.0.2.3",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001",
            cipher: "chacha20-poly1305"
        )
        node.vmessAEAD = true
        node.udpRelay = true
        node.tfo = true
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "vmess.example.com",
            skipCertVerify: true,
            clientFingerprint: "chrome"
        )
        node.transport = ProxyTransport(
            type: .ws,
            host: "cdn.example.com",
            path: "/ws",
            headers: ["X-Token": "abc"]
        )
        node.ipVersion = "prefer-v4"

        let line = firstNodeLine(renderLine(node))
        #expect(
            line.hasPrefix(
                "VMess节点 = vmess, 192.0.2.3, 443, username=00000000-0000-4000-8000-000000000001"
            )
        )
        #expect(line.contains("encrypt-method=chacha20-ietf-poly1305"))
        #expect(line.contains("vmess-aead=true"))
        #expect(line.contains("tls=true"))
        #expect(line.contains("ws=true"))
        #expect(line.contains("ws-path=/ws"))
        #expect(line.contains("ws-headers=Host:cdn.example.com|X-Token:abc"))
        #expect(line.contains("sni=vmess.example.com"))
        #expect(line.contains("skip-cert-verify=true"))
        #expect(line.contains("client-fingerprint=chromium-155"))
        #expect(line.contains("tfo=true"))
        #expect(line.contains("udp-relay=true"))
        #expect(line.contains("ip-version=prefer-v4"))
        #expect(!line.contains("ws-http-upgrade"))

        node.transport = ProxyTransport(
            type: .httpUpgrade,
            host: "cdn.example.com",
            path: "/up"
        )
        let upgradeLine = firstNodeLine(renderLine(node))
        #expect(upgradeLine.contains("ws=true"))
        #expect(upgradeLine.contains("ws-http-upgrade=true"))
        #expect(upgradeLine.contains("ws-path=/up"))
    }

    @Test("渲染：Trojan 不输出冗余 tls=true 并支持 WS/HTTPUpgrade")
    func renderTrojan() {
        var node = makeNode(
            name: "Trojan节点",
            protocolType: .trojan,
            host: "192.0.2.4",
            password: "trojan-pass"
        )
        node.udpRelay = true
        node.tfo = true
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "trojan.example.com",
            skipCertVerify: false
        )
        node.transport = ProxyTransport(
            type: .httpUpgrade,
            host: "cdn.example.com",
            path: "/trojan",
            headers: ["X-Test": "1"]
        )
        node.ipVersion = "prefer-v6"

        let line = firstNodeLine(renderLine(node))
        #expect(line.hasPrefix("Trojan节点 = trojan, 192.0.2.4, 443"))
        #expect(line.contains("password=trojan-pass"))
        #expect(line.contains("sni=trojan.example.com"))
        #expect(line.contains("skip-cert-verify=false"))
        #expect(line.contains("ws=true"))
        #expect(line.contains("ws-http-upgrade=true"))
        #expect(line.contains("ws-path=/trojan"))
        #expect(line.contains("ws-headers=Host:cdn.example.com|X-Test:1"))
        #expect(line.contains("tfo=true"))
        #expect(line.contains("udp-relay=true"))
        #expect(line.contains("ip-version=prefer-v6"))
        #expect(!line.contains("tls=true"))
    }

    @Test("渲染：VLESS REALITY + Vision 不输出 tls/skip-cert-verify")
    func renderVLESSReality() {
        let realityKey = String(repeating: "A", count: 43)
        var node = makeNode(
            name: "VLESS节点",
            protocolType: .vless,
            host: "192.0.2.5",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        node.flow = "xtls-rprx-vision"
        node.udpRelay = true
        node.tfo = true
        node.ipVersion = "ipv6-prefer"
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "www.example.com",
            skipCertVerify: false,
            clientFingerprint: "chrome",
            realityPublicKey: realityKey,
            realityShortID: "0123456789abcdef"
        )

        let line = firstNodeLine(renderLine(node))
        #expect(
            line.hasPrefix(
                "VLESS节点 = vless, 192.0.2.5, 443, username=00000000-0000-4000-8000-000000000001"
            )
        )
        #expect(line.contains("flow=xtls-rprx-vision"))
        #expect(line.contains("reality-public-key=\(realityKey)"))
        #expect(line.contains("reality-short-id=0123456789abcdef"))
        #expect(line.contains("sni=www.example.com"))
        #expect(line.contains("client-fingerprint=chromium-155"))
        #expect(line.contains("udp-relay=true"))
        #expect(line.contains("tfo=true"))
        #expect(line.contains("ip-version=prefer-v6"))
        #expect(!line.contains("tls=true"))
        #expect(!line.contains("skip-cert-verify"))
    }

    @Test("渲染：VLESS TLS 与 ws/grpc/xhttp 传输")
    func renderVLESSTransports() {
        var node = makeNode(
            name: "VLESS-TLS",
            protocolType: .vless,
            host: "192.0.2.6",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "vless.example.com",
            skipCertVerify: true
        )

        let tlsLine = firstNodeLine(renderLine(node))
        #expect(tlsLine.contains("tls=true"))
        #expect(tlsLine.contains("sni=vless.example.com"))
        #expect(tlsLine.contains("skip-cert-verify=true"))

        node.transport = ProxyTransport(type: .grpc, serviceName: "mygrpc")
        let grpcLine = firstNodeLine(renderLine(node))
        #expect(grpcLine.contains("grpc=true"))
        #expect(grpcLine.contains("grpc-service-name=mygrpc"))

        node.transport = ProxyTransport(
            type: .xhttp,
            host: "xhttp.example.com",
            path: "/xhttp",
            mode: "auto"
        )
        let xhttpLine = firstNodeLine(renderLine(node))
        #expect(xhttpLine.contains("xhttp=true"))
        #expect(xhttpLine.contains("xhttp-path=/xhttp"))
        #expect(xhttpLine.contains("xhttp-host=xhttp.example.com"))
        #expect(xhttpLine.contains("xhttp-mode=auto"))
    }

    @Test("渲染：TUIC v5、AnyTLS、Snell、SOCKS5 与 HTTP(S)")
    func renderOtherProtocols() {
        var tuic = makeNode(
            name: "TUIC节点",
            protocolType: .tuicV5,
            host: "192.0.2.7",
            password: "tuic-pass",
            username: "00000000-0000-4000-8000-000000000002"
        )
        tuic.tls = ProxyTLSConfig(
            enabled: true,
            sni: "tuic.example.com",
            skipCertVerify: true,
            alpn: ["h3"]
        )
        let tuicLine = firstNodeLine(renderLine(tuic))
        #expect(tuicLine.hasPrefix("TUIC节点 = tuic-v5, 192.0.2.7, 443"))
        #expect(tuicLine.contains("uuid=00000000-0000-4000-8000-000000000002"))
        #expect(tuicLine.contains("password=tuic-pass"))
        #expect(tuicLine.contains("alpn=h3"))
        #expect(tuicLine.contains("sni=tuic.example.com"))
        #expect(tuicLine.contains("skip-cert-verify=true"))

        var anytls = makeNode(
            name: "AnyTLS节点",
            protocolType: .anytls,
            host: "192.0.2.8",
            password: "anytls-pass"
        )
        anytls.reuse = false
        anytls.tls = ProxyTLSConfig(
            enabled: true,
            sni: "anytls.example.com",
            skipCertVerify: false
        )
        let anytlsLine = firstNodeLine(renderLine(anytls))
        #expect(anytlsLine.hasPrefix("AnyTLS节点 = anytls, 192.0.2.8, 443"))
        #expect(anytlsLine.contains("reuse=false"))
        #expect(anytlsLine.contains("sni=anytls.example.com"))
        #expect(anytlsLine.contains("skip-cert-verify=false"))

        var snell = makeNode(
            name: "Snell节点",
            protocolType: .snell,
            host: "192.0.2.9",
            password: "snell-psk"
        )
        snell.snellVersion = 4
        snell.snellMode = "http"
        snell.obfsHost = "snell.example.com"
        snell.reuse = true
        let snellLine = firstNodeLine(renderLine(snell))
        #expect(snellLine.hasPrefix("Snell节点 = snell, 192.0.2.9, 443"))
        #expect(snellLine.contains("psk=snell-psk"))
        #expect(snellLine.contains("version=4"))
        #expect(snellLine.contains("reuse=true"))
        #expect(snellLine.contains("obfs=http"))
        #expect(snellLine.contains("obfs-host=snell.example.com"))

        var socks = makeNode(
            name: "SOCKS节点",
            protocolType: .socks5,
            host: "192.0.2.10",
            password: "socks-pass",
            username: "user"
        )
        socks.udpRelay = true
        let socksLine = firstNodeLine(renderLine(socks))
        #expect(socksLine.hasPrefix("SOCKS节点 = socks5, 192.0.2.10, 443"))
        #expect(socksLine.contains("username=user"))
        #expect(socksLine.contains("password=socks-pass"))
        #expect(socksLine.contains("udp-relay=true"))
        #expect(!socksLine.contains("sni="))

        var https = makeNode(
            name: "HTTPS节点",
            protocolType: .https,
            host: "192.0.2.11",
            password: "https-pass",
            username: "user"
        )
        https.tls = ProxyTLSConfig(
            enabled: true,
            sni: "https.example.com",
            skipCertVerify: true
        )
        let httpsLine = firstNodeLine(renderLine(https))
        #expect(httpsLine.hasPrefix("HTTPS节点 = https, 192.0.2.11, 443"))
        #expect(httpsLine.contains("sni=https.example.com"))
        #expect(httpsLine.contains("skip-cert-verify=true"))
    }

    @Test("渲染：含逗号、引号、反斜杠、空白与注释触发符的参数自动引用转义")
    func renderParameterQuoting() {
        var node = makeNode(
            name: "引用节点",
            protocolType: .ss,
            host: "192.0.2.1",
            password: "a,b\"c\\d #e",
            cipher: "aes-128-gcm"
        )
        let line = firstNodeLine(renderLine(node))
        #expect(line.contains(#"password="a,b\"c\\d #e""#))

        var alpnNode = makeNode(
            name: "ALPN节点",
            protocolType: .hysteria2,
            host: "192.0.2.2",
            password: "pass"
        )
        alpnNode.tls = ProxyTLSConfig(
            enabled: true,
            sni: "example.com",
            alpn: ["h3", "h2"]
        )
        let alpnLine = firstNodeLine(renderLine(alpnNode))
        #expect(alpnLine.contains(#"alpn="h3,h2""#))

        node = makeNode(
            name: "空值节点",
            protocolType: .ss,
            host: "192.0.2.1",
            password: "pass",
            cipher: "aes-128-gcm"
        )
        #expect(renderLine(node).renderedNodeCount == 1)
    }

    @Test("渲染：不支持协议、传输与插件不进入 [Proxy] 并记录跳过")
    func renderSkipsUnsupportedNodes() {
        var unsupported = makeNode(
            name: "不支持协议",
            protocolType: .unsupported,
            host: "192.0.2.1",
            password: nil
        )
        unsupported.unsupportedReason = "不支持的协议: ssr"

        var vmessGRPC = makeNode(
            name: "VMess-gRPC",
            protocolType: .vmess,
            host: "192.0.2.3",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        vmessGRPC.transport = ProxyTransport(type: .grpc, serviceName: "svc")

        var hy2WS = makeNode(
            name: "HY2-WS",
            protocolType: .hysteria2,
            host: "192.0.2.2",
            password: "pass"
        )
        hy2WS.transport = ProxyTransport(type: .ws)

        let result = Surge6Renderer().render(
            nodes: [unsupported, vmessGRPC, hy2WS]
        )
        #expect(result.renderedNodeCount == 0)
        #expect(result.skippedNodes.count == 3)
        #expect(result.content == "[Proxy]\n")
        #expect(
            result.skippedNodes.map(\.reason).contains("unsupportedProtocol")
        )
        #expect(
            result.skippedNodes.map(\.reason).contains("unsupportedTransport")
        )
        #expect(result.warnings.count >= 3)
    }

    @Test("渲染：VLESS 非法组合被跳过")
    func renderVLESSInvalidCombinations() {
        let realityKey = String(repeating: "A", count: 43)
        var visionWS = makeNode(
            name: "Vision-WS",
            protocolType: .vless,
            host: "192.0.2.5",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        visionWS.flow = "xtls-rprx-vision"
        visionWS.tls = ProxyTLSConfig(
            enabled: true,
            sni: "example.com",
            realityPublicKey: realityKey
        )
        visionWS.transport = ProxyTransport(type: .ws, path: "/ws")
        let visionResult = renderLine(visionWS)
        #expect(visionResult.renderedNodeCount == 0)
        #expect(visionResult.skippedNodes.first?.reason == "incompatibleFlow")

        var grpcNoTLS = makeNode(
            name: "gRPC-NoTLS",
            protocolType: .vless,
            host: "192.0.2.5",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        grpcNoTLS.transport = ProxyTransport(type: .grpc, serviceName: "svc")
        let grpcResult = renderLine(grpcNoTLS)
        #expect(grpcResult.renderedNodeCount == 0)
        #expect(
            grpcResult.skippedNodes.first?.reason == "incompatibleTransport"
        )

        var shortIDOnly = makeNode(
            name: "ShortID-Only",
            protocolType: .vless,
            host: "192.0.2.5",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        shortIDOnly.tls = ProxyTLSConfig(enabled: true, realityShortID: "0123")
        let shortResult = renderLine(shortIDOnly)
        #expect(shortResult.renderedNodeCount == 0)
        #expect(shortResult.skippedNodes.first?.reason == "invalidReality")
    }

    @Test("渲染：忽略 packet-encoding 与 REALITY 诊断标记")
    func renderIgnoresUnknownDiagnosticFields() {
        var node = makeNode(
            name: "诊断节点",
            protocolType: .vless,
            host: "192.0.2.5",
            password: nil,
            username: "00000000-0000-4000-8000-000000000001"
        )
        node.packetEncoding = "xudp"
        node.realitySupportX25519MLKEM768 = true
        node.tls = ProxyTLSConfig(
            enabled: true,
            sni: "example.com",
            realityPublicKey: String(repeating: "A", count: 43),
            realityShortID: "0123"
        )
        let line = firstNodeLine(renderLine(node))
        #expect(!line.contains("packet-encoding"))
        #expect(!line.contains("mlkem"))
        #expect(!line.lowercased().contains("support-x25519"))
    }

    @Test("渲染：节点名净化与全局去重")
    func renderSanitizesAndDeduplicatesNames() {
        let nodes = [
            makeNode(name: "香港=01,测试", cipher: "aes-128-gcm"),
            makeNode(name: "香港=01,测试", cipher: "aes-128-gcm"),
            makeNode(name: "DIRECT", cipher: "aes-128-gcm"),
            makeNode(name: "# // 注释", cipher: "aes-128-gcm"),
        ]
        let result = Surge6Renderer().render(nodes: nodes)
        let lines = result.content
            .split(separator: "\n")
            .map(String.init)
        #expect(lines.count == 5)
        #expect(lines[1].hasPrefix("香港-01-测试 = "))
        #expect(lines[2].hasPrefix("香港-01-测试 2 = "))
        #expect(lines[3].hasPrefix("DIRECT 2 = "))
        #expect(lines[4].hasPrefix("注释 = "))
    }

    // MARK: - TransformPipeline

    @Test("管线：多订阅过滤、重命名、Emoji、排序、净化去重与统计")
    func pipelineEndToEnd() {
        let sourceA = makeSource(
            id: sourceAID,
            groupName: "小众",
            showCountryEmoji: true,
            renameRules: [.userExample],
            filter: FilterConfig(
                includeKeywords: [],
                excludeKeywords: ["剩余流量"],
                useRegex: false
            )
        )
        let sourceB = makeSource(
            id: sourceBID,
            groupName: "备用",
            showCountryEmoji: false,
            renameRules: [.userExample],
            filter: FilterConfig(
                includeKeywords: [],
                excludeKeywords: [],
                useRegex: false
            )
        )
        let config = AppConfig(
            subscriptions: [sourceA, sourceB],
            sortConfig: SortConfig(
                primaryMode: .countryPriority,
                secondaryMode: .groupOrder
            ),
            outputFilePath: "/tmp/plane2surge-test-node.dconf",
            includeHeaderTimestamp: false
        )

        let rawA = """
            hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#🇯🇵 日本02｜高级专线
            hysteria2://pass@192.0.2.3:443/?insecure=1&sni=hy2.example.com#剩余流量
            hysteria2://pass@192.0.2.4:443/?insecure=1&sni=hy2.example.com#🇭🇰 香港01
            """
        let rawB = """
            hysteria2://pass@192.0.2.5:443/?insecure=1&sni=hy2.example.com#🇯🇵 日本02｜高级专线
            trojan://pass@192.0.2.6:443?allowInsecure=0&peer=t.example.com&sni=t.example.com&type=tcp#香港01
            hysteria2://pass@192.0.2.7:443/?insecure=1&sni=hy2.example.com#🇯🇵 日本02｜高级专线
            """

        let report = TransformPipeline().run(
            rawInputs: [(sourceA, rawA), (sourceB, rawB)],
            config: config,
            generatedAt: testTimestamp()
        )

        #expect(report.sourceNodeCount == 6)
        #expect(report.filteredNodeCount == 1)
        #expect(report.generatedNodeCount == 5)
        #expect(report.skippedNodeCount == 0)
        #expect(report.content.hasPrefix("[Proxy]\n"))
        #expect(report.fetchSummaries.count == 2)
        #expect(report.fetchSummaries[0].rawNodeCount == 3)
        #expect(report.fetchSummaries[0].filteredNodeCount == 1)
        #expect(report.fetchSummaries[0].acceptedNodeCount == 2)
        #expect(report.fetchSummaries[1].rawNodeCount == 3)
        #expect(report.fetchSummaries[1].acceptedNodeCount == 3)
        #expect(report.transformTraces.count == 5)

        let finalNames = report.transformTraces.map(\.finalName)
        #expect(finalNames.contains("🇯🇵 日本02[小众]"))
        #expect(finalNames.contains("🇭🇰 香港01"))
        #expect(finalNames.contains("日本02[备用]"))
        #expect(finalNames.contains("日本02[备用] 2"))
        #expect(finalNames.contains("香港01"))

        let lines = report.content
            .split(separator: "\n")
            .map(String.init)
        let hkIndex = lines.firstIndex { $0.hasPrefix("🇭🇰 香港01 = ") } ?? -1
        let jpIndex = lines.firstIndex { $0.hasPrefix("🇯🇵 日本02[小众] = ") } ?? -1
        #expect(hkIndex > 0)
        #expect(jpIndex > hkIndex)

        let firstTrace = report.transformTraces.first {
            $0.finalName == "🇯🇵 日本02[小众]"
        }
        #expect(firstTrace?.originalName == "🇯🇵 日本02｜高级专线")
        #expect(firstTrace?.nameAfterEmojiRemoval == "日本02｜高级专线")
        #expect(firstTrace?.nameAfterRename == "日本02[小众]")
        #expect(firstTrace?.appliedRuleIDs == [RenameRule.userExample.id])
    }

    @Test("管线：不支持节点计入 skippedNodeCount 与 skippedItems")
    func pipelineSkipsUnsupportedNodes() {
        let source = makeSource(id: sourceAID, groupName: "测试")
        let config = AppConfig(subscriptions: [source])
        let raw = """
            ssr://YWJj#SSR节点
            hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#香港01
            """

        let report = TransformPipeline().run(
            rawInputs: [(source, raw)],
            config: config,
            generatedAt: testTimestamp()
        )
        #expect(report.sourceNodeCount == 2)
        #expect(report.generatedNodeCount == 1)
        #expect(report.skippedNodeCount == 1)
        #expect(
            report.skippedItems.contains {
                $0.stage == "render" && $0.reason == "unsupportedProtocol"
            }
        )
        #expect(report.fetchSummaries.first?.skippedNodeCount == 1)
        #expect(!report.content.contains("SSR节点"))
    }

    // MARK: - GenerationService

    @Test("GenerationService：原始输入离线生成不触发 CLI 校验")
    func generationServiceRawInputsWithoutValidation() async {
        let source = makeSource(
            id: sourceAID,
            groupName: "小众",
            showCountryEmoji: true,
            renameRules: [.userExample]
        )
        let config = AppConfig(
            subscriptions: [source],
            outputFilePath: "/tmp/plane2surge-offline.dconf"
        )
        let raw =
            "hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#🇯🇵 日本02｜高级专线"

        let report = await GenerationService().generateFromRawInputs(
            [(source, raw)],
            config: config,
            runCLIValidation: false
        )
        #expect(report.generatedNodeCount == 1)
        #expect(
            report.content.contains(
                "🇯🇵 日本02[小众] = hysteria2, 192.0.2.2, 443"
            )
        )
        #expect(report.validation?.status == .notRun)
    }

    @Test("GenerationService：并发拉取启用订阅并自动执行 CLI 校验")
    func generationServicePreview() async throws {
        let cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Plane2SurgeGenServiceTests-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: cacheDirectory,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            PipelineStubURLProtocol.reset()
        }

        PipelineStubURLProtocol.setHandler { _ in
            let body =
                "hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#香港01"
            return PipelineStubURLProtocol.Response(
                statusCode: 200,
                body: Data(body.utf8)
            )
        }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [PipelineStubURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)

        let enabled = makeSource(
            id: sourceAID,
            groupName: "启用组",
            url: "https://example.com/enabled"
        )
        let disabled = makeSource(
            id: sourceBID,
            groupName: "禁用组",
            url: "https://example.com/disabled",
            isEnabled: false
        )
        let config = AppConfig(
            subscriptions: [enabled, disabled],
            surgeCLIPath: AppConfig.defaultSurgeCLIPath
        )
        let service = GenerationService(
            fetcherConfiguration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: false
            ),
            session: session
        )

        let report = await service.generatePreview(
            config: config,
            allowCachedFallback: false
        )
        #expect(report.sourceNodeCount == 1)
        #expect(report.generatedNodeCount == 1)
        #expect(report.fetchSummaries.count == 1)
        #expect(report.fetchSummaries.first?.groupName == "启用组")
        #expect(report.content.contains("香港01 = hysteria2"))
        #expect(report.validation != nil)

        let cliAvailable = SurgeCLIRunner().isCLIAvailable(
            at: AppConfig.defaultSurgeCLIPath
        )
        if cliAvailable {
            #expect(report.validation?.status == .passed)
        } else {
            #expect(report.validation?.status == .failed)
        }
    }

    @Test("GenerationService：保存原子写入与可选重载")
    func generationServiceSaveAndReload() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Plane2SurgeSaveTests-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: root)
        }

        let backupDirectory = root.appendingPathComponent(
            "backups",
            isDirectory: true
        )
        let targetURL = root.appendingPathComponent("node.dconf")
        let scriptURL = root.appendingPathComponent("mock-surge-cli")
        try Data("#!/bin/sh\necho reload-ok\nexit 0\n".utf8)
            .write(to: scriptURL)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: scriptURL.path
        )

        let config = AppConfig(
            outputFilePath: targetURL.path,
            surgeCLIPath: scriptURL.path,
            maxBackupCount: 3
        )
        let service = GenerationService(
            profileWriter: ProfileWriter(backupDirectory: backupDirectory)
        )

        let first = try await service.saveAndReload(
            content: "[Proxy]\n",
            config: config,
            shouldReload: false
        )
        #expect(!first.didReload)
        #expect(first.backup == nil)
        #expect(first.reloadResult == nil)
        #expect(
            try String(contentsOf: targetURL, encoding: .utf8) == "[Proxy]\n"
        )

        let secondContent =
            "[Proxy]\nA = ss, 192.0.2.1, 443, encrypt-method=aes-128-gcm, password=x\n"
        let second = try await service.saveAndReload(
            content: secondContent,
            config: config,
            shouldReload: true
        )
        #expect(second.didReload)
        #expect(second.backup != nil)
        #expect(second.reloadResult?.status == .passed)
        #expect(
            second.reloadResult?.standardOutput.contains("reload-ok") == true
        )
        #expect(
            try String(contentsOf: targetURL, encoding: .utf8)
                .contains("A = ss")
        )
    }

    // MARK: - Real Surge CLI Validation

    @Test("Surge CLI：全协议脱敏合成配置通过 --check")
    func allProtocolSyntheticConfigPassesSurgeCLI() async {
        let runner = SurgeCLIRunner()
        let cliPath = AppConfig.defaultSurgeCLIPath
        guard runner.isCLIAvailable(at: cliPath) else {
            return
        }

        let realityKey = String(repeating: "A", count: 43)
        var nodes: [ProxyNode] = []

        var ss = makeNode(
            name: "香港01",
            protocolType: .ss,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.1",
            port: 8388,
            password: "ss-pass",
            cipher: "aes-128-gcm"
        )
        ss.obfs = "http"
        ss.obfsHost = "obfs.example.com"
        ss.udpRelay = true
        nodes.append(ss)

        var hy2 = makeNode(
            name: "日本01",
            protocolType: .hysteria2,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.2",
            port: 443,
            password: "hy2-pass"
        )
        hy2.tls = ProxyTLSConfig(
            enabled: true,
            sni: "hy2.example.com",
            skipCertVerify: true,
            alpn: ["h3"]
        )
        hy2.udpRelay = true
        nodes.append(hy2)

        var trojan = makeNode(
            name: "美国01",
            protocolType: .trojan,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.3",
            port: 443,
            password: "trojan-pass"
        )
        trojan.tls = ProxyTLSConfig(
            enabled: true,
            sni: "trojan.example.com",
            skipCertVerify: false
        )
        nodes.append(trojan)

        var vmess = makeNode(
            name: "新加坡01",
            protocolType: .vmess,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.4",
            port: 443,
            password: nil,
            username: "00000000-0000-4000-8000-000000000001",
            cipher: "aes-128-gcm"
        )
        vmess.vmessAEAD = true
        vmess.tls = ProxyTLSConfig(
            enabled: true,
            sni: "vmess.example.com",
            skipCertVerify: true,
            clientFingerprint: "chrome"
        )
        vmess.transport = ProxyTransport(
            type: .ws,
            host: "cdn.example.com",
            path: "/ws"
        )
        nodes.append(vmess)

        var vless = makeNode(
            name: "台湾01",
            protocolType: .vless,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.5",
            port: 443,
            password: nil,
            username: "00000000-0000-4000-8000-000000000002"
        )
        vless.flow = "xtls-rprx-vision"
        vless.tls = ProxyTLSConfig(
            enabled: true,
            sni: "www.example.com",
            skipCertVerify: false,
            clientFingerprint: "chrome",
            realityPublicKey: realityKey,
            realityShortID: "0123456789abcdef"
        )
        vless.udpRelay = true
        nodes.append(vless)

        var anytls = makeNode(
            name: "韩国01",
            protocolType: .anytls,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.6",
            port: 443,
            password: "anytls-pass"
        )
        anytls.tls = ProxyTLSConfig(
            enabled: true,
            sni: "anytls.example.com",
            skipCertVerify: false
        )
        nodes.append(anytls)

        var tuic = makeNode(
            name: "英国01",
            protocolType: .tuicV5,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.7",
            port: 443,
            password: "tuic-pass",
            username: "00000000-0000-4000-8000-000000000003"
        )
        tuic.tls = ProxyTLSConfig(
            enabled: true,
            sni: "tuic.example.com",
            skipCertVerify: true,
            alpn: ["h3"]
        )
        nodes.append(tuic)

        var snell = makeNode(
            name: "德国01",
            protocolType: .snell,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.8",
            port: 8000,
            password: "snell-psk"
        )
        snell.snellVersion = 4
        snell.reuse = true
        nodes.append(snell)

        var socks5 = makeNode(
            name: "法国01",
            protocolType: .socks5,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.9",
            port: 1080,
            password: "socks-pass",
            username: "user"
        )
        socks5.udpRelay = true
        nodes.append(socks5)

        var socks5TLS = makeNode(
            name: "澳洲01",
            protocolType: .socks5TLS,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.10",
            port: 1080,
            password: "socks-tls-pass",
            username: "user"
        )
        socks5TLS.tls = ProxyTLSConfig(
            enabled: true,
            sni: "socks.example.com",
            skipCertVerify: true
        )
        nodes.append(socks5TLS)

        var http = makeNode(
            name: "加拿大01",
            protocolType: .http,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.11",
            port: 8080,
            password: "http-pass",
            username: "user"
        )
        nodes.append(http)

        var https = makeNode(
            name: "俄罗斯01",
            protocolType: .https,
            sourceID: sourceAID,
            groupName: "合成",
            host: "192.0.2.12",
            port: 8443,
            password: "https-pass",
            username: "user"
        )
        https.tls = ProxyTLSConfig(
            enabled: true,
            sni: "https.example.com",
            skipCertVerify: true
        )
        nodes.append(https)

        let renderResult = Surge6Renderer().render(
            nodes: nodes,
            includeHeaderTimestamp: true,
            generatedAt: testTimestamp()
        )
        #expect(renderResult.renderedNodeCount == nodes.count)
        #expect(renderResult.skippedNodes.isEmpty)

        let validation = await runner.validateProxyDconf(
            renderResult.content,
            cliPath: cliPath
        )
        #expect(
            validation.status == .passed,
            "全协议合成配置应通过 surge-cli --check: \(validation.message ?? "")"
        )
        #expect(validation.exitCode == 0)
    }
}

final class PipelineStubURLProtocol: URLProtocol {
    struct Response: Sendable {
        var statusCode: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var error: URLError?

        init(
            statusCode: Int = 200,
            headers: [String: String] = [:],
            body: Data = Data(),
            error: URLError? = nil
        ) {
            self.statusCode = statusCode
            self.headers = headers
            self.body = body
            self.error = error
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) -> Response)?

    static func setHandler(
        _ newHandler: @escaping @Sendable (URLRequest) -> Response
    ) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    private static func currentHandler() -> (@Sendable (URLRequest) -> Response)? {
        lock.lock()
        defer { lock.unlock() }
        return handler
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.currentHandler() else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }

        let response = handler(request)
        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        guard let url = request.url,
              let http = HTTPURLResponse(
                  url: url,
                  statusCode: response.statusCode,
                  httpVersion: "HTTP/1.1",
                  headerFields: response.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        client?.urlProtocol(
            self,
            didReceive: http,
            cacheStoragePolicy: .notAllowed
        )
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
