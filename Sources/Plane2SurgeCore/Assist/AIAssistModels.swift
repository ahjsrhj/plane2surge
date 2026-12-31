import Foundation

public struct AssistNodeItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var originalName: String
    public var protocolName: String
    public var index: Int
    public var isEnabled: Bool
    public var expectedName: String

    public init(
        id: UUID = UUID(),
        originalName: String,
        protocolName: String,
        index: Int,
        isEnabled: Bool = true,
        expectedName: String? = nil
    ) {
        self.id = id
        self.originalName = originalName
        self.protocolName = protocolName
        self.index = index
        self.isEnabled = isEnabled
        self.expectedName = expectedName ?? originalName
    }

    public var isRenamed: Bool {
        expectedName != originalName
    }

    public var hasUserModification: Bool {
        !isEnabled || isRenamed
    }
}

public struct AIAssistRenameRuleDTO: Codable, Sendable, Equatable {
    public var pattern: String
    public var replacement: String
    public var isEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case pattern
        case replacement
        case isEnabled
    }

    public init(pattern: String, replacement: String, isEnabled: Bool = true) {
        self.pattern = pattern
        self.replacement = replacement
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.pattern = try container.decode(String.self, forKey: .pattern)
        self.replacement = try container.decode(String.self, forKey: .replacement)
        self.isEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

public struct AIAssistSuggestedConfig: Codable, Sendable, Equatable {
    public var renameMode: RenameMode?
    public var renameRules: [AIAssistRenameRuleDTO]?
    public var renameScript: String?
    public var excludeKeywords: [String]?
    public var filterUseRegex: Bool?
    public var summary: String?

    public init(
        renameMode: RenameMode? = nil,
        renameRules: [AIAssistRenameRuleDTO]? = nil,
        renameScript: String? = nil,
        excludeKeywords: [String]? = nil,
        filterUseRegex: Bool? = nil,
        summary: String? = nil
    ) {
        self.renameMode = renameMode
        self.renameRules = renameRules
        self.renameScript = renameScript
        self.excludeKeywords = excludeKeywords
        self.filterUseRegex = filterUseRegex
        self.summary = summary
    }
}

public struct AIAssistApplyOutcome: Sendable, Equatable {
    public var updatedSource: SubscriptionSource
    public var appliedRenameMode: RenameMode?
    public var addedExcludeKeywords: [String]
    public var warnings: [String]
    public var summary: String?

    public init(
        updatedSource: SubscriptionSource,
        appliedRenameMode: RenameMode?,
        addedExcludeKeywords: [String],
        warnings: [String] = [],
        summary: String? = nil
    ) {
        self.updatedSource = updatedSource
        self.appliedRenameMode = appliedRenameMode
        self.addedExcludeKeywords = addedExcludeKeywords
        self.warnings = warnings
        self.summary = summary
    }
}

public enum AIAssistError: LocalizedError, Sendable, Equatable {
    case emptySubscriptionURL
    case noNodes
    case codexNotInstalled
    case emptyAIOutput
    case invalidJSON(String)
    case invalidRenameMode
    case missingRenameRules
    case missingRenameScript
    case invalidRenameRegex(pattern: String)
    case invalidRenameScript(String)
    case invalidExcludeRegex(String)
    case codexFailed(String)
    case codexTimeout
    case codexLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptySubscriptionURL:
            return "订阅地址为空，请先填写有效的订阅地址"
        case .noNodes:
            return "订阅中未解析到可用节点，请检查订阅内容或格式"
        case .codexNotInstalled:
            return "未检测到 codex cli，请安装后重试，或复制提示词到外部 AI"
        case .emptyAIOutput:
            return "AI 未返回可识别的配置，请重试或粘贴 JSON 配置"
        case .invalidJSON(let detail):
            return "AI 配置 JSON 解析失败：\(detail)"
        case .invalidRenameMode:
            return "renameMode 只能是 regex、javascript 或 null"
        case .missingRenameRules:
            return "regex 模式必须提供至少一条 renameRules"
        case .missingRenameScript:
            return "javascript 模式必须提供非空 renameScript"
        case .invalidRenameRegex(let pattern):
            return "重命名正则无法编译：\(pattern)"
        case .invalidRenameScript(let detail):
            return "重命名 JS 脚本语法错误：\(detail)"
        case .invalidExcludeRegex(let pattern):
            return "排除过滤正则无法编译：\(pattern)"
        case .codexFailed(let detail):
            return detail.isEmpty ? "codex cli 执行失败" : "codex cli 执行失败：\(detail)"
        case .codexTimeout:
            return "codex cli 执行超时，请重试或改用外部 AI"
        case .codexLaunchFailed(let detail):
            return "无法启动 codex cli：\(detail)"
        }
    }
}

public enum AIAssistPromptOutputMode: Sendable, Equatable {
    case codexCLI(outputFilePath: String)
    case manualJSON
}
