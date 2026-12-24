import Foundation

public struct ConfigStore: Sendable {
    public static let configFileName = "config.json"

    public static var defaultDirectoryURL: URL {
        let fileManager = FileManager.default
        let baseURL =
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)

        return baseURL
            .appendingPathComponent("Plane2Surge", isDirectory: true)
    }

    public static var defaultURL: URL {
        defaultDirectoryURL.appendingPathComponent(configFileName)
    }

    public static var defaultFileURL: URL {
        defaultURL
    }

    public let fileURL: URL

    public init(fileURL: URL = ConfigStore.defaultURL) {
        self.fileURL = fileURL
    }

    public func load() -> AppConfig {
        guard
            let data = try? Data(contentsOf: fileURL),
            let config = try? makeDecoder().decode(AppConfig.self, from: data)
        else {
            return .default
        }

        return config.normalized()
    }

    public func save(_ config: AppConfig) throws {
        let normalizedConfig = config.normalized()
        let directoryURL = fileURL.deletingLastPathComponent()

        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )

        let data = try makeEncoder().encode(normalizedConfig)
        try data.write(to: fileURL, options: [.atomic])
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
