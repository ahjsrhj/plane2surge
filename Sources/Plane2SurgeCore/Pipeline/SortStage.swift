import Foundation

public struct SortStage: Sendable {
    public init() {}

    public func sort(
        _ nodes: [ProxyNode],
        config: SortConfig,
        subscriptionOrder: [UUID: Int] = [:],
        countryRules: [CountryRule] = CountryRule.builtInPresets,
        countryCodeByNodeID: [UUID: String] = [:]
    ) -> [ProxyNode] {
        guard nodes.count > 1 else {
            return nodes
        }

        let orderMap = resolvedSubscriptionOrder(nodes: nodes, explicit: subscriptionOrder)
        let emojiProcessor = EmojiProcessor()
        let indexedNodes = nodes.enumerated().map {
            (offset: $0.offset, node: $0.element)
        }

        let sorted = indexedNodes.sorted { lhs, rhs in
            if let result = compare(
                mode: SortMode(primary: config.primaryMode),
                lhs: lhs.node,
                rhs: rhs.node,
                config: config,
                countryRules: countryRules,
                orderMap: orderMap,
                countryCodeByNodeID: countryCodeByNodeID,
                emojiProcessor: emojiProcessor
            ) {
                return result
            }

            if let result = compare(
                mode: SortMode(secondary: config.secondaryMode),
                lhs: lhs.node,
                rhs: rhs.node,
                config: config,
                countryRules: countryRules,
                orderMap: orderMap,
                countryCodeByNodeID: countryCodeByNodeID,
                emojiProcessor: emojiProcessor
            ) {
                return result
            }

            let lhsSubscriptionOrder = orderMap[lhs.node.sourceID] ?? Int.max
            let rhsSubscriptionOrder = orderMap[rhs.node.sourceID] ?? Int.max
            if lhsSubscriptionOrder != rhsSubscriptionOrder {
                return lhsSubscriptionOrder < rhsSubscriptionOrder
            }
            if lhs.node.sourceOrder != rhs.node.sourceOrder {
                return lhs.node.sourceOrder < rhs.node.sourceOrder
            }
            return lhs.offset < rhs.offset
        }

        return sorted.map(\.node)
    }

    private func compare(
        mode: SortMode,
        lhs: ProxyNode,
        rhs: ProxyNode,
        config: SortConfig,
        countryRules: [CountryRule],
        orderMap: [UUID: Int],
        countryCodeByNodeID: [UUID: String],
        emojiProcessor: EmojiProcessor
    ) -> Bool? {
        switch mode {
        case .countryPriority:
            let lhsRank = countryRank(
                for: lhs,
                config: config,
                countryRules: countryRules,
                countryCodeByNodeID: countryCodeByNodeID,
                emojiProcessor: emojiProcessor
            )
            let rhsRank = countryRank(
                for: rhs,
                config: config,
                countryRules: countryRules,
                countryCodeByNodeID: countryCodeByNodeID,
                emojiProcessor: emojiProcessor
            )
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return nil

        case .groupOrder:
            let lhsOrder = orderMap[lhs.sourceID] ?? Int.max
            let rhsOrder = orderMap[rhs.sourceID] ?? Int.max
            if lhsOrder != rhsOrder {
                return lhsOrder < rhsOrder
            }
            return nil

        case .nameNatural:
            let lhsName = emojiProcessor
                .stripLeadingEmojis(lhs.originalName)
                .strippedText
            let rhsName = emojiProcessor
                .stripLeadingEmojis(rhs.originalName)
                .strippedText
            let result = lhsName.localizedStandardCompare(rhsName)
            if result != .orderedSame {
                return result == .orderedAscending
            }
            return nil

        case .sourceOrder:
            if lhs.sourceOrder != rhs.sourceOrder {
                return lhs.sourceOrder < rhs.sourceOrder
            }
            return nil
        }
    }

    private func countryRank(
        for node: ProxyNode,
        config: SortConfig,
        countryRules: [CountryRule],
        countryCodeByNodeID: [UUID: String],
        emojiProcessor: EmojiProcessor
    ) -> Int {
        let code: String?
        if let override = countryCodeByNodeID[node.id] {
            code = override.uppercased()
        } else if let detected = emojiProcessor.detectCountry(
            in: node.originalName,
            rules: countryRules
        ) {
            code = detected.code
        } else {
            code = nil
        }

        guard let code else {
            return Int.max
        }

        if let priorityIndex = config.countryPriorityCodes.firstIndex(where: {
            $0.uppercased() == code
        }) {
            return priorityIndex
        }

        if let defaultIndex = countryRules.firstIndex(where: { $0.code == code }) {
            return config.countryPriorityCodes.count + defaultIndex
        }

        return config.countryPriorityCodes.count + countryRules.count + 1
    }

    private func resolvedSubscriptionOrder(
        nodes: [ProxyNode],
        explicit: [UUID: Int]
    ) -> [UUID: Int] {
        var order = explicit
        var nextOrder = (order.values.max() ?? -1) + 1
        for node in nodes where order[node.sourceID] == nil {
            order[node.sourceID] = nextOrder
            nextOrder += 1
        }
        return order
    }
}

private enum SortMode {
    case countryPriority
    case groupOrder
    case nameNatural
    case sourceOrder

    init(primary: SortPrimaryMode) {
        switch primary {
        case .countryPriority:
            self = .countryPriority
        case .groupOrder:
            self = .groupOrder
        case .nameNatural:
            self = .nameNatural
        }
    }

    init(secondary: SortSecondaryMode) {
        switch secondary {
        case .groupOrder:
            self = .groupOrder
        case .countryPriority:
            self = .countryPriority
        case .nameNatural:
            self = .nameNatural
        case .sourceOrder:
            self = .sourceOrder
        }
    }
}
