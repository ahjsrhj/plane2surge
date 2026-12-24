import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("ConfigStore")
struct ConfigStoreTests {
    @Test("默认配置符合设计")
    func defaultConfig() {
        let config = AppConfig.default

        #expect(config.subscriptions.count == 1)
        #expect(config.subscriptions[0].groupName == "默认订阅")
        #expect(config.subscriptions[0].userAgent == "Clash/1.18.0")
        #expect(config.subscriptions[0].isEnabled)
        #expect(config.subscriptions[0].showCountryEmoji)
        #expect(config.sortConfig.primaryMode == .countryPriority)
        #expect(config.sortConfig.secondaryMode == .groupOrder)
        #expect(
            config.sortConfig.countryPriorityCodes
                == ["HK", "TW", "JP", "SG", "US", "KR"]
        )
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(
            config.outputFilePath
                == "\(homeDirectory)/Library/Mobile Documents/iCloud~com~nssurge~inc/Documents/node.dconf"
        )
        #expect(
            config.surgeCLIPath
                == "/Applications/Surge.app/Contents/Applications/surge-cli"
        )
        #expect(!config.includeHeaderTimestamp)
        #expect(config.maxBackupCount == 20)
        #expect(config.defaultUserAgent == "Clash/1.18.0")
        #expect(
            ConfigStore.defaultURL.path
                == "\(homeDirectory)/Library/Application Support/Plane2Surge/config.json"
        )
    }

    @Test("配置通过 JSON 存储往返")
    func configRoundTripThroughJSONStore() throws {
        let fixture = try TemporaryConfigStore(nestedPath: "nested/config.json")
        defer { fixture.cleanup() }

        var config = AppConfig.default
        var subscription = config.subscriptions[0]
        subscription.groupName = "小众"
        subscription.url = "https://example.com/subscription"
        subscription.lastFetchDate = testTimestamp()
        subscription.lastNodeCount = 42
        subscription.renameRules = SubscriptionSource.userExampleRenameRules
        subscription.filter.includeKeywords = ["日本"]
        subscription.filter.useRegex = true
        config.subscriptions = [subscription]
        config.sortConfig.countryPriorityCodes = ["JP", "HK"]
        config.includeHeaderTimestamp = true
        config.maxBackupCount = 7

        try fixture.store.save(config)

        #expect(fixture.fileExists)
        #expect(fixture.store.load() == config)

        let json = try fixture.readUTF8()
        #expect(json.contains("小众"))
        #expect(json.contains("https://example.com/subscription"))
        #expect(json.contains("\"includeHeaderTimestamp\" : true"))
    }

    @Test("空订阅在保存和读取时至少保留一条")
    func emptySubscriptionsAreRepaired() throws {
        let fixture = try TemporaryConfigStore()
        defer { fixture.cleanup() }

        var config = AppConfig.default
        config.subscriptions.removeAll()

        #expect(config.subscriptions.count == 1)

        try fixture.store.save(config)
        #expect(fixture.store.load().subscriptions.count == 1)

        try fixture.writeRaw(#"{"subscriptions":[]}"#)

        let decoded = fixture.store.load()
        #expect(decoded.subscriptions.count == 1)
        #expect(decoded.outputFilePath == AppConfig.defaultOutputFilePath)
    }

    @Test("损坏配置回退到默认值")
    func corruptConfigFallsBackToDefault() throws {
        let fixture = try TemporaryConfigStore()
        defer { fixture.cleanup() }
        try fixture.writeRaw("{ this is not valid json")

        #expect(fixture.store.load() == .default)
    }

    @Test("缺失配置回退到默认值")
    func missingConfigFallsBackToDefault() throws {
        let fixture = try TemporaryConfigStore(nestedPath: "missing/config.json")
        defer { fixture.cleanup() }

        #expect(fixture.store.load() == .default)
    }

    @Test("模型内置预设完整")
    func modelPresets() {
        #expect(RenameRule.userExample.pattern == #"(.+)(\d\d).+"#)
        #expect(RenameRule.userExample.replacement == "$1$2[{groupName}]")
        #expect(RenameRule.userExample.isEnabled)
        #expect(SubscriptionSource.userExampleRenameRules == [RenameRule.userExample])

        for keyword in ["剩余流量", "套餐到期", "官网", "过期", "重置"] {
            #expect(FilterConfig.commonJunkExcludeKeywords.contains(keyword))
        }
        #expect(
            FilterConfig.default.excludeKeywords
                == FilterConfig.commonJunkExcludeKeywords
        )

        let requiredCountryCodes = [
            "HK", "TW", "JP", "SG", "US", "KR", "GB", "DE", "FR", "AU",
            "CA", "RU", "IN", "MY", "TH", "VN", "NL", "TR", "AE", "EU",
        ]
        let presetCodes = CountryRule.builtInPresets.map(\.code)

        #expect(Set(presetCodes).count == presetCodes.count)
        #expect(Set(requiredCountryCodes).isSubset(of: Set(presetCodes)))
        #expect(CountryRule.preset(for: "hk")?.emoji == "🇭🇰")
        #expect(ProxyProtocol.tuicV5.rawValue == "tuic-v5")
        #expect(ProxyProtocol.socks5TLS.rawValue == "socks5-tls")
    }

    @Test("节点与生成报告支持 JSON 往返")
    func proxyNodeAndReportRoundTrip() throws {
        let sourceID = AppConfig.default.subscriptions[0].id
        let node = ProxyNode(
            sourceID: sourceID,
            groupName: "小众",
            sourceOrder: 1,
            originalName: "🇯🇵 日本02｜高级专线",
            protocolType: .hysteria2,
            host: "example.com",
            port: 443,
            password: "node-password",
            username: "user",
            cipher: "aes-128-gcm",
            obfs: "salamander",
            obfsHost: "obfs.example.com",
            obfsURI: "https://example.com/obfs",
            obfsPassword: "obfs-password",
            vmessAEAD: true,
            alterID: 0,
            flow: "xtls-rprx-vision",
            downloadBandwidthMbps: 100,
            portHopping: "20000-30000",
            portHoppingInterval: 30,
            snellVersion: 4,
            snellMode: "default",
            reuse: true,
            udpRelay: true,
            tfo: true,
            tls: ProxyTLSConfig(
                enabled: true,
                sni: "sni.example.com",
                skipCertVerify: true,
                alpn: ["h2", "http/1.1"],
                clientFingerprint: "chrome",
                realityPublicKey: "public-key",
                realityShortID: "short-id"
            ),
            transport: ProxyTransport(
                type: .ws,
                host: "transport.example.com",
                path: "/ws",
                serviceName: "service",
                headers: ["Host": "transport.example.com"],
                mode: "auto"
            ),
            shadowTLSPassword: "shadow-tls-password",
            shadowTLSVersion: 3,
            shadowTLSSNI: "shadow.example.com",
            underlyingProxy: "DIRECT",
            warnings: ["示例告警"]
        )
        let report = GenerationReport(
            sourceNodeCount: 2,
            filteredNodeCount: 1,
            generatedNodeCount: 1,
            skippedNodeCount: 1,
            outputFilePath: AppConfig.defaultOutputFilePath,
            fetchSummaries: [
                SubscriptionFetchSummary(
                    sourceID: sourceID,
                    groupName: "小众",
                    url: "https://example.com/subscription",
                    rawNodeCount: 2,
                    acceptedNodeCount: 1,
                    filteredNodeCount: 1,
                    skippedNodeCount: 0
                ),
            ],
            transformTraces: [
                NodeTransformTrace(
                    nodeID: node.id,
                    sourceID: sourceID,
                    originalName: node.originalName,
                    nameAfterEmojiRemoval: "日本02｜高级专线",
                    nameAfterRename: "日本02[小众]",
                    finalName: "🇯🇵 日本02[小众]"
                ),
            ],
            skippedItems: [
                SkippedNodeItem(
                    sourceID: sourceID,
                    groupName: "小众",
                    originalName: "剩余流量",
                    stage: "filter",
                    reason: "excludedKeyword",
                    detail: "剩余流量"
                ),
            ],
            validation: .notRun,
            warnings: ["示例报告告警"]
        )

        let nodeRoundTripped = try roundTripJSON(node)
        let reportRoundTripped = try roundTripJSON(report)

        #expect(nodeRoundTripped)
        #expect(reportRoundTripped)
    }
}
