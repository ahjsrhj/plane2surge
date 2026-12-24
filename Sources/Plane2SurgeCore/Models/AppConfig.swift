import Foundation

public enum SortPrimaryMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case countryPriority
    case groupOrder
    case nameNatural

    public var id: String { rawValue }
}

public enum SortSecondaryMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case groupOrder
    case countryPriority
    case nameNatural
    case sourceOrder

    public var id: String { rawValue }
}

public struct CountryRule: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var code: String
    public var name: String
    public var emoji: String
    public var keywords: [String]

    public init(
        id: String? = nil,
        code: String,
        name: String,
        emoji: String,
        keywords: [String]
    ) {
        let normalizedCode = code.uppercased()
        self.id = id ?? normalizedCode
        self.code = normalizedCode
        self.name = name
        self.emoji = emoji
        self.keywords = keywords
    }

    public static let builtInPresets: [CountryRule] = [
        CountryRule(
            code: "HK",
            name: "香港",
            emoji: "🇭🇰",
            keywords: ["香港", "Hong Kong", "HK", "HKG"]
        ),
        CountryRule(
            code: "TW",
            name: "台湾",
            emoji: "🇹🇼",
            keywords: ["台湾", "台灣", "台北", "Taipei", "TW", "TWN"]
        ),
        CountryRule(
            code: "JP",
            name: "日本",
            emoji: "🇯🇵",
            keywords: ["日本", "东京", "東京", "大阪", "Japan", "Tokyo", "Osaka", "JP", "JPN"]
        ),
        CountryRule(
            code: "SG",
            name: "新加坡",
            emoji: "🇸🇬",
            keywords: ["新加坡", "狮城", "獅城", "Singapore", "SG", "SGP"]
        ),
        CountryRule(
            code: "US",
            name: "美国",
            emoji: "🇺🇸",
            keywords: [
                "美国",
                "美國",
                "United States",
                "USA",
                "US",
                "Los Angeles",
                "New York",
                "San Jose",
                "Seattle",
                "Dallas",
            ]
        ),
        CountryRule(
            code: "KR",
            name: "韩国",
            emoji: "🇰🇷",
            keywords: ["韩国", "韓國", "首尔", "首爾", "Korea", "Seoul", "KR", "KOR"]
        ),
        CountryRule(
            code: "GB",
            name: "英国",
            emoji: "🇬🇧",
            keywords: ["英国", "英國", "United Kingdom", "UK", "GB", "London"]
        ),
        CountryRule(
            code: "DE",
            name: "德国",
            emoji: "🇩🇪",
            keywords: ["德国", "德國", "Germany", "DE", "Frankfurt"]
        ),
        CountryRule(
            code: "FR",
            name: "法国",
            emoji: "🇫🇷",
            keywords: ["法国", "法國", "France", "Paris", "FR"]
        ),
        CountryRule(
            code: "AU",
            name: "澳大利亚",
            emoji: "🇦🇺",
            keywords: ["澳大利亚", "澳洲", "Australia", "Sydney", "AU"]
        ),
        CountryRule(
            code: "CA",
            name: "加拿大",
            emoji: "🇨🇦",
            keywords: ["加拿大", "Canada", "Toronto", "Vancouver", "CA"]
        ),
        CountryRule(
            code: "RU",
            name: "俄罗斯",
            emoji: "🇷🇺",
            keywords: ["俄罗斯", "俄羅斯", "Russia", "Moscow", "RU"]
        ),
        CountryRule(
            code: "IN",
            name: "印度",
            emoji: "🇮🇳",
            keywords: ["印度", "India", "Mumbai", "IN"]
        ),
        CountryRule(
            code: "MY",
            name: "马来西亚",
            emoji: "🇲🇾",
            keywords: ["马来西亚", "馬來西亞", "Malaysia", "MY"]
        ),
        CountryRule(
            code: "TH",
            name: "泰国",
            emoji: "🇹🇭",
            keywords: ["泰国", "泰國", "Thailand", "Bangkok", "TH"]
        ),
        CountryRule(
            code: "VN",
            name: "越南",
            emoji: "🇻🇳",
            keywords: ["越南", "Vietnam", "VN"]
        ),
        CountryRule(
            code: "NL",
            name: "荷兰",
            emoji: "🇳🇱",
            keywords: ["荷兰", "荷蘭", "Netherlands", "Amsterdam", "NL"]
        ),
        CountryRule(
            code: "TR",
            name: "土耳其",
            emoji: "🇹🇷",
            keywords: ["土耳其", "Turkey", "Türkiye", "Istanbul", "TR"]
        ),
        CountryRule(
            code: "AE",
            name: "阿联酋",
            emoji: "🇦🇪",
            keywords: ["阿联酋", "迪拜", "United Arab Emirates", "UAE", "Dubai", "AE"]
        ),
        CountryRule(
            code: "EU",
            name: "欧洲",
            emoji: "🇪🇺",
            keywords: ["欧洲", "歐洲", "Europe", "EU"]
        ),
    ]

    public static var presets: [CountryRule] {
        builtInPresets
    }

    public static func preset(for code: String) -> CountryRule? {
        let normalizedCode = code.uppercased()
        return builtInPresets.first { $0.code == normalizedCode }
    }
}

public struct SortConfig: Codable, Sendable, Equatable, Hashable {
    public var primaryMode: SortPrimaryMode
    public var secondaryMode: SortSecondaryMode
    public var countryPriorityCodes: [String]

    public static let defaultCountryPriorityCodes = [
        "HK",
        "TW",
        "JP",
        "SG",
        "US",
        "KR",
    ]

    public static var `default`: SortConfig {
        SortConfig()
    }

    public init(
        primaryMode: SortPrimaryMode = .countryPriority,
        secondaryMode: SortSecondaryMode = .groupOrder,
        countryPriorityCodes: [String] = SortConfig.defaultCountryPriorityCodes
    ) {
        self.primaryMode = primaryMode
        self.secondaryMode = secondaryMode
        self.countryPriorityCodes = countryPriorityCodes
    }
}

public struct AppConfig: Codable, Sendable, Equatable {
    public static var defaultOutputFilePath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Mobile Documents/iCloud~com~nssurge~inc/Documents/node.dconf"
            )
            .path
    }
    public static let defaultSurgeCLIPath =
        "/Applications/Surge.app/Contents/Applications/surge-cli"
    public static let defaultUserAgent = "Clash/1.18.0"

    public var subscriptions: [SubscriptionSource] {
        didSet {
            if subscriptions.isEmpty {
                subscriptions = [SubscriptionSource.default]
            }
        }
    }
    public var sortConfig: SortConfig
    public var outputFilePath: String
    public var surgeCLIPath: String
    public var includeHeaderTimestamp: Bool
    public var maxBackupCount: Int
    public var defaultUserAgent: String

    public static var `default`: AppConfig {
        AppConfig()
    }

    public init(
        subscriptions: [SubscriptionSource] = [SubscriptionSource.default],
        sortConfig: SortConfig = .default,
        outputFilePath: String = AppConfig.defaultOutputFilePath,
        surgeCLIPath: String = AppConfig.defaultSurgeCLIPath,
        includeHeaderTimestamp: Bool = false,
        maxBackupCount: Int = 20,
        defaultUserAgent: String = AppConfig.defaultUserAgent
    ) {
        self.subscriptions = subscriptions.isEmpty ? [SubscriptionSource.default] : subscriptions
        self.sortConfig = sortConfig
        self.outputFilePath = outputFilePath
        self.surgeCLIPath = surgeCLIPath
        self.includeHeaderTimestamp = includeHeaderTimestamp
        self.maxBackupCount = maxBackupCount
        self.defaultUserAgent = defaultUserAgent
    }

    public func normalized() -> AppConfig {
        var copy = self
        if copy.subscriptions.isEmpty {
            copy.subscriptions = [SubscriptionSource.default]
        }
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case subscriptions
        case sortConfig
        case outputFilePath
        case surgeCLIPath
        case includeHeaderTimestamp
        case maxBackupCount
        case defaultUserAgent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let subscriptions =
            try container.decodeIfPresent([SubscriptionSource].self, forKey: .subscriptions) ?? []

        self.subscriptions = subscriptions.isEmpty ? [SubscriptionSource.default] : subscriptions
        self.sortConfig = try container.decodeIfPresent(SortConfig.self, forKey: .sortConfig) ?? .default
        self.outputFilePath =
            try container.decodeIfPresent(String.self, forKey: .outputFilePath)
            ?? AppConfig.defaultOutputFilePath
        self.surgeCLIPath =
            try container.decodeIfPresent(String.self, forKey: .surgeCLIPath)
            ?? AppConfig.defaultSurgeCLIPath
        self.includeHeaderTimestamp =
            try container.decodeIfPresent(Bool.self, forKey: .includeHeaderTimestamp) ?? false
        self.maxBackupCount =
            try container.decodeIfPresent(Int.self, forKey: .maxBackupCount) ?? 20
        self.defaultUserAgent =
            try container.decodeIfPresent(String.self, forKey: .defaultUserAgent)
            ?? AppConfig.defaultUserAgent
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(subscriptions, forKey: .subscriptions)
        try container.encode(sortConfig, forKey: .sortConfig)
        try container.encode(outputFilePath, forKey: .outputFilePath)
        try container.encode(surgeCLIPath, forKey: .surgeCLIPath)
        try container.encode(includeHeaderTimestamp, forKey: .includeHeaderTimestamp)
        try container.encode(maxBackupCount, forKey: .maxBackupCount)
        try container.encode(defaultUserAgent, forKey: .defaultUserAgent)
    }
}
