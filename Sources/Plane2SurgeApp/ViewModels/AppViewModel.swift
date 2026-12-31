import Combine
import Foundation
import Plane2SurgeCore

enum SidebarSelection: Hashable {
    case subscription(UUID)
    case sort
    case settings
}

enum PreviewCLIState: Equatable {
    case passed
    case failed
    case unavailable
    case notRun
}

enum SaveOperationStatus: Equatable {
    case idle
    case saved(
        path: String,
        backup: BackupEntry?,
        didReload: Bool,
        reloadResult: ValidationResult?
    )
    case failed(String)
}

enum BackupOperationStatus: Equatable {
    case restored(backupName: String, targetPath: String)
    case failed(String)
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var config: AppConfig {
        didSet {
            guard !isInitializing else {
                return
            }

            if oldValue.surgeCLIPath != config.surgeCLIPath {
                refreshCLIStatus()
            }
            schedulePersistence()
        }
    }

    @Published var selection: SidebarSelection
    @Published private(set) var isGenerating = false
    @Published var isPreviewPresented = false
    @Published private(set) var previewReport: GenerationReport?
    @Published private(set) var previewDiff: ProfileDiffResult?
    @Published private(set) var previewHasExistingOutputFile = false
    @Published private(set) var isSaving = false
    @Published private(set) var saveStatus: SaveOperationStatus = .idle
    @Published private(set) var backups: [BackupEntry] = []
    @Published private(set) var isSurgeCLIAvailable: Bool
    @Published private(set) var isRestoringBackup = false
    @Published private(set) var backupStatus: BackupOperationStatus?
    @Published private(set) var persistenceError: String?

    private let store: ConfigStore
    private let generationService: GenerationService
    private let profileWriter: ProfileWriter
    private let cliRunner: SurgeCLIRunner
    private let renameStage: RenameStage
    private let nodeLoader: any SubscriptionNodeLoading
    private let codexRunner: any CodexCLIRunning
    private let promptBuilder: AIAssistPromptBuilder
    private let configApplier: any AIAssistConfigApplying
    private var persistenceTask: Task<Void, Never>?
    private var hasPendingPersistence = false
    private var isInitializing = true

    init(
        store: ConfigStore = ConfigStore(),
        generationService: GenerationService = GenerationService(),
        profileWriter: ProfileWriter = ProfileWriter(),
        cliRunner: SurgeCLIRunner = SurgeCLIRunner(),
        nodeLoader: any SubscriptionNodeLoading = SubscriptionNodeLoader(),
        codexRunner: any CodexCLIRunning = CodexCLIRunner(),
        promptBuilder: AIAssistPromptBuilder = AIAssistPromptBuilder(),
        configApplier: any AIAssistConfigApplying = AIAssistConfigApplier()
    ) {
        let loadedConfig = store.load()

        self.store = store
        self.generationService = generationService
        self.profileWriter = profileWriter
        self.cliRunner = cliRunner
        self.renameStage = RenameStage()
        self.nodeLoader = nodeLoader
        self.codexRunner = codexRunner
        self.promptBuilder = promptBuilder
        self.configApplier = configApplier
        self.config = loadedConfig
        self.selection = .subscription(
            loadedConfig.subscriptions.first?.id ?? SubscriptionSource.defaultID
        )
        self.isSurgeCLIAvailable = cliRunner.isCLIAvailable(
            at: Self.expandedPath(loadedConfig.surgeCLIPath)
        )
        self.backups = profileWriter.listBackups()
        self.isInitializing = false
    }

    var canDeleteSelectedSubscription: Bool {
        guard config.subscriptions.count > 1 else {
            return false
        }
        guard case .subscription(let id) = selection else {
            return false
        }
        return config.subscriptions.contains { $0.id == id }
    }

    var previewCLIState: PreviewCLIState {
        guard let validation = previewReport?.validation else {
            return .notRun
        }

        switch validation.status {
        case .passed:
            return .passed
        case .notRun:
            return .notRun
        case .failed:
            let executablePath = validation.executablePath ?? config.surgeCLIPath
            return cliRunner.isCLIAvailable(
                at: Self.expandedPath(executablePath)
            )
                ? .failed
                : .unavailable
        }
    }

    func subscription(id: UUID) -> SubscriptionSource? {
        config.subscriptions.first { $0.id == id }
    }

    func updateSubscription(
        id: UUID,
        _ update: (inout SubscriptionSource) -> Void
    ) {
        guard let index = config.subscriptions.firstIndex(where: { $0.id == id }) else {
            return
        }

        var updatedConfig = config
        update(&updatedConfig.subscriptions[index])
        config = updatedConfig
    }

    func setSubscriptionEnabled(id: UUID, isEnabled: Bool) {
        updateSubscription(id: id) { subscription in
            subscription.isEnabled = isEnabled
        }
    }

    func addSubscription() {
        var updatedConfig = config
        let existingNames = Set(updatedConfig.subscriptions.map(\.groupName))
        var number = updatedConfig.subscriptions.count + 1
        while existingNames.contains("订阅 \(number)") {
            number += 1
        }

        var newSubscription = SubscriptionSource.makeDefault(
            groupName: "订阅 \(number)"
        )
        if !updatedConfig.defaultUserAgent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        {
            newSubscription.userAgent = updatedConfig.defaultUserAgent
        }

        updatedConfig.subscriptions.append(newSubscription)
        config = updatedConfig
        selection = .subscription(newSubscription.id)
    }

    func deleteSubscription(id: UUID) {
        guard config.subscriptions.count > 1,
              let index = config.subscriptions.firstIndex(where: { $0.id == id })
        else {
            return
        }

        var updatedConfig = config
        updatedConfig.subscriptions.remove(at: index)
        config = updatedConfig

        if case .subscription(let selectedID) = selection, selectedID == id {
            let nextIndex = min(index, updatedConfig.subscriptions.count - 1)
            selection = .subscription(updatedConfig.subscriptions[nextIndex].id)
        }
    }

    func deleteSelectedSubscription() {
        guard canDeleteSelectedSubscription,
              case .subscription(let id) = selection
        else {
            return
        }
        deleteSubscription(id: id)
    }

    func moveSubscriptions(fromOffsets: IndexSet, toOffset: Int) {
        guard config.subscriptions.count > 1 else {
            return
        }

        var updatedConfig = config
        updatedConfig.subscriptions.move(
            fromOffsets: fromOffsets,
            toOffset: toOffset
        )
        config = updatedConfig
    }

    func ensureSelectionIsValid() {
        guard case .subscription(let id) = selection,
              !config.subscriptions.contains(where: { $0.id == id })
        else {
            return
        }

        selection = .subscription(
            config.subscriptions.first?.id ?? SubscriptionSource.defaultID
        )
    }

    func refreshCLIStatus() {
        isSurgeCLIAvailable = cliRunner.isCLIAvailable(
            at: Self.expandedPath(config.surgeCLIPath)
        )
    }

    func generatePreview() async {
        guard !isGenerating else {
            return
        }

        isGenerating = true
        saveStatus = .idle
        defer {
            isGenerating = false
        }

        let configSnapshot = resolvedIOConfig(config)
        let report = await generationService.generatePreview(config: configSnapshot)
        guard !Task.isCancelled else {
            return
        }

        let existingContent = profileWriter.readExistingContent(
            at: configSnapshot.outputFilePath
        )
        let diff = ProfileDiff.compare(
            old: existingContent ?? "",
            new: report.content
        )

        previewReport = report
        previewHasExistingOutputFile = existingContent != nil
        previewDiff = diff
        saveStatus = .idle

        var latestConfig = config
        for summary in report.fetchSummaries {
            guard
                let index = latestConfig.subscriptions.firstIndex(where: {
                    $0.id == summary.sourceID
                })
            else {
                continue
            }
            latestConfig.subscriptions[index].lastFetchDate =
                summary.finishedAt ?? report.generatedAt
            latestConfig.subscriptions[index].lastNodeCount =
                summary.acceptedNodeCount
        }
        if latestConfig != config {
            config = latestConfig
        }

        isPreviewPresented = true
    }

    func savePreview(shouldReload: Bool) async {
        guard !isSaving, let report = previewReport else {
            return
        }

        let trimmedOutputPath = config.outputFilePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputPath.isEmpty else {
            saveStatus = .failed("输出文件路径不能为空。")
            return
        }

        let saveConfig = resolvedIOConfig(config)

        isSaving = true
        defer {
            isSaving = false
        }

        do {
            let outcome = try await generationService.saveAndReload(
                content: report.content,
                config: saveConfig,
                shouldReload: shouldReload
            )
            saveStatus = .saved(
                path: outcome.writtenPath,
                backup: outcome.backup,
                didReload: outcome.didReload,
                reloadResult: outcome.reloadResult
            )
            refreshBackups()
        } catch {
            saveStatus = .failed(error.localizedDescription)
        }
    }

    func refreshBackups() {
        backups = profileWriter.listBackups()
    }

    func restoreBackup(_ backup: BackupEntry) {
        guard !isRestoringBackup else {
            return
        }

        let trimmedOutputPath = config.outputFilePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputPath.isEmpty else {
            backupStatus = .failed("输出文件路径不能为空。")
            return
        }

        let targetPath = Self.expandedPath(trimmedOutputPath)
        isRestoringBackup = true
        defer {
            isRestoringBackup = false
        }

        do {
            try profileWriter.restore(
                backup: backup,
                to: targetPath,
                maxBackupCount: config.maxBackupCount
            )
            backupStatus = .restored(
                backupName: backup.fileName,
                targetPath: targetPath
            )
            refreshBackups()
        } catch {
            backupStatus = .failed(error.localizedDescription)
        }
    }

    func previewRename(
        sampleName: String,
        source: SubscriptionSource,
        index: Int = 2
    ) -> RenamePreviewResult {
        renameStage.previewRename(
            sampleName: sampleName,
            source: source,
            index: index,
            countryRules: CountryRule.builtInPresets
        )
    }

    func loadAssistNodes(
        for source: SubscriptionSource
    ) async throws -> [AssistNodeItem] {
        try await nodeLoader.loadNodes(for: source)
    }

    func isCodexCLIInstalled() async -> Bool {
        await codexRunner.isInstalled()
    }

    func buildManualAssistPrompt(
        nodes: [AssistNodeItem],
        source: SubscriptionSource
    ) -> String {
        promptBuilder.buildPrompt(
            nodes: nodes,
            source: source,
            outputMode: .manualJSON
        )
    }

    func runCodexAssistAndApply(
        nodes: [AssistNodeItem],
        source: SubscriptionSource,
        onLogOutput: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> AIAssistApplyOutcome {
        let outputFilePath = "/tmp/plane2surge-ai-assist-\(UUID().uuidString).json"
        let prompt = promptBuilder.buildPrompt(
            nodes: nodes,
            source: source,
            outputMode: .codexCLI(outputFilePath: outputFilePath)
        )
        let outputHandler: (@Sendable (String) -> Void)? = onLogOutput.map { handler in
            { @Sendable chunk in
                Task { @MainActor in
                    handler(chunk)
                }
            }
        }
        let output = try await codexRunner.run(
            prompt: prompt,
            outputFilePath: outputFilePath,
            timeoutSeconds: 180,
            onOutput: outputHandler
        )
        try Task.checkCancellation()
        return try applyAssistOutput(
            output,
            to: source
        )
    }

    func applyManualAssistJSON(
        _ text: String,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome {
        try applyAssistOutput(text, to: source)
    }

    private func applyAssistOutput(
        _ text: String,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome {
        let currentSource = subscription(id: source.id) ?? source
        let outcome = try configApplier.parseAndApply(text, to: currentSource)
        updateSubscription(id: source.id) { subscription in
            subscription = outcome.updatedSource
        }
        return outcome
    }

    func flushPendingConfig() {
        guard hasPendingPersistence else {
            return
        }

        persistenceTask?.cancel()
        do {
            try store.save(config.normalized())
            hasPendingPersistence = false
            persistenceError = nil
        } catch {
            persistenceError = "配置保存失败：\(error.localizedDescription)"
        }
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        hasPendingPersistence = true
        let snapshot = config.normalized()
        let store = store

        persistenceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }

            do {
                try store.save(snapshot)
                self?.persistenceError = nil
                if self?.config.normalized() == snapshot {
                    self?.hasPendingPersistence = false
                }
            } catch {
                self?.persistenceError =
                    "配置保存失败：\(error.localizedDescription)"
            }
        }
    }

    private func resolvedIOConfig(_ config: AppConfig) -> AppConfig {
        var resolved = config.normalized()

        let outputPath = Self.expandedPath(resolved.outputFilePath)
        if !outputPath.isEmpty {
            resolved.outputFilePath = outputPath
        }

        let cliPath = Self.expandedPath(resolved.surgeCLIPath)
        if !cliPath.isEmpty {
            resolved.surgeCLIPath = cliPath
        }

        return resolved
    }

    private static func expandedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        return (trimmed as NSString).expandingTildeInPath
    }
}
