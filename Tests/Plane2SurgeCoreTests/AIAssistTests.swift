import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("AI 辅助配置", .serialized)
struct AIAssistTests {
    private func makeNodes() -> [AssistNodeItem] {
        [
            AssistNodeItem(originalName: "香港 01", protocolName: "ss", index: 1),
            AssistNodeItem(originalName: "日本 02", protocolName: "vless", index: 2),
            AssistNodeItem(originalName: "过期专用", protocolName: "ss", index: 3),
            AssistNodeItem(originalName: "香港 01", protocolName: "trojan", index: 4),
        ]
    }

    private func makeSource() -> SubscriptionSource {
        SubscriptionSource(
            groupName: "测试订阅",
            url: "https://example.com/sub",
            filter: FilterConfig(excludeKeywords: ["官网", "已有词"], useRegex: false)
        )
    }

    @Test("节点模型默认开启、原名，并准确识别用户修改")
    func nodeModelDefaultsAndChanges() {
        var item = AssistNodeItem(originalName: "节点", protocolName: "ss", index: 1)
        #expect(item.isEnabled)
        #expect(item.expectedName == "节点")
        #expect(!item.isRenamed)
        #expect(!item.hasUserModification)

        item.isEnabled = false
        #expect(item.hasUserModification)
        item.isEnabled = true
        item.expectedName = "新名字"
        #expect(item.isRenamed)
        #expect(item.hasUserModification)
    }

    @Test("提示词包含变更节点与去重后的未修改保留节点名称，并强调泛化匹配与完整规则")
    func promptContainsOnlyChangesAndCompleteRules() {
        var nodes = makeNodes()
        nodes[2].isEnabled = false
        nodes[0].expectedName = "香港 01-专线"
        let prompt = AIAssistPromptBuilder().buildPrompt(
            nodes: nodes,
            source: makeSource(),
            outputMode: .manualJSON
        )

        #expect(prompt.contains("过期专用"))
        #expect(prompt.contains("香港 01 -> 香港 01-专线"))
        #expect(!prompt.contains("日本 02 ->"))
        let unmodifiedSection = prompt.components(separatedBy: "## 未修改的保留节点名称").last ?? ""
        #expect(unmodifiedSection.contains("- 日本 02"))
        #expect(unmodifiedSection.components(separatedBy: "- 香港 01").count == 2)
        #expect(prompt.contains("核心泛化要求"))
        #expect(prompt.contains("严禁为每个节点单独写精准匹配整段节点名的规则"))
        #expect(prompt.contains("$1、$2"))
        for placeholder in ["{groupName}", "{protocol}", "{index}", "{index2}"] {
            #expect(prompt.contains(placeholder))
        }
        for variable in ["name", "originalName", "leadingEmoji", "groupName", "protocol", "index", "index2"] {
            #expect(prompt.contains(variable))
        }
        #expect(prompt.contains("过滤在重命名之前"))
        #expect(prompt.contains("showCountryEmoji=false"))
        #expect(prompt.contains("当前 filterUseRegex：false"))
        #expect(prompt.contains("当前已有排除关键词：官网、已有词"))
        #expect(prompt.contains("优先 filterUseRegex=false"))
        #expect(prompt.contains("```json"))
    }

    @Test("无关闭节点时仍附带未修改的保留节点名称以便归纳格式规律；未改名要求 renameMode 为 null")
    func promptWithoutDisabledNodesStillIncludesUnmodifiedNames() {
        var nodes = makeNodes()
        nodes[0].expectedName = "HK-01"
        let prompt = AIAssistPromptBuilder().buildPrompt(
            nodes: nodes,
            source: makeSource(),
            outputMode: .manualJSON
        )

        let unmodifiedSection = prompt.components(separatedBy: "## 未修改的保留节点名称").last ?? ""
        #expect(unmodifiedSection.contains("- 日本 02"))
        #expect(unmodifiedSection.contains("- 过期专用"))
        #expect(prompt.contains("若没有任何改名，renameMode 必须为 null"))
        #expect(prompt.components(separatedBy: "## 已关闭节点").last?.contains("（无）") == true)
    }

    @Test("提示词仅在已有排除词非空时展示，并始终展示过滤正则状态")
    func promptIncludesCurrentFilterConfiguration() {
        var source = makeSource()
        source.filter = FilterConfig(excludeKeywords: [], useRegex: true)
        let prompt = AIAssistPromptBuilder().buildPrompt(
            nodes: makeNodes(),
            source: source,
            outputMode: .manualJSON
        )

        #expect(!prompt.contains("当前已有排除关键词"))
        #expect(prompt.contains("当前 filterUseRegex：true"))
    }

    @Test("Codex 模式要求双写纯 JSON，手动模式要求可复制代码块")
    func promptOutputModes() {
        let builder = AIAssistPromptBuilder()
        let cliPrompt = builder.buildPrompt(
            nodes: makeNodes(),
            source: makeSource(),
            outputMode: .codexCLI(outputFilePath: "/tmp/ai-assist-result.json")
        )
        #expect(cliPrompt.contains("写入：/tmp/ai-assist-result.json"))
        #expect(cliPrompt.contains("最终回复也必须只输出同一份 JSON"))

        let manualPrompt = builder.buildPrompt(
            nodes: makeNodes(),
            source: makeSource(),
            outputMode: .manualJSON
        )
        #expect(manualPrompt.contains("只输出一个可直接复制的 ```json 代码块"))
    }

    @Test("JSON 解析支持纯 JSON、Markdown、混杂文本和字符串内花括号")
    func parsesSupportedJSONFormats() throws {
        let applier = AIAssistConfigApplier()
        let json = #"{"renameMode":null,"renameRules":null,"renameScript":null,"excludeKeywords":["过期"],"filterUseRegex":false,"summary":"说明"}"#
        let expected = try applier.parseSuggestion(from: json)

        #expect(try applier.parseSuggestion(from: "前缀```json\n\(json)\n```后缀") == expected)
        #expect(try applier.parseSuggestion(from: "说明文字\n\(json)\n结束") == expected)
        let braces = #"{"renameMode":null,"excludeKeywords":[],"summary":"含 {花括号} 和 \"引号\""}"#
        #expect(try applier.parseSuggestion(from: "前言\(braces)后记").summary == "含 {花括号} 和 \"引号\"")
        #expect(expected.excludeKeywords == ["过期"])
        #expect(expected.summary == "说明")

        let omittedEnabled = try applier.parseSuggestion(
            from: #"{"renameMode":"regex","renameRules":[{"pattern":"(.+)","replacement":"$1"}]}"#
        )
        #expect(omittedEnabled.renameRules?.first?.isEnabled == true)

        let explicitDisabled = try applier.parseSuggestion(
            from: #"{"renameMode":"regex","renameRules":[{"pattern":"(.+)","replacement":"$1","isEnabled":false}]}"#
        )
        #expect(explicitDisabled.renameRules?.first?.isEnabled == false)
    }

    @Test("空输出、非法 JSON 和非法 renameMode 返回清晰错误")
    func rejectsInvalidJSON() {
        let applier = AIAssistConfigApplier()
        #expect(throws: AIAssistError.emptyAIOutput) {
            try applier.parseSuggestion(from: " \n ")
        }
        #expect(throws: AIAssistError.self) {
            try applier.parseSuggestion(from: "不是 JSON")
        }
        #expect(throws: AIAssistError.self) {
            try applier.parseSuggestion(from: #"{"renameMode":"other"}"#)
        }
        #expect(throws: AIAssistError.self) {
            try applier.parseSuggestion(from: #"{"summary":"未闭合""#)
        }
    }

    @Test("应用 regex 配置并去重追加关键词，不清空默认词")
    func appliesRegexAndMergesKeywords() throws {
        let suggestion = AIAssistSuggestedConfig(
            renameMode: .regex,
            renameRules: [AIAssistRenameRuleDTO(pattern: #"(.+)-(\d+)"#, replacement: "$1[$2]")],
            excludeKeywords: ["过期", " 新词 ", "官网", "新词", ""],
            filterUseRegex: false,
            summary: "完成"
        )
        let outcome = try AIAssistConfigApplier().apply(suggestion, to: makeSource())

        #expect(outcome.appliedRenameMode == .regex)
        #expect(outcome.updatedSource.renameMode == .regex)
        #expect(outcome.updatedSource.renameRules.count == 1)
        #expect(outcome.updatedSource.renameRules[0].replacement == "$1[$2]")
        #expect(outcome.updatedSource.filter.excludeKeywords == ["官网", "已有词", "过期", "新词"])
        #expect(outcome.addedExcludeKeywords == ["过期", "新词"])
        #expect(!outcome.updatedSource.filter.useRegex)
        #expect(outcome.summary == "完成")
    }

    @Test("应用 javascript 配置，启用过滤正则并校验已有配置不被替换")
    func appliesJavaScriptAndRegexFilter() throws {
        var source = makeSource()
        source.renameRules = [RenameRule(pattern: "old", replacement: "old")]
        let suggestion = AIAssistSuggestedConfig(
            renameMode: .javascript,
            renameScript: #"return `${protocol}-${index2}-${name}`;"#,
            excludeKeywords: ["过期.*"],
            filterUseRegex: true
        )
        let outcome = try AIAssistConfigApplier().apply(suggestion, to: source)

        #expect(outcome.updatedSource.renameMode == .javascript)
        #expect(outcome.updatedSource.renameScript == suggestion.renameScript)
        #expect(outcome.updatedSource.renameRules == source.renameRules)
        #expect(outcome.updatedSource.filter.useRegex)
        #expect(outcome.updatedSource.filter.excludeKeywords.last == "过期.*")
    }

    @Test("仅禁用或仅改名可独立应用，重复关键词产生警告")
    func independentChangesAndWarnings() throws {
        let applier = AIAssistConfigApplier()
        let disabledOnly = try applier.apply(
            AIAssistSuggestedConfig(excludeKeywords: ["官网"], filterUseRegex: false),
            to: makeSource()
        )
        #expect(disabledOnly.appliedRenameMode == nil)
        #expect(disabledOnly.addedExcludeKeywords.isEmpty)
        #expect(disabledOnly.warnings.contains { $0.contains("没有新增") })
        #expect(disabledOnly.updatedSource.renameRules == makeSource().renameRules)

        let renamedOnly = try applier.apply(
            AIAssistSuggestedConfig(
                renameMode: .regex,
                renameRules: [AIAssistRenameRuleDTO(pattern: ".*", replacement: "{groupName}")]
            ),
            to: makeSource()
        )
        #expect(renamedOnly.addedExcludeKeywords.isEmpty)
        #expect(renamedOnly.updatedSource.filter == makeSource().filter)

        let explicitEmpty = try applier.apply(
            AIAssistSuggestedConfig(excludeKeywords: []),
            to: makeSource()
        )
        #expect(explicitEmpty.warnings.isEmpty)

        let omittedKeywords = try applier.apply(
            AIAssistSuggestedConfig(),
            to: makeSource()
        )
        #expect(omittedKeywords.warnings.isEmpty)
    }

    @Test("非法重命名正则、JS 语法错误、缺失配置与非法过滤正则均拒绝应用")
    func validatesSuggestions() {
        let applier = AIAssistConfigApplier()
        let source = makeSource()
        #expect(throws: AIAssistError.invalidRenameRegex(pattern: "[")) {
            try applier.apply(
                AIAssistSuggestedConfig(
                    renameMode: .regex,
                    renameRules: [AIAssistRenameRuleDTO(pattern: "[", replacement: "x")]
                ),
                to: source
            )
        }
        #expect(throws: AIAssistError.missingRenameRules) {
            try applier.apply(AIAssistSuggestedConfig(renameMode: .regex, renameRules: []), to: source)
        }
        #expect(throws: AIAssistError.self) {
            try applier.apply(
                AIAssistSuggestedConfig(renameMode: .javascript, renameScript: "return ("),
                to: source
            )
        }
        #expect(throws: AIAssistError.missingRenameScript) {
            try applier.apply(AIAssistSuggestedConfig(renameMode: .javascript, renameScript: " "), to: source)
        }
        #expect(throws: AIAssistError.invalidExcludeRegex("(")) {
            try applier.apply(
                AIAssistSuggestedConfig(excludeKeywords: ["("], filterUseRegex: true),
                to: source
            )
        }
    }

    @Test("离线加载保留原始顺序、协议与全部节点；空输入和空 URL 报错")
    func nodeLoaderParsesUnfilteredNodes() async throws {
        let loader = SubscriptionNodeLoader()
        let source = makeSource()
        let content = "hysteria2://pass@example.com:443/?sni=example.com#原始节点"
        let items = try loader.parseNodes(content: content, source: source)
        #expect(items.count == 1)
        #expect(items[0].originalName == "原始节点")
        #expect(items[0].protocolName == "hysteria2")
        #expect(items[0].index == 1)
        #expect(items[0].expectedName == "原始节点")

        #expect(throws: AIAssistError.noNodes) {
            try loader.parseNodes(content: "", source: source)
        }
        await #expect(throws: AIAssistError.emptySubscriptionURL) {
            _ = try await loader.loadNodes(for: SubscriptionSource(url: "  "))
        }
    }

    @Test("Codex 未安装时检测失败并返回中文错误")
    func codexMissingDetection() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let runner = CodexCLIRunner(
            executablePath: fixture.root.appendingPathComponent("missing-codex").path,
            environment: ["PATH": fixture.root.path, "HOME": fixture.root.path]
        )

        #expect(await runner.locateExecutable() == nil)
        #expect(!(await runner.isInstalled()))
        await #expect(throws: AIAssistError.codexNotInstalled) {
            _ = try await runner.run(
                prompt: "prompt",
                outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
                timeoutSeconds: 2
            )
        }
    }

    @Test("Codex 候选目录循环跳过同名目录并命中后续可执行文件")
    func codexLocationSkipsExecutableDirectory() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }

        let directoryCandidate = fixture.root.appendingPathComponent(
            "directory-candidate/codex",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directoryCandidate,
            withIntermediateDirectories: true
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: directoryCandidate.path
        )

        let executableDirectory = fixture.root.appendingPathComponent(
            "executable-candidate",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: executableDirectory,
            withIntermediateDirectories: true
        )
        let executable = try fixture.makeScript(
            name: "executable-candidate/codex",
            body: "exit 0"
        )
        let runner = CodexCLIRunner(
            environment: [
                "PATH": "\(directoryCandidate.deletingLastPathComponent().path):\(executableDirectory.path)",
                "HOME": fixture.root.path,
            ]
        )

        #expect(await runner.locateExecutable() == executable.path)
        #expect(await runner.isInstalled())
    }

    @Test("Codex 子进程 PATH 包含可执行文件目录与常见 bin 目录")
    func codexRunAugmentsPath() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let pathCapture = fixture.root.appendingPathComponent("path.txt")
        let cli = try fixture.makeScript(
            name: "codex-path",
            body: """
            cat >/dev/null
            printf '%s' "$PATH" > "$PATH_CAPTURE"
            printf '{"summary":"path 已合并"}'
            """
        )
        let result = try await fixture.runner(
            cli: cli,
            extraEnvironment: ["PATH_CAPTURE": pathCapture.path]
        ).run(
            prompt: "prompt",
            outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
            timeoutSeconds: 5
        )

        #expect(result == #"{"summary":"path 已合并"}"#)
        let directories = Set(
            try String(contentsOf: pathCapture, encoding: .utf8)
                .split(separator: ":")
                .map(String.init)
        )
        #expect(directories.contains(cli.deletingLastPathComponent().path))
        #expect(directories.contains("/usr/bin"))
        #expect(directories.contains("/opt/homebrew/bin"))
        #expect(directories.contains("/usr/local/bin"))
        #expect(directories.contains("\(fixture.root.path)/.local/bin"))
        #expect(directories.contains("\(fixture.root.path)/.npm-global/bin"))
        #expect(directories.contains("\(fixture.root.path)/.volta/bin"))
        #expect(directories.contains("\(fixture.root.path)/.bun/bin"))
    }

    @Test("Codex 无其他输出时读取 stdout，且传入 prompt 与必要参数")
    func codexReadsStandardOutput() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let cli = try fixture.makeScript(
            name: "codex-stdout",
            body: """
            cat > "$PROMPT_CAPTURE"
            printf '%s\\n' "$@" > "$ARGUMENTS_CAPTURE"
            printf '{"summary":"来自 stdout"}'
            """
        )
        let result = try await fixture.runner(cli: cli).run(
            prompt: "完整提示词",
            outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
            timeoutSeconds: 5
        )

        #expect(result == #"{"summary":"来自 stdout"}"#)
        #expect(try fixture.read("prompt.txt") == "完整提示词")
        let arguments = try fixture.read("arguments.txt")
        #expect(arguments.contains("--skip-git-repo-check"))
        #expect(arguments.contains("--sandbox"))
        #expect(arguments.contains("--output") == false)
        #expect(arguments.contains("-o"))
    }

    @Test("Codex 优先读取非空 /tmp 兜底文件并清理临时文件")
    func codexPrefersFallbackFile() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let cli = try fixture.makeScript(
            name: "codex-fallback",
            body: """
            cat >/dev/null
            printf '{"summary":"stdout 不应优先"}'
            printf '{"summary":"来自兜底文件"}' > "$FALLBACK_FILE"
            """
        )
        let fallback = fixture.root.appendingPathComponent("fallback.json")
        let result = try await fixture.runner(cli: cli).run(
            prompt: "prompt",
            outputFilePath: fallback.path,
            timeoutSeconds: 5
        )

        #expect(result == #"{"summary":"来自兜底文件"}"#)
        #expect(!FileManager.default.fileExists(atPath: fallback.path))
    }

    @Test("Codex 兜底文件为空时读取 -o 最终回复文件")
    func codexReadsOutputLastMessage() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let cli = try fixture.makeScript(
            name: "codex-last-message",
            body: """
            cat >/dev/null
            while [ "$#" -gt 0 ]; do
              if [ "$1" = "-o" ]; then
                shift
                printf '{"summary":"来自最终回复"}' > "$1"
              fi
              shift
            done
            """
        )
        let result = try await fixture.runner(cli: cli).run(
            prompt: "prompt",
            outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
            timeoutSeconds: 5
        )
        #expect(result == #"{"summary":"来自最终回复"}"#)
    }

    @Test("Codex 执行期间实时回调日志输出并剥离 ANSI 转义序列")
    func codexStreamsOutputLogsInRealTime() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let cli = try fixture.makeScript(
            name: "codex-stream",
            body: """
            cat >/dev/null
            printf '\\033[32m第一阶段日志\\033[0m\\n' >&2
            /bin/sleep 0.2
            printf '第二阶段日志\\n' >&2
            printf '{"summary":"流式完成"}'
            """
        )
        let collector = LogCollector()
        let result = try await fixture.runner(cli: cli).run(
            prompt: "prompt",
            outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
            timeoutSeconds: 5,
            onOutput: { chunk in
                collector.append(chunk)
            }
        )

        #expect(result == #"{"summary":"流式完成"}"#)
        let fullLog = collector.fullText
        #expect(fullLog.contains("第一阶段日志"))
        #expect(fullLog.contains("第二阶段日志"))
        #expect(!fullLog.contains("\u{1B}[32m"))
        #expect(collector.chunkCount >= 2)
    }

    @Test("Codex 非零退出包含 stderr；空输出和超时均报错")
    func codexFailureEmptyOutputAndTimeout() async throws {
        let fixture = try AIAssistFixture()
        defer { fixture.cleanup() }
        let failure = try fixture.makeScript(
            name: "codex-failure",
            body: "echo '模型执行失败' >&2; exit 7"
        )
        await #expect(throws: AIAssistError.codexFailed("退出码 7\n模型执行失败")) {
            _ = try await fixture.runner(cli: failure).run(
                prompt: "prompt",
                outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
                timeoutSeconds: 5
            )
        }

        let empty = try fixture.makeScript(name: "codex-empty", body: "cat >/dev/null; exit 0")
        await #expect(throws: AIAssistError.emptyAIOutput) {
            _ = try await fixture.runner(cli: empty).run(
                prompt: "prompt",
                outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
                timeoutSeconds: 5
            )
        }

        let sleeping = try fixture.makeScript(name: "codex-timeout", body: "exec /bin/sleep 5")
        await #expect(throws: AIAssistError.codexTimeout) {
            _ = try await fixture.runner(cli: sleeping).run(
                prompt: "prompt",
                outputFilePath: fixture.root.appendingPathComponent("fallback.json").path,
                timeoutSeconds: 0.1
            )
        }
    }
}

private struct AIAssistFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Plane2Surge-AIAssistTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func makeScript(name: String, body: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func runner(
        cli: URL,
        extraEnvironment: [String: String] = [:]
    ) -> CodexCLIRunner {
        let baseEnvironment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "PROMPT_CAPTURE": root.appendingPathComponent("prompt.txt").path,
            "ARGUMENTS_CAPTURE": root.appendingPathComponent("arguments.txt").path,
            "FALLBACK_FILE": root.appendingPathComponent("fallback.json").path,
        ]
        let environment = baseEnvironment.merging(extraEnvironment) { _, new in new }
        return CodexCLIRunner(
            executablePath: cli.path,
            environment: environment
        )
    }

    func read(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}

private final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [String] = []

    var chunkCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return chunks.count
    }

    var fullText: String {
        lock.lock()
        defer { lock.unlock() }
        return chunks.joined()
    }

    func append(_ chunk: String) {
        lock.lock()
        chunks.append(chunk)
        lock.unlock()
    }
}
