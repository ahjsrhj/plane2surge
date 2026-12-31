import Foundation

public protocol SubscriptionNodeLoading: Sendable {
    func loadNodes(for source: SubscriptionSource) async throws -> [AssistNodeItem]
}

public struct SubscriptionNodeLoader: SubscriptionNodeLoading, Sendable {
    private let fetcher: SubscriptionFetcher
    private let parser: SubscriptionParser

    public init(
        fetcher: SubscriptionFetcher = SubscriptionFetcher(),
        parser: SubscriptionParser = SubscriptionParser()
    ) {
        self.fetcher = fetcher
        self.parser = parser
    }

    public func loadNodes(for source: SubscriptionSource) async throws -> [AssistNodeItem] {
        guard !source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIAssistError.emptySubscriptionURL
        }

        let fetched = try await fetcher.fetch(source: source)
        return try parseNodes(content: fetched.content, source: source)
    }

    public func parseNodes(
        content: String,
        source: SubscriptionSource
    ) throws -> [AssistNodeItem] {
        let result = parser.parse(content: content, source: source)
        guard !result.nodes.isEmpty else {
            throw AIAssistError.noNodes
        }

        return result.nodes.enumerated().map { offset, node in
            AssistNodeItem(
                id: node.id,
                originalName: node.originalName,
                protocolName: node.protocolType.rawValue,
                index: offset + 1
            )
        }
    }
}
