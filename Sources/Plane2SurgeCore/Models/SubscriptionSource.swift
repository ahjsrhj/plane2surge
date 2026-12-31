import Foundation

public enum RenameMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case regex
    case javascript

    public var id: String { rawValue }
}

public struct RenameRule: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var pattern: String
    public var replacement: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        pattern: String,
        replacement: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.pattern = pattern
        self.replacement = replacement
        self.isEnabled = isEnabled
    }

    public static let userExample = RenameRule(
        pattern: #"(.+)(\d\d).+"#,
        replacement: "$1$2[{groupName}]"
    )
}

public struct FilterConfig: Codable, Sendable, Equatable, Hashable {
    public var includeKeywords: [String]
    public var excludeKeywords: [String]
    public var useRegex: Bool

    public static let commonJunkExcludeKeywords = [
        "剩余流量",
        "套餐到期",
        "官网",
        "过期",
        "重置",
        "流量重置",
        "到期时间",
        "续费",
        "客服",
        "群组",
        "防失联",
        "最新地址",
        "订阅地址",
        "更新通知",
        "公告",
        "套餐",
        "频道",
        "会员",
    ]

    public static var `default`: FilterConfig {
        FilterConfig()
    }

    public init(
        includeKeywords: [String] = [],
        excludeKeywords: [String] = FilterConfig.commonJunkExcludeKeywords,
        useRegex: Bool = false
    ) {
        self.includeKeywords = includeKeywords
        self.excludeKeywords = excludeKeywords
        self.useRegex = useRegex
    }
}

public struct SubscriptionSource: Identifiable, Codable, Sendable, Equatable, Hashable {
    public static let defaultID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    public var id: UUID
    public var groupName: String
    public var url: String
    public var isEnabled: Bool
    public var userAgent: String
    public var showCountryEmoji: Bool
    public var renameMode: RenameMode
    public var renameRules: [RenameRule]
    public var renameScript: String
    public var filter: FilterConfig
    public var lastFetchDate: Date?
    public var lastNodeCount: Int

    public static var `default`: SubscriptionSource {
        SubscriptionSource(id: defaultID)
    }

    public static var userExampleRenameRules: [RenameRule] {
        [.userExample]
    }

    public static let userExampleRenameScript = """
    // 可用变量：name、originalName、leadingEmoji、groupName、protocol、index、index2
    // 使用 return 返回节点名，国家 Emoji 会在此之后统一处理。
    return `${name}[${groupName}]`;
    """

    public init(
        id: UUID = UUID(),
        groupName: String = "默认订阅",
        url: String = "",
        isEnabled: Bool = true,
        userAgent: String = AppConfig.defaultUserAgent,
        showCountryEmoji: Bool = true,
        renameMode: RenameMode = .regex,
        renameRules: [RenameRule] = [],
        renameScript: String = "",
        filter: FilterConfig = .default,
        lastFetchDate: Date? = nil,
        lastNodeCount: Int = 0
    ) {
        self.id = id
        self.groupName = groupName
        self.url = url
        self.isEnabled = isEnabled
        self.userAgent = userAgent
        self.showCountryEmoji = showCountryEmoji
        self.renameMode = renameMode
        self.renameRules = renameRules
        self.renameScript = renameScript
        self.filter = filter
        self.lastFetchDate = lastFetchDate
        self.lastNodeCount = lastNodeCount
    }

    public static func makeDefault(
        groupName: String = "默认订阅",
        url: String = ""
    ) -> SubscriptionSource {
        SubscriptionSource(groupName: groupName, url: url)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case groupName
        case url
        case isEnabled
        case userAgent
        case showCountryEmoji
        case renameMode
        case renameRules
        case renameScript
        case filter
        case lastFetchDate
        case lastNodeCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.groupName =
            try container.decodeIfPresent(String.self, forKey: .groupName) ?? "默认订阅"
        self.url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.isEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.userAgent =
            try container.decodeIfPresent(String.self, forKey: .userAgent)
            ?? AppConfig.defaultUserAgent
        self.showCountryEmoji =
            try container.decodeIfPresent(Bool.self, forKey: .showCountryEmoji) ?? true
        if let mode = try? container.decode(RenameMode.self, forKey: .renameMode) {
            self.renameMode = mode
        } else {
            self.renameMode = .regex
        }
        self.renameRules =
            try container.decodeIfPresent([RenameRule].self, forKey: .renameRules) ?? []
        self.renameScript =
            try container.decodeIfPresent(String.self, forKey: .renameScript) ?? ""
        self.filter =
            try container.decodeIfPresent(FilterConfig.self, forKey: .filter) ?? .default
        self.lastFetchDate =
            try container.decodeIfPresent(Date.self, forKey: .lastFetchDate)
        self.lastNodeCount =
            try container.decodeIfPresent(Int.self, forKey: .lastNodeCount) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(id, forKey: .id)
        try container.encode(groupName, forKey: .groupName)
        try container.encode(url, forKey: .url)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(userAgent, forKey: .userAgent)
        try container.encode(showCountryEmoji, forKey: .showCountryEmoji)
        try container.encode(renameMode, forKey: .renameMode)
        try container.encode(renameRules, forKey: .renameRules)
        try container.encode(renameScript, forKey: .renameScript)
        try container.encode(filter, forKey: .filter)
        try container.encodeIfPresent(lastFetchDate, forKey: .lastFetchDate)
        try container.encode(lastNodeCount, forKey: .lastNodeCount)
    }
}
