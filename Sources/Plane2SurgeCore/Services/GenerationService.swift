import Foundation

public struct SaveReloadOutcome: Sendable, Equatable {
    public var writtenPath: String
    public var backup: BackupEntry?
    public var reloadResult: ValidationResult?
    public var didReload: Bool

    public init(
        writtenPath: String,
        backup: BackupEntry? = nil,
        reloadResult: ValidationResult? = nil,
        didReload: Bool = false
    ) {
        self.writtenPath = writtenPath
        self.backup = backup
        self.reloadResult = reloadResult
        self.didReload = didReload
    }
}

public struct GenerationService: Sendable {
    private let cliRunner: SurgeCLIRunner
    private let profileWriter: ProfileWriter
    private let fetcherConfiguration: SubscriptionFetcher.Configuration
    private let session: URLSession?

    public init(
        cliRunner: SurgeCLIRunner = SurgeCLIRunner(),
        profileWriter: ProfileWriter = ProfileWriter(),
        fetcherConfiguration: SubscriptionFetcher.Configuration = .default,
        session: URLSession? = nil
    ) {
        self.cliRunner = cliRunner
        self.profileWriter = profileWriter
        self.fetcherConfiguration = fetcherConfiguration
        self.session = session
    }

    public func generatePreview(
        config: AppConfig,
        allowCachedFallback: Bool = true
    ) async -> GenerationReport {
        let normalized = config.normalized()
        let enabledSources = normalized.subscriptions.filter(\.isEnabled)

        var fetchConfiguration = fetcherConfiguration
        fetchConfiguration.fallbackToCacheOnFailure = allowCachedFallback
        fetchConfiguration.defaultUserAgent = normalized.defaultUserAgent
        let fetcher = SubscriptionFetcher(
            configuration: fetchConfiguration,
            session: session
        )

        let startedAt = Date()
        let outcomes = await fetcher.fetchAll(sources: enabledSources)
        let finishedAt = Date()
        let parser = SubscriptionParser()

        var inputs: [SubscriptionPipelineInput] = []
        inputs.reserveCapacity(outcomes.count)

        for (index, outcome) in outcomes.enumerated() {
            let source: SubscriptionSource
            if index < enabledSources.count {
                source = enabledSources[index]
            } else if let matched = enabledSources.first(where: {
                $0.id == outcome.sourceID
            }) {
                source = matched
            } else {
                continue
            }

            switch outcome.result {
            case .success(let fetched):
                let parseResult = parser.parse(
                    content: fetched.content,
                    source: source
                )
                inputs.append(
                    SubscriptionPipelineInput(
                        source: source,
                        parseResult: parseResult,
                        usedCachedResponse: fetched.usedCachedResponse,
                        startedAt: startedAt,
                        finishedAt: finishedAt,
                        fetchErrorMessage: nil
                    )
                )
            case .failure(let error):
                inputs.append(
                    SubscriptionPipelineInput(
                        source: source,
                        parseResult: ParseResult(
                            format: .unknown,
                            nodes: [],
                            warnings: []
                        ),
                        usedCachedResponse: false,
                        startedAt: startedAt,
                        finishedAt: finishedAt,
                        fetchErrorMessage: "订阅拉取失败：\(error.localizedDescription)"
                    )
                )
            }
        }

        var report = TransformPipeline().run(
            inputs: inputs,
            config: normalized
        )
        if enabledSources.isEmpty {
            report.warnings.append("没有启用的订阅")
        }
        report.validation = await cliRunner.validateProxyDconf(
            report.content,
            cliPath: normalized.surgeCLIPath
        )
        return report
    }

    public func generateFromRawInputs(
        _ inputs: [(SubscriptionSource, String)],
        config: AppConfig,
        runCLIValidation: Bool = true
    ) async -> GenerationReport {
        let normalized = config.normalized()
        let parser = SubscriptionParser()
        let now = Date()
        let pipelineInputs = inputs.map { source, content in
            SubscriptionPipelineInput(
                source: source,
                parseResult: parser.parse(content: content, source: source),
                usedCachedResponse: false,
                startedAt: now,
                finishedAt: now,
                fetchErrorMessage: nil
            )
        }

        var report = TransformPipeline().run(
            inputs: pipelineInputs,
            config: normalized,
            generatedAt: now
        )
        if inputs.isEmpty {
            report.warnings.append("没有可转换的订阅输入")
        }

        if runCLIValidation {
            report.validation = await cliRunner.validateProxyDconf(
                report.content,
                cliPath: normalized.surgeCLIPath
            )
        } else {
            report.validation = .notRun
        }
        return report
    }

    public func saveAndReload(
        content: String,
        config: AppConfig,
        shouldReload: Bool
    ) async throws -> SaveReloadOutcome {
        let normalized = config.normalized()
        let backup = try profileWriter.writeAtomic(
            content: content,
            to: normalized.outputFilePath,
            maxBackupCount: normalized.maxBackupCount
        )

        var reloadResult: ValidationResult?
        if shouldReload {
            reloadResult = await cliRunner.reload(
                cliPath: normalized.surgeCLIPath
            )
        }

        return SaveReloadOutcome(
            writtenPath: normalized.outputFilePath,
            backup: backup,
            reloadResult: reloadResult,
            didReload: shouldReload
        )
    }
}
