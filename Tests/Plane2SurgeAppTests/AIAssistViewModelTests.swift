import Foundation
import Plane2SurgeCore
import Testing

@testable import Plane2SurgeApp

@MainActor
@Suite("辅助配置 ViewModel")
struct AIAssistViewModelTests {
    @Test("Codex 已安装时生成配置、更新订阅并持久化")
    func codexInstalledAppliesAndPersists() async throws {
        let sourceID = UUID()
        let source = SubscriptionSource(
            id: sourceID,
            groupName: "Codex 测试",
            url: "https://example.com/sub",
            showCountryEmoji: true,
            renameMode: .javascript,
            renameRules: [
                RenameRule(pattern: "old", replacement: "保留"),
            ],
            renameScript: "return name;",
            filter: FilterConfig(
                excludeKeywords: ["已有词"],
                useRegex: false
            )
        )
        let nodes = makeNodes()
        var modifiedNodes = nodes
        modifiedNodes[0].expectedName = "香港专线"
        modifiedNodes[1].isEnabled = false

        let codexOutput = #"""
        {
          "renameMode": "regex",
          "renameRules": [{"pattern": "(.+)-old", "replacement": "$1-new"}],
          "renameScript": null,
          "excludeKeywords": ["过期"],
          "filterUseRegex": false,
          "summary": "Codex 已整理"
        }
        """#
        let loader = MockSubscriptionNodeLoader(nodes: nodes)
        let codexRunner = MockCodexCLIRunner(
            installed: true,
            result: .success(codexOutput),
            streamedLogs: ["开始分析节点...\n", "已生成规则。\n"]
        )
        let configApplier = SpyConfigApplier()
        let (viewModel, store, rootURL) = try makeViewModel(
            source: source,
            nodeLoader: loader,
            codexRunner: codexRunner,
            configApplier: configApplier
        )
        defer {
            viewModel.flushPendingConfig()
            try? FileManager.default.removeItem(at: rootURL)
        }

        let loadedNodes = try await viewModel.loadAssistNodes(for: source)
        #expect(loadedNodes == nodes)
        let loadedSourceIDs = await loader.loadedSources
        #expect(loadedSourceIDs == [sourceID])
        #expect(await viewModel.isCodexCLIInstalled())

        var receivedLogs: [String] = []
        let outcome = try await viewModel.runCodexAssistAndApply(
            nodes: modifiedNodes,
            source: source,
            onLogOutput: { chunk in
                receivedLogs.append(chunk)
            }
        )
        await Task.yield()
        #expect(receivedLogs.joined() == "开始分析节点...\n已生成规则。\n")

        let calls = await codexRunner.calls
        #expect(calls.count == 1)
        let call = try #require(calls.first)
        #expect(call.timeoutSeconds == 180)
        #expect(call.outputFilePath.hasPrefix("/tmp/plane2surge-ai-assist-"))
        #expect(call.outputFilePath.hasSuffix(".json"))
        #expect(call.prompt.contains(call.outputFilePath))
        #expect(call.prompt.contains("香港 01 -> 香港专线"))
        #expect(call.prompt.contains("日本 02"))
        #expect(call.prompt.contains("当前已有排除关键词：已有词"))

        #expect(outcome.appliedRenameMode == .regex)
        #expect(outcome.addedExcludeKeywords == ["过期"])
        #expect(outcome.summary == "Codex 已整理")
        #expect(configApplier.invocationCount == 1)

        let updated = try #require(viewModel.subscription(id: sourceID))
        #expect(updated.renameMode == .regex)
        #expect(updated.renameRules.count == 1)
        #expect(updated.renameRules[0].pattern == "(.+)-old")
        #expect(updated.renameRules[0].replacement == "$1-new")
        #expect(updated.renameRules[0].isEnabled)
        #expect(updated.renameScript == "return name;")
        #expect(updated.filter.excludeKeywords == ["已有词", "过期"])
        #expect(!updated.filter.useRegex)

        viewModel.flushPendingConfig()
        let persisted = try #require(
            store.load().subscriptions.first { $0.id == sourceID }
        )
        #expect(persisted == updated)
    }

    @Test("Codex 未安装时生成手动提示词并识别应用 JSON")
    func codexUnavailableBuildsManualPromptAndApplies() async throws {
        let sourceID = UUID()
        let source = SubscriptionSource(
            id: sourceID,
            groupName: "手动测试",
            url: "https://example.com/sub",
            renameMode: .regex,
            renameRules: [
                RenameRule(pattern: "keep", replacement: "keep"),
            ],
            renameScript: "return name;",
            filter: FilterConfig(
                excludeKeywords: ["已有词"],
                useRegex: false
            )
        )
        let nodes = makeNodes()
        var modifiedNodes = nodes
        modifiedNodes[0].expectedName = "香港专线"
        modifiedNodes[2].isEnabled = false

        let loader = MockSubscriptionNodeLoader(nodes: nodes)
        let codexRunner = MockCodexCLIRunner(
            installed: false,
            result: .success("不应调用")
        )
        let configApplier = SpyConfigApplier()
        let (viewModel, store, rootURL) = try makeViewModel(
            source: source,
            nodeLoader: loader,
            codexRunner: codexRunner,
            configApplier: configApplier
        )
        defer {
            viewModel.flushPendingConfig()
            try? FileManager.default.removeItem(at: rootURL)
        }

        #expect(!(await viewModel.isCodexCLIInstalled()))

        let prompt = viewModel.buildManualAssistPrompt(
            nodes: modifiedNodes,
            source: source
        )
        #expect(prompt.contains("过期专用"))
        #expect(prompt.contains("香港 01 -> 香港专线"))
        #expect(prompt.contains("当前已有排除关键词：已有词"))
        #expect(prompt.contains("当前 filterUseRegex：false"))
        #expect(prompt.contains("只输出一个可直接复制的"))

        let manualJSON = #"""
        {
          "renameMode": "javascript",
          "renameRules": null,
          "renameScript": "return name + \"-AI\";",
          "excludeKeywords": ["过期"],
          "filterUseRegex": true,
          "summary": "手动配置已应用"
        }
        """#
        let outcome = try viewModel.applyManualAssistJSON(
            manualJSON,
            to: source
        )

        #expect(outcome.appliedRenameMode == .javascript)
        #expect(outcome.addedExcludeKeywords == ["过期"])
        #expect(outcome.summary == "手动配置已应用")
        #expect(configApplier.invocationCount == 1)

        let updated = try #require(viewModel.subscription(id: sourceID))
        #expect(updated.renameMode == .javascript)
        #expect(updated.renameScript == #"return name + "-AI";"#)
        #expect(updated.renameRules == source.renameRules)
        #expect(updated.filter.excludeKeywords == ["已有词", "过期"])
        #expect(updated.filter.useRegex)

        viewModel.flushPendingConfig()
        let persisted = try #require(
            store.load().subscriptions.first { $0.id == sourceID }
        )
        #expect(persisted == updated)
        #expect(await codexRunner.calls.isEmpty)
    }

    @Test("Codex 失败或非法 JSON 不破坏原订阅")
    func failuresPreserveOriginalSubscription() async throws {
        let sourceID = UUID()
        let source = SubscriptionSource(
            id: sourceID,
            groupName: "异常测试",
            url: "https://example.com/sub",
            renameMode: .regex,
            renameRules: [
                RenameRule(pattern: "(.+)", replacement: "$1"),
            ],
            renameScript: "return name;",
            filter: FilterConfig(
                excludeKeywords: ["已有词"],
                useRegex: false
            )
        )
        let nodes = makeNodes()
        var modifiedNodes = nodes
        modifiedNodes[2].isEnabled = false

        let loader = MockSubscriptionNodeLoader(nodes: nodes)
        let failedCodex = MockCodexCLIRunner(
            installed: true,
            result: .failure(.codexFailed("模拟失败"))
        )
        let (viewModel, store, rootURL) = try makeViewModel(
            source: source,
            nodeLoader: loader,
            codexRunner: failedCodex
        )
        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        await #expect(throws: AIAssistError.codexFailed("模拟失败")) {
            _ = try await viewModel.runCodexAssistAndApply(
                nodes: modifiedNodes,
                source: source
            )
        }
        #expect(viewModel.subscription(id: sourceID) == source)

        #expect(throws: AIAssistError.self) {
            try viewModel.applyManualAssistJSON("{非法 JSON", to: source)
        }
        #expect(viewModel.subscription(id: sourceID) == source)

        let invalidOutputCodex = MockCodexCLIRunner(
            installed: true,
            result: .success("不是 JSON")
        )
        let invalidOutputViewModel = AppViewModel(
            store: store,
            profileWriter: ProfileWriter(
                backupDirectory: rootURL.appendingPathComponent(
                    "backups",
                    isDirectory: true
                )
            ),
            nodeLoader: loader,
            codexRunner: invalidOutputCodex,
            promptBuilder: AIAssistPromptBuilder(),
            configApplier: SpyConfigApplier()
        )

        await #expect(throws: AIAssistError.self) {
            _ = try await invalidOutputViewModel.runCodexAssistAndApply(
                nodes: modifiedNodes,
                source: source
            )
        }
        #expect(invalidOutputViewModel.subscription(id: sourceID) == source)

        let persisted = try #require(
            store.load().subscriptions.first { $0.id == sourceID }
        )
        #expect(persisted == source)
    }

    private func makeNodes() -> [AssistNodeItem] {
        [
            AssistNodeItem(
                originalName: "香港 01",
                protocolName: "ss",
                index: 1
            ),
            AssistNodeItem(
                originalName: "日本 02",
                protocolName: "vless",
                index: 2
            ),
            AssistNodeItem(
                originalName: "过期专用",
                protocolName: "ss",
                index: 3
            ),
        ]
    }

    private func makeViewModel(
        source: SubscriptionSource,
        nodeLoader: any SubscriptionNodeLoading,
        codexRunner: any CodexCLIRunning,
        configApplier: any AIAssistConfigApplying = AIAssistConfigApplier()
    ) throws -> (
        viewModel: AppViewModel,
        store: ConfigStore,
        rootURL: URL
    ) {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Plane2SurgeAIAssistTests-\(UUID().uuidString)",
                isDirectory: true
            )
        let store = ConfigStore(
            fileURL: rootURL.appendingPathComponent("config.json")
        )
        try store.save(AppConfig(subscriptions: [source]))
        let profileWriter = ProfileWriter(
            backupDirectory: rootURL.appendingPathComponent(
                "backups",
                isDirectory: true
            )
        )
        let viewModel = AppViewModel(
            store: store,
            profileWriter: profileWriter,
            nodeLoader: nodeLoader,
            codexRunner: codexRunner,
            promptBuilder: AIAssistPromptBuilder(),
            configApplier: configApplier
        )
        return (viewModel, store, rootURL)
    }
}

private actor MockSubscriptionNodeLoader: SubscriptionNodeLoading {
    private let result: Result<[AssistNodeItem], AIAssistError>
    private(set) var loadedSources: [UUID] = []

    init(nodes: [AssistNodeItem]) {
        self.result = .success(nodes)
    }

    func loadNodes(
        for source: SubscriptionSource
    ) async throws -> [AssistNodeItem] {
        loadedSources.append(source.id)
        return try result.get()
    }
}

private actor MockCodexCLIRunner: CodexCLIRunning {
    struct Call: Sendable, Equatable {
        let prompt: String
        let outputFilePath: String
        let timeoutSeconds: TimeInterval
    }

    private let installed: Bool
    private let result: Result<String, AIAssistError>
    private let streamedLogs: [String]
    private(set) var calls: [Call] = []

    init(
        installed: Bool,
        result: Result<String, AIAssistError>,
        streamedLogs: [String] = []
    ) {
        self.installed = installed
        self.result = result
        self.streamedLogs = streamedLogs
    }

    func isInstalled() async -> Bool {
        installed
    }

    func run(
        prompt: String,
        outputFilePath: String,
        timeoutSeconds: TimeInterval,
        onOutput: (@Sendable (String) -> Void)?
    ) async throws -> String {
        calls.append(
            Call(
                prompt: prompt,
                outputFilePath: outputFilePath,
                timeoutSeconds: timeoutSeconds
            )
        )
        for chunk in streamedLogs {
            onOutput?(chunk)
        }
        return try result.get()
    }
}

private final class SpyConfigApplier: AIAssistConfigApplying, @unchecked Sendable {
    private let wrapped = AIAssistConfigApplier()
    private let lock = NSLock()
    private var invocationCountStorage = 0

    var invocationCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return invocationCountStorage
    }

    func parseAndApply(
        _ text: String,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome {
        lock.lock()
        invocationCountStorage += 1
        lock.unlock()
        return try wrapped.parseAndApply(text, to: source)
    }
}
