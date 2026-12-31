import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("JS 命名与顶层 Emoji")
struct RenameStageJavaScriptTests {
    private func makeSource(
        groupName: String = "测试组",
        showCountryEmoji: Bool = true,
        renameMode: RenameMode = .javascript,
        renameRules: [RenameRule] = [],
        renameScript: String = "",
        filter: FilterConfig = FilterConfig(
            includeKeywords: [],
            excludeKeywords: [],
            useRegex: false
        )
    ) -> SubscriptionSource {
        SubscriptionSource(
            groupName: groupName,
            showCountryEmoji: showCountryEmoji,
            renameMode: renameMode,
            renameRules: renameRules,
            renameScript: renameScript,
            filter: filter
        )
    }

    @Test("JS 脚本：正常 return 改名并传入全部内置变量")
    func javascriptReceivesAllVariables() throws {
        let script = #"""
        return JSON.stringify({
          name: name,
          originalName: originalName,
          leadingEmoji: leadingEmoji,
          groupName: groupName,
          protocol: protocol,
          index: index,
          index2: index2
        });
        """#
        let outcome = RenameStage().renameWithScript(
            name: "日本02｜高级专线",
            originalName: "🇯🇵 日本02｜高级专线",
            leadingEmoji: "🇯🇵",
            script: script,
            groupName: "小众",
            protocolName: "vless",
            index: 7
        )
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.appliedRuleIDs.isEmpty)

        let object = try #require(
            JSONSerialization.jsonObject(
                with: Data(outcome.name.utf8)
            ) as? [String: Any]
        )
        #expect(object["name"] as? String == "日本02｜高级专线")
        #expect(object["originalName"] as? String == "🇯🇵 日本02｜高级专线")
        #expect(object["leadingEmoji"] as? String == "🇯🇵")
        #expect(object["groupName"] as? String == "小众")
        #expect(object["protocol"] as? String == "vless")
        #expect((object["index"] as? NSNumber)?.intValue == 7)
        #expect(object["index2"] as? String == "07")

        let noEmojiOutcome = RenameStage().renameWithScript(
            name: "Node01",
            originalName: "Node01",
            leadingEmoji: nil,
            script: #"return `[${leadingEmoji}]`;"#,
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(noEmojiOutcome.name == "[]")
        #expect(noEmojiOutcome.warnings.isEmpty)

        let examplePreview = RenameStage().previewRename(
            sampleName: "🇯🇵 日本02｜高级专线",
            source: makeSource(
                groupName: "小众",
                showCountryEmoji: true,
                renameScript: SubscriptionSource.userExampleRenameScript
            ),
            index: 2,
            countryRules: CountryRule.builtInPresets
        )
        #expect(examplePreview.afterRename == "日本02｜高级专线[小众]")
        #expect(examplePreview.finalName == "🇯🇵 日本02｜高级专线[小众]")
        #expect(examplePreview.warnings.isEmpty)
    }

    @Test("JS 脚本：空脚本、语法错误、运行时异常与非法返回值安全回退")
    func javascriptFallbackAndWarnings() {
        let stage = RenameStage()
        let original = "日本01"

        let emptyOutcome = stage.renameWithScript(
            name: original,
            originalName: "🇯🇵 日本01",
            leadingEmoji: "🇯🇵",
            script: "  \n\t ",
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(emptyOutcome.name == original)
        #expect(emptyOutcome.warnings.isEmpty)

        let cases: [(label: String, script: String, keyword: String)] = [
            ("语法错误", "return (", "语法错误"),
            ("运行时异常", "throw new Error('boom')", "运行异常"),
            ("未 return", "const value = name;", "未返回"),
            ("显式 undefined", "return undefined;", "未返回"),
            ("返回 null", "return null;", "null"),
            ("返回空白字符串", "return '   ';", "为空"),
            ("返回数字", "return 123;", "不是字符串"),
            ("返回布尔值", "return true;", "不是字符串"),
            ("返回对象", "return { name: name };", "不是字符串"),
            ("返回数组", "return [name];", "不是字符串"),
            ("返回 String 对象", "return new String(name);", "不是字符串"),
        ]

        for item in cases {
            let outcome = stage.renameWithScript(
                name: original,
                originalName: "🇯🇵 日本01",
                leadingEmoji: "🇯🇵",
                script: item.script,
                groupName: "组",
                protocolName: "ss",
                index: 1
            )
            #expect(outcome.name == original, "\(item.label) 应回退原名称")
            #expect(outcome.appliedRuleIDs.isEmpty)
            #expect(
                outcome.warnings.contains { $0.contains(item.keyword) },
                "\(item.label) 应输出包含“\(item.keyword)”的警告，实际：\(outcome.warnings)"
            )
        }

        let runtimeOutcome = stage.renameWithScript(
            name: original,
            originalName: "🇯🇵 日本01",
            leadingEmoji: "🇯🇵",
            script: "throw new Error('boom');",
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        #expect(runtimeOutcome.warnings.contains { $0.contains("boom") })

        let fallbackPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: makeSource(
                showCountryEmoji: true,
                renameScript: "return ("
            ),
            index: 1,
            countryRules: CountryRule.builtInPresets
        )
        #expect(fallbackPreview.afterRename == "日本01")
        #expect(fallbackPreview.finalName == "🇯🇵 日本01")
        #expect(fallbackPreview.warnings.contains { $0.contains("语法错误") })
    }

    @Test("JS 脚本：节点间使用独立上下文，避免全局状态泄漏")
    func javascriptContextIsolation() {
        let stage = RenameStage()
        let script = #"""
        globalThis.__plane2surgeCount = (globalThis.__plane2surgeCount || 0) + 1;
        return `${name}-${globalThis.__plane2surgeCount}`;
        """#

        let first = stage.renameWithScript(
            name: "日本01",
            originalName: "日本01",
            leadingEmoji: nil,
            script: script,
            groupName: "组",
            protocolName: "ss",
            index: 1
        )
        let second = stage.renameWithScript(
            name: "日本02",
            originalName: "日本02",
            leadingEmoji: nil,
            script: script,
            groupName: "组",
            protocolName: "ss",
            index: 2
        )
        #expect(first.name == "日本01-1")
        #expect(second.name == "日本02-1")
        #expect(first.warnings.isEmpty)
        #expect(second.warnings.isEmpty)
    }

    @Test("JS 命名：过滤后的保留节点才占用 index 与 index2")
    func javascriptRunsAfterFilteringWithRetainedIndex() {
        let source = makeSource(
            groupName: "测试组",
            showCountryEmoji: false,
            renameScript: #"return `${name}[${index}/${index2}]`;"#,
            filter: FilterConfig(
                includeKeywords: [],
                excludeKeywords: ["剩余流量"],
                useRegex: false
            )
        )
        let config = AppConfig(
            subscriptions: [source],
            sortConfig: SortConfig(
                primaryMode: .groupOrder,
                secondaryMode: .sourceOrder
            )
        )
        let raw = """
            hysteria2://pass@192.0.2.1:443/?insecure=1&sni=hy2.example.com#剩余流量
            hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#日本01
            hysteria2://pass@192.0.2.3:443/?insecure=1&sni=hy2.example.com#香港02
            """

        let report = TransformPipeline().run(
            rawInputs: [(source, raw)],
            config: config,
            generatedAt: testTimestamp()
        )

        #expect(report.sourceNodeCount == 3)
        #expect(report.filteredNodeCount == 1)
        #expect(report.generatedNodeCount == 2)
        let renamedByName = Dictionary(
            uniqueKeysWithValues: report.transformTraces.map {
                ($0.originalName, $0.nameAfterRename)
            }
        )
        #expect(renamedByName["日本01"] == "日本01[1/01]")
        #expect(renamedByName["香港02"] == "香港02[2/02]")
        #expect(report.content.contains("日本01[1/01] = hysteria2"))
        #expect(report.content.contains("香港02[2/02] = hysteria2"))
        #expect(!report.content.contains("剩余流量"))
    }

    @Test("JS 命名：脚本异常警告会带订阅前缀写入管线报告")
    func javascriptWarningsPropagateToPipeline() {
        let source = makeSource(
            groupName: "异常组",
            showCountryEmoji: false,
            renameScript: "return ("
        )
        let config = AppConfig(subscriptions: [source])
        let raw = "hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#日本01"

        let report = TransformPipeline().run(
            rawInputs: [(source, raw)],
            config: config,
            generatedAt: testTimestamp()
        )
        #expect(report.generatedNodeCount == 1)
        #expect(report.content.contains("日本01 = hysteria2"))
        #expect(
            report.warnings.contains {
                $0.contains("异常组") && $0.contains("语法错误")
            }
        )
        #expect(
            report.transformTraces.first?.notes.contains {
                $0.contains("语法错误")
            } == true
        )
    }

    @Test("顶层国家 Emoji：JS 生成名识别、原始旗帜回退与关闭开关")
    func javascriptTopLevelCountryEmoji() {
        let stage = RenameStage()
        let rules = CountryRule.builtInPresets

        let detectFromGenerated = makeSource(
            groupName: "组",
            showCountryEmoji: true,
            renameScript: #"return "日本01";"#
        )
        let detectedPreview = stage.previewRename(
            sampleName: "🇭🇰 香港01",
            source: detectFromGenerated,
            index: 1,
            countryRules: rules
        )
        #expect(detectedPreview.afterRename == "日本01")
        #expect(detectedPreview.finalName == "🇯🇵 日本01")
        #expect(detectedPreview.detectedCountry?.code == "JP")

        let fallbackFlag = makeSource(
            groupName: "组",
            showCountryEmoji: true,
            renameScript: "return name;"
        )
        let fallbackPreview = stage.previewRename(
            sampleName: "🇭🇰 Node01",
            source: fallbackFlag,
            index: 1,
            countryRules: rules
        )
        #expect(fallbackPreview.afterRename == "Node01")
        #expect(fallbackPreview.finalName == "🇭🇰 Node01")
        #expect(fallbackPreview.detectedCountry?.code == "HK")

        let disabled = makeSource(
            groupName: "组",
            showCountryEmoji: false,
            renameScript: "return name;"
        )
        let disabledPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: disabled,
            index: 1,
            countryRules: rules
        )
        #expect(disabledPreview.afterRename == "日本01")
        #expect(disabledPreview.finalName == "日本01")
        #expect(disabledPreview.detectedCountry?.code == "JP")
    }

    @Test("顶层国家 Emoji：生成名自带同国 Emoji 时不重复拼接")
    func topLevelCountryEmojiDoesNotDuplicate() {
        let stage = RenameStage()
        let rules = CountryRule.builtInPresets

        let jsPrefix = makeSource(
            groupName: "组",
            showCountryEmoji: true,
            renameScript: #"return leadingEmoji + " " + name;"#
        )
        let jsPrefixPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: jsPrefix,
            index: 1,
            countryRules: rules
        )
        #expect(jsPrefixPreview.afterRename == "🇯🇵 日本01")
        #expect(jsPrefixPreview.finalName == "🇯🇵 日本01")

        let jsSuffix = makeSource(
            groupName: "组",
            showCountryEmoji: true,
            renameScript: #"return name + " " + leadingEmoji;"#
        )
        let jsSuffixPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: jsSuffix,
            index: 1,
            countryRules: rules
        )
        #expect(jsSuffixPreview.afterRename == "日本01 🇯🇵")
        #expect(jsSuffixPreview.finalName == "日本01 🇯🇵")

        let regexPrefix = makeSource(
            groupName: "组",
            showCountryEmoji: true,
            renameMode: .regex,
            renameRules: [
                RenameRule(pattern: #"^(.+)$"#, replacement: "🇯🇵 $1"),
            ]
        )
        let regexPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: regexPrefix,
            index: 1,
            countryRules: rules
        )
        #expect(regexPreview.afterRename == "🇯🇵 日本01")
        #expect(regexPreview.finalName == "🇯🇵 日本01")

        let regexDisabled = makeSource(
            groupName: "组",
            showCountryEmoji: false,
            renameMode: .regex,
            renameRules: [
                RenameRule(pattern: #"^(.+)$"#, replacement: "$1"),
            ]
        )
        let regexDisabledPreview = stage.previewRename(
            sampleName: "🇯🇵 日本01",
            source: regexDisabled,
            index: 1,
            countryRules: rules
        )
        #expect(regexDisabledPreview.finalName == "日本01")
    }

    @Test("命名模式切换：按当前模式执行且保留另一模式数据")
    func renameModeDispatchAndPreservation() {
        let stage = RenameStage()
        let rules = CountryRule.builtInPresets
        var source = makeSource(
            groupName: "组",
            showCountryEmoji: false,
            renameMode: .javascript,
            renameRules: [.userExample],
            renameScript: #"return name + "!";"#
        )

        let jsPreview = stage.previewRename(
            sampleName: "日本02｜高级专线",
            source: source,
            index: 1,
            countryRules: rules
        )
        #expect(jsPreview.afterRename == "日本02｜高级专线!")
        #expect(jsPreview.appliedRuleIDs.isEmpty)
        #expect(source.renameRules == [.userExample])
        #expect(source.renameScript == #"return name + "!";"#)

        source.renameMode = .regex
        let regexPreview = stage.previewRename(
            sampleName: "日本02｜高级专线",
            source: source,
            index: 1,
            countryRules: rules
        )
        #expect(regexPreview.afterRename == "日本02[组]")
        #expect(regexPreview.appliedRuleIDs == [RenameRule.userExample.id])
        #expect(source.renameRules == [.userExample])
        #expect(source.renameScript == #"return name + "!";"#)
    }

    @Test("previewRename 与 TransformPipeline 在正则与 JS 模式下结果一致")
    func previewMatchesPipelineInBothModes() throws {
        let stage = RenameStage()
        let rules = CountryRule.builtInPresets
        let sampleName = "🇯🇵 日本02｜高级专线"

        for mode in [RenameMode.regex, .javascript] {
            let source = makeSource(
                groupName: "测试组",
                showCountryEmoji: true,
                renameMode: mode,
                renameRules: [.userExample],
                renameScript: #"return `${name}[${groupName}][${protocol}]`;"#
            )
            let raw =
                "hysteria2://pass@192.0.2.2:443/?insecure=1&sni=hy2.example.com#\(sampleName)"
            let report = TransformPipeline().run(
                rawInputs: [(source, raw)],
                config: AppConfig(subscriptions: [source]),
                generatedAt: testTimestamp()
            )
            let trace = try #require(report.transformTraces.first)
            let preview = stage.previewRename(
                sampleName: sampleName,
                source: source,
                index: 1,
                protocolType: .hysteria2,
                countryRules: rules
            )

            #expect(preview.originalName == trace.originalName)
            #expect(preview.afterEmojiRemoval == trace.nameAfterEmojiRemoval)
            #expect(preview.afterRename == trace.nameAfterRename)
            #expect(preview.finalName == trace.finalName)
            #expect(preview.detectedCountry?.code == "JP")
            #expect(preview.appliedRuleIDs == trace.appliedRuleIDs)
            #expect(preview.warnings == trace.notes)

            if mode == .regex {
                #expect(preview.afterRename == "日本02[测试组]")
                #expect(preview.finalName == "🇯🇵 日本02[测试组]")
            } else {
                #expect(preview.afterRename == "日本02｜高级专线[测试组][hysteria2]")
                #expect(preview.finalName == "🇯🇵 日本02｜高级专线[测试组][hysteria2]")
            }
        }
    }
}
