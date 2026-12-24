import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("SubscriptionFetcher", .serialized)
struct SubscriptionFetcherTests {
    private func makeCacheDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Plane2SurgeFetcherTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    @Test("拉取成功、携带自定义 User-Agent 并写入缓存")
    func fetchSuccessAndCacheWrite() async throws {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        let capturedUserAgent = LockedBox<String?>(nil)
        StubURLProtocol.setHandler { request in
            capturedUserAgent.withValue { $0 = request.value(forHTTPHeaderField: "User-Agent") }
            return StubURLProtocol.Response(
                statusCode: 200,
                body: Data("hysteria2://pass@example.com:443/?insecure=1".utf8)
            )
        }

        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: true
            ),
            session: makeSession()
        )
        let source = SubscriptionSource(
            groupName: "测试",
            url: "https://example.com/sub?token=SYNTH_TOKEN_456",
            userAgent: "TestAgent/1.0"
        )

        let result = try await fetcher.fetch(source: source)
        #expect(result.content.hasPrefix("hysteria2://"))
        #expect(result.usedCachedResponse == false)
        #expect(capturedUserAgent.withValue { $0 } == "TestAgent/1.0")

        let cacheFile = cacheDirectory
            .appendingPathComponent("\(source.id.uuidString.lowercased()).txt")
        #expect(FileManager.default.fileExists(atPath: cacheFile.path))
    }

    @Test("HTTP 失败时降级读取上次成功缓存")
    func fetchFallsBackToCache() async throws {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        let body = Data("hysteria2://pass@example.com:443/?insecure=1".utf8)
        StubURLProtocol.setHandler { _ in
            StubURLProtocol.Response(statusCode: 200, body: body)
        }

        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: true
            ),
            session: makeSession()
        )
        let source = SubscriptionSource(groupName: "测试", url: "https://example.com/sub")

        let first = try await fetcher.fetch(source: source)
        #expect(first.usedCachedResponse == false)

        StubURLProtocol.setHandler { _ in
            StubURLProtocol.Response(statusCode: 503, body: Data("unavailable".utf8))
        }

        let second = try await fetcher.fetch(source: source)
        #expect(second.usedCachedResponse == true)
        #expect(second.content == first.content)
    }

    @Test("HTTP 错误码与脱敏错误信息")
    func fetchHTTPStatusErrorIsSanitized() async {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        StubURLProtocol.setHandler { _ in
            StubURLProtocol.Response(statusCode: 503, body: Data("unavailable".utf8))
        }

        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: false
            ),
            session: makeSession()
        )
        let secretToken = "SYNTH_TOKEN_456"
        let source = SubscriptionSource(
            groupName: "测试",
            url: "https://example.com/sub?token=SYNTH_TOKEN_456"
        )

        do {
            _ = try await fetcher.fetch(source: source)
            Issue.record("应抛出 HTTP 状态码错误")
        } catch let error as SubscriptionFetchError {
            #expect(error == .httpStatus(503))
            let message = error.errorDescription ?? ""
            #expect(!message.contains(secretToken))
            #expect(!message.contains(secretToken))
        } catch {
            Issue.record("错误类型不符: \(error)")
        }
    }

    @Test("响应体超过大小上限时中止")
    func fetchRejectsOversizedResponse() async {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        StubURLProtocol.setHandler { _ in
            StubURLProtocol.Response(
                statusCode: 200,
                body: Data(repeating: 0x41, count: 256)
            )
        }

        let limit = 32
        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                maxResponseBytes: limit,
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: false
            ),
            session: makeSession()
        )
        let source = SubscriptionSource(groupName: "测试", url: "https://example.com/sub")

        do {
            _ = try await fetcher.fetch(source: source)
            Issue.record("应抛出响应过大错误")
        } catch let error as SubscriptionFetchError {
            #expect(error == .responseTooLarge(limit: limit))
        } catch {
            Issue.record("错误类型不符: \(error)")
        }
    }

    @Test("并发拉取并保持输入顺序")
    func fetchAllPreservesOrder() async {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        StubURLProtocol.setHandler { request in
            let path = request.url?.path ?? ""
            let body = path.contains("/a")
                ? "hysteria2://pass@example.com:443/?insecure=1&sni=s#A"
                : "trojan://pass@example.org:443?allowInsecure=0&sni=s&type=tcp#B"
            return StubURLProtocol.Response(statusCode: 200, body: Data(body.utf8))
        }

        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: false
            ),
            session: makeSession()
        )
        let sourceA = SubscriptionSource(groupName: "A", url: "https://example.com/a")
        let sourceB = SubscriptionSource(groupName: "B", url: "https://example.com/b")

        let outcomes = await fetcher.fetchAll(sources: [sourceA, sourceB])
        #expect(outcomes.count == 2)
        #expect(outcomes[0].sourceID == sourceA.id)
        #expect(outcomes[1].sourceID == sourceB.id)

        if case .success(let resultA) = outcomes[0].result {
            #expect(resultA.content.contains("#A"))
        } else {
            Issue.record("第一个来源应成功")
        }
        if case .success(let resultB) = outcomes[1].result {
            #expect(resultB.content.contains("#B"))
        } else {
            Issue.record("第二个来源应成功")
        }
    }

    @Test("无效 URL 与空响应错误")
    func invalidURLAndEmptyResponse() async {
        let cacheDirectory = makeCacheDirectory()
        defer {
            try? FileManager.default.removeItem(at: cacheDirectory)
            StubURLProtocol.reset()
        }

        let fetcher = SubscriptionFetcher(
            configuration: SubscriptionFetcher.Configuration(
                cacheDirectory: cacheDirectory,
                fallbackToCacheOnFailure: false
            ),
            session: makeSession()
        )

        let secretToken = "SYNTH_INVALID_TOKEN_789"
        let invalidSource = SubscriptionSource(
            groupName: "无效",
            url: "ftp://user:PASS_INVALID_URI@example.com/sub"
        )
        do {
            _ = try await fetcher.fetch(source: invalidSource)
            Issue.record("无效 URL 应抛出错误")
        } catch let error as SubscriptionFetchError {
            #expect(error == .invalidURL)
            #expect(!(error.errorDescription ?? "").contains(secretToken))
        } catch {
            Issue.record("错误类型不符: \(error)")
        }

        StubURLProtocol.setHandler { _ in
            StubURLProtocol.Response(statusCode: 200, body: Data())
        }
        let emptySource = SubscriptionSource(groupName: "空", url: "https://example.com/empty")
        do {
            _ = try await fetcher.fetch(source: emptySource)
            Issue.record("空响应应抛出错误")
        } catch let error as SubscriptionFetchError {
            #expect(error == .emptyResponse)
        } catch {
            Issue.record("错误类型不符: \(error)")
        }
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

final class StubURLProtocol: URLProtocol {
    struct Response: Sendable {
        var statusCode: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var error: URLError?

        init(
            statusCode: Int = 200,
            headers: [String: String] = [:],
            body: Data = Data(),
            error: URLError? = nil
        ) {
            self.statusCode = statusCode
            self.headers = headers
            self.body = body
            self.error = error
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) -> Response)?

    static func setHandler(_ newHandler: @escaping @Sendable (URLRequest) -> Response) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    private static func currentHandler() -> (@Sendable (URLRequest) -> Response)? {
        lock.lock()
        defer { lock.unlock() }
        return handler
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.currentHandler() else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        let response = handler(request)
        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard let url = request.url,
              let http = HTTPURLResponse(
                  url: url,
                  statusCode: response.statusCode,
                  httpVersion: "HTTP/1.1",
                  headerFields: response.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
