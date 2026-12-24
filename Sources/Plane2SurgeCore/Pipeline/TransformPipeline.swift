import Foundation

public struct SubscriptionPipelineInput: Sendable, Equatable {
    public var source: SubscriptionSource
    public var parseResult: ParseResult
    public var usedCachedResponse: Bool
    public var startedAt: Date
    public var finishedAt: Date?
    public var fetchErrorMessage: String?

    public init(
        source: SubscriptionSource,
        parseResult: ParseResult,
        usedCachedResponse: Bool = false,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        fetchErrorMessage: String? = nil
    ) {
        self.source = source
        self.parseResult = parseResult
        self.usedCachedResponse = usedCachedResponse
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.fetchErrorMessage = fetchErrorMessage
    }
}

public struct TransformPipeline: Sendable {
    public init() {}

    public func run(
        inputs: [SubscriptionPipelineInput],
        config: AppConfig,
        generatedAt: Date = Date()
    ) -> GenerationReport {
        let normalizedConfig = config.normalized()
        let emojiProcessor = EmojiProcessor()
        let filterStage = FilterStage()
        let renameStage = RenameStage()
        let sortStage = SortStage()
        let sanitizer = NameSanitizer()
        let renderer = Surge6Renderer()
        let countryRules = CountryRule.builtInPresets

        var subscriptionOrder: [UUID: Int] = [:]
        for (index, source) in normalizedConfig.subscriptions.enumerated() {
            subscriptionOrder[source.id] = index
        }
        var nextSubscriptionOrder = subscriptionOrder.count
        for input in inputs where subscriptionOrder[input.source.id] == nil {
            subscriptionOrder[input.source.id] = nextSubscriptionOrder
            nextSubscriptionOrder += 1
        }

        var warnings: [String] = []
        var skippedItems: [SkippedNodeItem] = []
        var workingNodes: [WorkingNode] = []
        var fetchSummaries: [SubscriptionFetchSummary] = []
        var sourceNodeCount = 0
        var filteredNodeCount = 0

        for input in inputs {
            let source = input.source
            let prefix = source.groupName.isEmpty ? "订阅" : source.groupName

            for warning in input.parseResult.warnings {
                warnings.append("\(prefix): \(warning)")
            }
            if let fetchError = input.fetchErrorMessage, !fetchError.isEmpty {
                warnings.append("\(prefix): \(fetchError)")
            }

            let rawNodeCount = input.parseResult.nodes.count
            sourceNodeCount += rawNodeCount

            let filterResult = filterStage.filter(
                nodes: input.parseResult.nodes,
                source: source
            )
            filteredNodeCount += filterResult.filteredNodes.count
            for warning in filterResult.warnings {
                warnings.append("\(prefix): \(warning)")
            }
            for filtered in filterResult.filteredNodes {
                skippedItems.append(
                    SkippedNodeItem(
                        sourceID: source.id,
                        groupName: source.groupName,
                        originalName: filtered.node.originalName,
                        stage: "filter",
                        reason: filtered.reason,
                        detail: filtered.detail
                    )
                )
            }

            var acceptedIndex = 0
            for var node in filterResult.keptNodes {
                acceptedIndex += 1
                let originalName = node.originalName
                let stripped = emojiProcessor.stripLeadingEmojis(originalName)
                let renameOutcome = renameStage.rename(
                    name: stripped.strippedText,
                    rules: source.renameRules,
                    groupName: source.groupName,
                    protocolName: node.protocolType.rawValue,
                    index: acceptedIndex
                )
                for warning in renameOutcome.warnings {
                    warnings.append("\(prefix): \(warning)")
                }

                var detectedCountry = emojiProcessor.detectCountry(
                    in: renameOutcome.name,
                    rules: countryRules
                )
                if detectedCountry == nil, let leadingEmoji = stripped.leadingEmoji {
                    detectedCountry = emojiProcessor.detectCountry(
                        in: leadingEmoji,
                        rules: countryRules
                    )
                }

                let composedName = emojiProcessor.composeName(
                    cleanName: renameOutcome.name,
                    originalLeadingEmoji: stripped.leadingEmoji,
                    showCountryEmoji: source.showCountryEmoji,
                    countryRules: countryRules
                )
                node.originalName = composedName

                workingNodes.append(
                    WorkingNode(
                        node: node,
                        originalName: originalName,
                        nameAfterEmojiRemoval: stripped.strippedText,
                        nameAfterRename: renameOutcome.name,
                        appliedRuleIDs: renameOutcome.appliedRuleIDs,
                        notes: renameOutcome.warnings,
                        detectedCountryCode: detectedCountry?.code
                    )
                )
            }

            fetchSummaries.append(
                SubscriptionFetchSummary(
                    sourceID: source.id,
                    groupName: source.groupName,
                    url: source.url,
                    startedAt: input.startedAt,
                    finishedAt: input.finishedAt ?? generatedAt,
                    rawNodeCount: rawNodeCount,
                    acceptedNodeCount: filterResult.keptNodes.count,
                    filteredNodeCount: filterResult.filteredNodes.count,
                    skippedNodeCount: 0,
                    usedCachedResponse: input.usedCachedResponse,
                    errorMessage: input.fetchErrorMessage
                )
            )
        }

        let countryCodeByNodeID = Dictionary(
            workingNodes.compactMap { working -> (UUID, String)? in
                guard let code = working.detectedCountryCode else { return nil }
                return (working.node.id, code)
            },
            uniquingKeysWith: { first, _ in first }
        )

        let sortedNodes = sortStage.sort(
            workingNodes.map(\.node),
            config: normalizedConfig.sortConfig,
            subscriptionOrder: subscriptionOrder,
            countryRules: countryRules,
            countryCodeByNodeID: countryCodeByNodeID
        )

        let workingByNodeID = Dictionary(
            workingNodes.map { ($0.node.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var usedNames = Set<String>()
        var traces: [NodeTransformTrace] = []
        var finalNodes: [ProxyNode] = []

        for sortedNode in sortedNodes {
            guard var working = workingByNodeID[sortedNode.id] else { continue }
            let finalName = sanitizer.sanitizeUnique(
                working.node.originalName,
                usedNames: &usedNames
            )
            working.node.originalName = finalName
            finalNodes.append(working.node)
            traces.append(
                NodeTransformTrace(
                    nodeID: working.node.id,
                    sourceID: working.node.sourceID,
                    originalName: working.originalName,
                    nameAfterEmojiRemoval: working.nameAfterEmojiRemoval,
                    nameAfterRename: working.nameAfterRename,
                    finalName: finalName,
                    appliedRuleIDs: working.appliedRuleIDs,
                    notes: working.notes
                )
            )
        }

        let renderResult = renderer.render(
            nodes: finalNodes,
            includeHeaderTimestamp: normalizedConfig.includeHeaderTimestamp,
            generatedAt: generatedAt
        )
        warnings.append(contentsOf: renderResult.warnings)
        skippedItems.append(contentsOf: renderResult.skippedNodes)

        var skippedBySourceID: [UUID: Int] = [:]
        for skipped in renderResult.skippedNodes {
            if let sourceID = skipped.sourceID {
                skippedBySourceID[sourceID, default: 0] += 1
            }
        }
        for index in fetchSummaries.indices {
            fetchSummaries[index].skippedNodeCount =
                skippedBySourceID[fetchSummaries[index].sourceID] ?? 0
        }

        return GenerationReport(
            generatedAt: generatedAt,
            sourceNodeCount: sourceNodeCount,
            filteredNodeCount: filteredNodeCount,
            generatedNodeCount: renderResult.renderedNodeCount,
            skippedNodeCount: renderResult.skippedNodes.count,
            outputFilePath: normalizedConfig.outputFilePath,
            content: renderResult.content,
            fetchSummaries: fetchSummaries,
            transformTraces: traces,
            skippedItems: skippedItems,
            validation: nil,
            warnings: warnings
        )
    }

    public func run(
        rawInputs: [(SubscriptionSource, String)],
        config: AppConfig,
        generatedAt: Date = Date()
    ) -> GenerationReport {
        let parser = SubscriptionParser()
        let now = Date()
        let inputs = rawInputs.map { source, content in
            SubscriptionPipelineInput(
                source: source,
                parseResult: parser.parse(content: content, source: source),
                usedCachedResponse: false,
                startedAt: now,
                finishedAt: now,
                fetchErrorMessage: nil
            )
        }
        return run(inputs: inputs, config: config, generatedAt: generatedAt)
    }
}

private struct WorkingNode {
    var node: ProxyNode
    var originalName: String
    var nameAfterEmojiRemoval: String
    var nameAfterRename: String
    var appliedRuleIDs: [UUID]
    var notes: [String]
    var detectedCountryCode: String?
}
