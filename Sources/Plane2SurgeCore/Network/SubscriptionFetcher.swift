import Foundation

public struct SubscriptionFetchResult: Sendable, Equatable {
    public var content: String
    public var usedCachedResponse: Bool
    public var fetchedAt: Date
    public var byteCount: Int

    public init(
        content: String,
        usedCachedResponse: Bool = false,
        fetchedAt: Date = Date(),
        byteCount: Int? = nil
    ) {
        self.content = content
        self.usedCachedResponse = usedCachedResponse
        self.fetchedAt = fetchedAt
        self.byteCount = byteCount ?? content.utf8.count
    }
}

public enum SubscriptionFetchError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL
    case httpStatus(Int)
    case responseTooLarge(limit: Int)
    case emptyResponse
    case unsupportedEncoding
    case transport(String)
    case cacheUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "订阅地址无效"
        case .httpStatus(let code):
            return "服务器返回 HTTP 状态码 \(code)"
        case .responseTooLarge(let limit):
            return "响应内容超过大小上限（\(limit) 字节）"
        case .emptyResponse:
            return "订阅响应内容为空"
        case .unsupportedEncoding:
            return "订阅响应无法按 UTF-8/ASCII 解码"
        case .transport(let message):
            return message
        case .cacheUnavailable:
            return "本地缓存不可用"
        }
    }
}

public struct SubscriptionFetchOutcome: Sendable, Equatable {
    public var sourceID: UUID
    public var groupName: String
    public var result: Result<SubscriptionFetchResult, SubscriptionFetchError>

    public init(
        sourceID: UUID,
        groupName: String,
        result: Result<SubscriptionFetchResult, SubscriptionFetchError>
    ) {
        self.sourceID = sourceID
        self.groupName = groupName
        self.result = result
    }
}

public struct SubscriptionFetcher: Sendable {
    public struct Configuration: Sendable, Equatable {
        public var timeout: TimeInterval
        public var maxResponseBytes: Int
        public var cacheDirectory: URL
        public var fallbackToCacheOnFailure: Bool
        public var defaultUserAgent: String?

        public init(
            timeout: TimeInterval = 20,
            maxResponseBytes: Int = 10 * 1024 * 1024,
            cacheDirectory: URL = SubscriptionFetcher.defaultCacheDirectory,
            fallbackToCacheOnFailure: Bool = true,
            defaultUserAgent: String? = nil
        ) {
            self.timeout = timeout
            self.maxResponseBytes = maxResponseBytes
            self.cacheDirectory = cacheDirectory
            self.fallbackToCacheOnFailure = fallbackToCacheOnFailure
            self.defaultUserAgent = defaultUserAgent
        }

        public static var `default`: Configuration {
            Configuration()
        }
    }

    public static var defaultCacheDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("Plane2Surge", isDirectory: true)
            .appendingPathComponent("cache", isDirectory: true)
    }

    public let configuration: Configuration
    private let session: URLSession

    public init(
        configuration: Configuration = .default,
        session: URLSession? = nil
    ) {
        self.configuration = configuration
        if let session {
            self.session = session
        } else {
            let sessionConfiguration = URLSessionConfiguration.ephemeral
            sessionConfiguration.timeoutIntervalForRequest = configuration.timeout
            sessionConfiguration.timeoutIntervalForResource = configuration.timeout
            sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
            sessionConfiguration.urlCache = nil
            sessionConfiguration.httpShouldSetCookies = false
            sessionConfiguration.httpCookieAcceptPolicy = .never
            sessionConfiguration.httpMaximumConnectionsPerHost = 4
            self.session = URLSession(configuration: sessionConfiguration)
        }
    }

    public func fetch(source: SubscriptionSource) async throws -> SubscriptionFetchResult {
        do {
            let result = try await fetchRemote(source: source)
            writeCache(result.content, for: source.id)
            return result
        } catch let error as SubscriptionFetchError {
            if configuration.fallbackToCacheOnFailure,
               error != .invalidURL,
               let cached = readCache(for: source.id) {
                return SubscriptionFetchResult(
                    content: cached,
                    usedCachedResponse: true,
                    fetchedAt: Date(),
                    byteCount: cached.utf8.count
                )
            }
            throw error
        }
    }

    public func fetchAll(sources: [SubscriptionSource]) async -> [SubscriptionFetchOutcome] {
        await withTaskGroup(of: (Int, SubscriptionFetchOutcome).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask { [self] in
                    let outcome: SubscriptionFetchOutcome
                    do {
                        let result = try await fetch(source: source)
                        outcome = SubscriptionFetchOutcome(
                            sourceID: source.id,
                            groupName: source.groupName,
                            result: .success(result)
                        )
                    } catch let error as SubscriptionFetchError {
                        outcome = SubscriptionFetchOutcome(
                            sourceID: source.id,
                            groupName: source.groupName,
                            result: .failure(error)
                        )
                    } catch {
                        outcome = SubscriptionFetchOutcome(
                            sourceID: source.id,
                            groupName: source.groupName,
                            result: .failure(.transport("网络请求失败"))
                        )
                    }
                    return (index, outcome)
                }
            }

            var collected: [(Int, SubscriptionFetchOutcome)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    // MARK: - Remote Loading

    private func fetchRemote(source: SubscriptionSource) async throws -> SubscriptionFetchResult {
        let trimmedURL = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw SubscriptionFetchError.invalidURL
        }

        let userAgent: String
        if !source.userAgent.isEmpty {
            userAgent = source.userAgent
        } else {
            userAgent = configuration.defaultUserAgent ?? AppConfig.defaultUserAgent
        }

        let data = try await load(url: url, userAgent: userAgent)
        let content: String
        if let utf8 = String(data: data, encoding: .utf8) {
            content = utf8
        } else if let ascii = String(data: data, encoding: .ascii) {
            content = ascii
        } else {
            throw SubscriptionFetchError.unsupportedEncoding
        }

        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SubscriptionFetchError.emptyResponse
        }

        return SubscriptionFetchResult(
            content: content,
            usedCachedResponse: false,
            fetchedAt: Date(),
            byteCount: data.count
        )
    }

    private func load(url: URL, userAgent: String) async throws -> Data {
        let timeout = configuration.timeout
        let limit = configuration.maxResponseBytes

        let sessionConfiguration = session.configuration
        sessionConfiguration.timeoutIntervalForRequest = timeout
        sessionConfiguration.timeoutIntervalForResource = timeout
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData

        return try await withCheckedThrowingContinuation { continuation in
            let collector = ResponseCollector(limit: limit, continuation: continuation)
            let delegateSession = URLSession(
                configuration: sessionConfiguration,
                delegate: collector,
                delegateQueue: nil
            )
            collector.session = delegateSession

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = timeout
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

            let task = delegateSession.dataTask(with: request)
            collector.task = task
            task.resume()
        }
    }

    // MARK: - Cache

    private func cacheFileURL(for id: UUID) -> URL {
        configuration.cacheDirectory
            .appendingPathComponent("\(id.uuidString.lowercased()).txt", isDirectory: false)
    }

    private func writeCache(_ content: String, for id: UUID) {
        let fileURL = cacheFileURL(for: id)
        do {
            try FileManager.default.createDirectory(
                at: configuration.cacheDirectory,
                withIntermediateDirectories: true
            )
            try Data(content.utf8).write(to: fileURL, options: [.atomic])
        } catch {
            // 缓存写入失败不影响拉取结果，也不记录任何订阅内容。
        }
    }

    private func readCache(for id: UUID) -> String? {
        let fileURL = cacheFileURL(for: id)
        guard let data = try? Data(contentsOf: fileURL),
              let content = String(data: data, encoding: .utf8),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return content
    }
}

private final class ResponseCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var continuation: CheckedContinuation<Data, Error>?
    private var buffer = Data()
    private var response: HTTPURLResponse?
    private var tooLarge = false
    var session: URLSession?
    var task: URLSessionDataTask?

    init(limit: Int, continuation: CheckedContinuation<Data, Error>) {
        self.limit = limit
        self.continuation = continuation
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.lock()
        self.response = response as? HTTPURLResponse
        if response.expectedContentLength > Int64(limit) {
            tooLarge = true
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        lock.lock()
        if buffer.count + data.count > limit {
            tooLarge = true
            lock.unlock()
            dataTask.cancel()
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let tooLarge = self.tooLarge
        let response = self.response
        let data = self.buffer
        let delegateSession = self.session
        self.session = nil
        self.task = nil
        lock.unlock()

        delegateSession?.finishTasksAndInvalidate()

        guard let continuation else { return }
        if tooLarge {
            continuation.resume(throwing: SubscriptionFetchError.responseTooLarge(limit: limit))
            return
        }
        if let error {
            continuation.resume(throwing: Self.mapTransportError(error))
            return
        }
        if let response, !(200...299).contains(response.statusCode) {
            continuation.resume(throwing: SubscriptionFetchError.httpStatus(response.statusCode))
            return
        }
        if data.isEmpty {
            continuation.resume(throwing: SubscriptionFetchError.emptyResponse)
            return
        }
        continuation.resume(returning: data)
    }

    private static func mapTransportError(_ error: Error) -> SubscriptionFetchError {
        guard let urlError = error as? URLError else {
            return .transport("网络请求失败")
        }
        switch urlError.code {
        case .timedOut:
            return .transport("请求超时")
        case .notConnectedToInternet:
            return .transport("无网络连接")
        case .cannotFindHost, .dnsLookupFailed:
            return .transport("无法解析订阅主机")
        case .cannotConnectToHost:
            return .transport("无法连接订阅服务器")
        case .secureConnectionFailed,
             .serverCertificateUntrusted,
             .serverCertificateHasBadDate,
             .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot,
             .clientCertificateRejected:
            return .transport("TLS 握手失败")
        case .badURL, .unsupportedURL:
            return .invalidURL
        case .cancelled:
            return .transport("请求已取消")
        default:
            return .transport("网络请求失败（URLError \(urlError.code.rawValue)）")
        }
    }
}
