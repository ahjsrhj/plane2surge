import Foundation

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
    public var renameRules: [RenameRule]
    public var filter: FilterConfig
    public var lastFetchDate: Date?
    public var lastNodeCount: Int

    public static var `default`: SubscriptionSource {
        SubscriptionSource(id: defaultID)
    }

    public static var userExampleRenameRules: [RenameRule] {
        [.userExample]
    }

    public init(
        id: UUID = UUID(),
        groupName: String = "默认订阅",
        url: String = "",
        isEnabled: Bool = true,
        userAgent: String = AppConfig.defaultUserAgent,
        showCountryEmoji: Bool = true,
        renameRules: [RenameRule] = [],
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
        self.renameRules = renameRules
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
}
