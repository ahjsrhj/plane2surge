import Foundation

public struct NodeTransformTrace: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var nodeID: UUID
    public var sourceID: UUID
    public var originalName: String
    public var nameAfterEmojiRemoval: String
    public var nameAfterRename: String
    public var finalName: String
    public var appliedRuleIDs: [UUID]
    public var notes: [String]

    public init(
        id: UUID = UUID(),
        nodeID: UUID,
        sourceID: UUID,
        originalName: String,
        nameAfterEmojiRemoval: String,
        nameAfterRename: String,
        finalName: String,
        appliedRuleIDs: [UUID] = [],
        notes: [String] = []
    ) {
        self.id = id
        self.nodeID = nodeID
        self.sourceID = sourceID
        self.originalName = originalName
        self.nameAfterEmojiRemoval = nameAfterEmojiRemoval
        self.nameAfterRename = nameAfterRename
        self.finalName = finalName
        self.appliedRuleIDs = appliedRuleIDs
        self.notes = notes
    }
}

public struct SubscriptionFetchSummary: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var sourceID: UUID
    public var groupName: String
    public var url: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var rawNodeCount: Int
    public var acceptedNodeCount: Int
    public var filteredNodeCount: Int
    public var skippedNodeCount: Int
    public var usedCachedResponse: Bool
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        sourceID: UUID,
        groupName: String,
        url: String,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        rawNodeCount: Int = 0,
        acceptedNodeCount: Int = 0,
        filteredNodeCount: Int = 0,
        skippedNodeCount: Int = 0,
        usedCachedResponse: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.groupName = groupName
        self.url = url
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.rawNodeCount = rawNodeCount
        self.acceptedNodeCount = acceptedNodeCount
        self.filteredNodeCount = filteredNodeCount
        self.skippedNodeCount = skippedNodeCount
        self.usedCachedResponse = usedCachedResponse
        self.errorMessage = errorMessage
    }
}

public enum ValidationStatus: String, Codable, Sendable {
    case notRun
    case passed
    case failed
}

public struct ValidationResult: Codable, Sendable, Equatable, Hashable {
    public var status: ValidationStatus
    public var checkedAt: Date?
    public var executablePath: String?
    public var exitCode: Int?
    public var standardOutput: String
    public var standardError: String
    public var message: String?

    public static let notRun = ValidationResult()

    public init(
        status: ValidationStatus = .notRun,
        checkedAt: Date? = nil,
        executablePath: String? = nil,
        exitCode: Int? = nil,
        standardOutput: String = "",
        standardError: String = "",
        message: String? = nil
    ) {
        self.status = status
        self.checkedAt = checkedAt
        self.executablePath = executablePath
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.message = message
    }
}

public struct SkippedNodeItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var sourceID: UUID?
    public var groupName: String
    public var originalName: String
    public var stage: String
    public var reason: String
    public var detail: String?

    public init(
        id: UUID = UUID(),
        sourceID: UUID? = nil,
        groupName: String,
        originalName: String,
        stage: String,
        reason: String,
        detail: String? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.groupName = groupName
        self.originalName = originalName
        self.stage = stage
        self.reason = reason
        self.detail = detail
    }
}

public struct GenerationReport: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var generatedAt: Date
    public var sourceNodeCount: Int
    public var filteredNodeCount: Int
    public var generatedNodeCount: Int
    public var skippedNodeCount: Int
    public var outputFilePath: String?
    public var content: String
    public var fetchSummaries: [SubscriptionFetchSummary]
    public var transformTraces: [NodeTransformTrace]
    public var skippedItems: [SkippedNodeItem]
    public var validation: ValidationResult?
    public var warnings: [String]

    public init(
        id: UUID = UUID(),
        generatedAt: Date = Date(),
        sourceNodeCount: Int = 0,
        filteredNodeCount: Int = 0,
        generatedNodeCount: Int = 0,
        skippedNodeCount: Int = 0,
        outputFilePath: String? = nil,
        content: String = "",
        fetchSummaries: [SubscriptionFetchSummary] = [],
        transformTraces: [NodeTransformTrace] = [],
        skippedItems: [SkippedNodeItem] = [],
        validation: ValidationResult? = nil,
        warnings: [String] = []
    ) {
        self.id = id
        self.generatedAt = generatedAt
        self.sourceNodeCount = sourceNodeCount
        self.filteredNodeCount = filteredNodeCount
        self.generatedNodeCount = generatedNodeCount
        self.skippedNodeCount = skippedNodeCount
        self.outputFilePath = outputFilePath
        self.content = content
        self.fetchSummaries = fetchSummaries
        self.transformTraces = transformTraces
        self.skippedItems = skippedItems
        self.validation = validation
        self.warnings = warnings
    }
}
