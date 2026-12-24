import Foundation

public struct FilterDecision: Sendable, Equatable {
    public var isAccepted: Bool
    public var matchedKeyword: String?
    public var reason: String?
    public var detail: String?
    public var warnings: [String]

    public init(
        isAccepted: Bool,
        matchedKeyword: String? = nil,
        reason: String? = nil,
        detail: String? = nil,
        warnings: [String] = []
    ) {
        self.isAccepted = isAccepted
        self.matchedKeyword = matchedKeyword
        self.reason = reason
        self.detail = detail
        self.warnings = warnings
    }
}

public struct FilteredNodeRecord: Sendable, Equatable, Identifiable {
    public var id: UUID { node.id }
    public var node: ProxyNode
    public var matchedKeyword: String?
    public var reason: String
    public var detail: String?

    public init(
        node: ProxyNode,
        matchedKeyword: String? = nil,
        reason: String,
        detail: String? = nil
    ) {
        self.node = node
        self.matchedKeyword = matchedKeyword
        self.reason = reason
        self.detail = detail
    }
}

public struct FilterStageResult: Sendable, Equatable {
    public var keptNodes: [ProxyNode]
    public var filteredNodes: [FilteredNodeRecord]
    public var warnings: [String]

    public init(
        keptNodes: [ProxyNode] = [],
        filteredNodes: [FilteredNodeRecord] = [],
        warnings: [String] = []
    ) {
        self.keptNodes = keptNodes
        self.filteredNodes = filteredNodes
        self.warnings = warnings
    }
}

public struct FilterStage: Sendable {
    public init() {}

    public func evaluate(name: String, config: FilterConfig) -> FilterDecision {
        CompiledFilter(config: config).evaluate(name: name)
    }

    public func filter(nodes: [ProxyNode], source: SubscriptionSource) -> FilterStageResult {
        let compiled = CompiledFilter(config: source.filter)
        var keptNodes: [ProxyNode] = []
        var filteredNodes: [FilteredNodeRecord] = []

        for node in nodes {
            let decision = compiled.evaluate(name: node.originalName)
            if decision.isAccepted {
                keptNodes.append(node)
            } else {
                filteredNodes.append(
                    FilteredNodeRecord(
                        node: node,
                        matchedKeyword: decision.matchedKeyword,
                        reason: decision.reason ?? "filtered",
                        detail: decision.detail
                    )
                )
            }
        }

        return FilterStageResult(
            keptNodes: keptNodes,
            filteredNodes: filteredNodes,
            warnings: compiled.warnings
        )
    }
}

private struct CompiledFilter {
    private enum Matcher {
        case substring(String)
        case regex(String, NSRegularExpression)

        var keyword: String {
            switch self {
            case .substring(let keyword):
                return keyword
            case .regex(let keyword, _):
                return keyword
            }
        }

        func matches(_ name: String) -> Bool {
            switch self {
            case .substring(let keyword):
                return name.range(of: keyword, options: [.caseInsensitive]) != nil
            case .regex(_, let regex):
                let range = NSRange(name.startIndex..<name.endIndex, in: name)
                return regex.firstMatch(in: name, options: [], range: range) != nil
            }
        }
    }

    private let excludeMatchers: [Matcher]
    private let includeMatchers: [Matcher]
    private let includeRequired: Bool
    private let includeHasUsableMatcher: Bool
    let warnings: [String]

    init(config: FilterConfig) {
        var collectedWarnings: [String] = []
        let excludeKeywords = Self.normalizedKeywords(config.excludeKeywords)
        let includeKeywords = Self.normalizedKeywords(config.includeKeywords)

        func compile(_ keywords: [String]) -> [Matcher] {
            keywords.compactMap { keyword in
                if config.useRegex {
                    do {
                        let regex = try NSRegularExpression(
                            pattern: keyword,
                            options: [.caseInsensitive]
                        )
                        return .regex(keyword, regex)
                    } catch {
                        collectedWarnings.append("过滤正则无效，已忽略: \(keyword)")
                        return nil
                    }
                }
                return .substring(keyword)
            }
        }

        let excludeMatchers = compile(excludeKeywords)
        let includeMatchers = compile(includeKeywords)

        self.excludeMatchers = excludeMatchers
        self.includeMatchers = includeMatchers
        self.includeRequired = !includeKeywords.isEmpty
        self.includeHasUsableMatcher = includeKeywords.isEmpty || !includeMatchers.isEmpty
        self.warnings = collectedWarnings
    }

    func evaluate(name: String) -> FilterDecision {
        for matcher in excludeMatchers where matcher.matches(name) {
            return FilterDecision(
                isAccepted: false,
                matchedKeyword: matcher.keyword,
                reason: "excludedKeyword",
                detail: matcher.keyword,
                warnings: warnings
            )
        }

        if includeRequired, includeHasUsableMatcher {
            for matcher in includeMatchers where matcher.matches(name) {
                return FilterDecision(
                    isAccepted: true,
                    matchedKeyword: matcher.keyword,
                    reason: "includedKeyword",
                    detail: matcher.keyword,
                    warnings: warnings
                )
            }
            return FilterDecision(
                isAccepted: false,
                matchedKeyword: nil,
                reason: "notIncluded",
                detail: "未命中包含关键字",
                warnings: warnings
            )
        }

        return FilterDecision(isAccepted: true, warnings: warnings)
    }

    private static func normalizedKeywords(_ keywords: [String]) -> [String] {
        keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
