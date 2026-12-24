import Foundation

@testable import Plane2SurgeCore

struct TemporaryConfigStore {
    let directoryPath: String
    let store: ConfigStore

    var fileExists: Bool {
        FileManager.default.fileExists(atPath: store.fileURL.path)
    }

    init(nestedPath: String = "config.json") throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Plane2SurgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )

        self.directoryPath = directoryURL.path
        self.store = ConfigStore(
            fileURL: directoryURL.appendingPathComponent(nestedPath)
        )
    }

    func writeRaw(_ content: String) throws {
        try Data(content.utf8).write(to: store.fileURL, options: [.atomic])
    }

    func readUTF8() throws -> String {
        try String(contentsOf: store.fileURL, encoding: .utf8)
    }

    func cleanup() {
        try? FileManager.default.removeItem(atPath: directoryPath)
    }
}

func testTimestamp() -> Date {
    Date(timeIntervalSince1970: 1_735_000_000)
}

func roundTripJSON<T: Codable & Equatable>(_ value: T) throws -> Bool {
    let data = try JSONEncoder().encode(value)
    let decoded = try JSONDecoder().decode(T.self, from: data)
    return decoded == value
}
