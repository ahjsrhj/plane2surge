import Foundation

public struct SubscriptionParser: Sendable {
    public init() {}

    public func parse(content: String, source: SubscriptionSource) -> ParseResult {
        let normalized = ParserSupport.stripBOMAndTrim(content)
        guard !normalized.isEmpty else {
            return ParseResult(format: .unknown, warnings: ["订阅内容为空"])
        }

        let format = FormatDetector.detect(normalized)
        switch format {
        case .clashYAML:
            return ClashYAMLParser().parse(content: normalized, source: source)
        case .surgeProxy:
            return SurgeProxyParser().parse(content: normalized, source: source)
        case .base64URIList:
            guard let decoded = FormatDetector.decodeBase64Subscription(normalized) else {
                return ParseResult(format: .base64URIList, warnings: ["Base64 订阅解码失败"])
            }
            var result = URIListParser().parse(content: decoded, source: source)
            result.format = .base64URIList
            return result
        case .plainURIList:
            return URIListParser().parse(content: normalized, source: source)
        case .unknown:
            return ParseResult(format: .unknown, warnings: ["无法识别订阅格式"])
        }
    }
}
