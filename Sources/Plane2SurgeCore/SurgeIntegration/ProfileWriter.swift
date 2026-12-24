import Foundation

public struct BackupEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var fileURL: URL
    public var fileName: String
    public var createdAt: Date
    public var fileSize: Int64

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        fileName: String? = nil,
        createdAt: Date = Date(),
        fileSize: Int64 = 0
    ) {
        self.id = id
        self.fileURL = fileURL
        self.fileName = fileName ?? fileURL.lastPathComponent
        self.createdAt = createdAt
        self.fileSize = fileSize
    }
}

public struct ProfileWriter: Sendable {
    public static var defaultBackupDirectory: URL {
        let fileManager = FileManager.default
        let baseURL =
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)

        return baseURL
            .appendingPathComponent("Plane2Surge", isDirectory: true)
            .appendingPathComponent("backups", isDirectory: true)
    }

    public let backupDirectory: URL

    public init(backupDirectory: URL = ProfileWriter.defaultBackupDirectory) {
        self.backupDirectory = backupDirectory
    }

    public func readExistingContent(at targetPath: String) -> String? {
        ProfileFileCoordinator.shared.withLock {
            let fileManager = FileManager.default
            guard fileManager.fileExists(atPath: targetPath) else {
                return nil
            }
            return try? String(contentsOfFile: targetPath, encoding: .utf8)
        }
    }

    public func writeAtomic(
        content: String,
        to targetPath: String,
        maxBackupCount: Int
    ) throws -> BackupEntry? {
        try ProfileFileCoordinator.shared.withLock {
            try writeAtomicUnlocked(
                content: content,
                to: targetPath,
                maxBackupCount: maxBackupCount
            )
        }
    }

    public func listBackups() -> [BackupEntry] {
        ProfileFileCoordinator.shared.withLock {
            listBackupsUnlocked()
        }
    }

    public func restore(
        backup: BackupEntry,
        to targetPath: String,
        maxBackupCount: Int
    ) throws {
        try ProfileFileCoordinator.shared.withLock {
            let data = try Data(contentsOf: backup.fileURL)
            guard let content = String(data: data, encoding: .utf8) else {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSFileReadInapplicableStringEncodingError,
                    userInfo: [NSFilePathErrorKey: backup.fileURL.path]
                )
            }

            _ = try writeAtomicUnlocked(
                content: content,
                to: targetPath,
                maxBackupCount: maxBackupCount
            )
        }
    }

    private func writeAtomicUnlocked(
        content: String,
        to targetPath: String,
        maxBackupCount: Int
    ) throws -> BackupEntry? {
        let fileManager = FileManager.default
        let targetURL = URL(fileURLWithPath: targetPath)
        var retainedBackup: BackupEntry?

        if fileManager.fileExists(atPath: targetURL.path) {
            let backup = try createBackupUnlocked(for: targetURL)
            try pruneBackupsUnlocked(maxBackupCount: maxBackupCount)

            if maxBackupCount > 0, fileManager.fileExists(atPath: backup.fileURL.path) {
                retainedBackup = backup
            }
        }

        try fileManager.createDirectory(
            at: targetURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: targetURL, options: [.atomic])

        return retainedBackup
    }

    private func createBackupUnlocked(for targetURL: URL) throws -> BackupEntry {
        let fileManager = FileManager.default
        let data = try Data(contentsOf: targetURL)

        try fileManager.createDirectory(
            at: backupDirectory,
            withIntermediateDirectories: true
        )

        let existingBackups = listBackupsUnlocked()
        let createdAt = ProfileFileCoordinator.shared.nextBackupDate(
            after: existingBackups.first?.createdAt
        )
        let timestamp = Int64(
            (createdAt.timeIntervalSince1970 * 1_000_000).rounded()
        )
        let originalName =
            targetURL.lastPathComponent.isEmpty
            ? "backup"
            : targetURL.lastPathComponent
        let fileName =
            "\(originalName).\(timestamp).\(UUID().uuidString.lowercased()).bak"
        let backupURL = backupDirectory.appendingPathComponent(fileName)

        try data.write(to: backupURL, options: [.atomic])
        do {
            try fileManager.setAttributes(
                [.modificationDate: createdAt],
                ofItemAtPath: backupURL.path
            )
        } catch {
            try? fileManager.removeItem(at: backupURL)
            throw error
        }

        return BackupEntry(
            fileURL: backupURL,
            fileName: fileName,
            createdAt: createdAt,
            fileSize: Int64(data.count)
        )
    }

    private func pruneBackupsUnlocked(maxBackupCount: Int) throws {
        let limit = max(0, maxBackupCount)
        let backups = listBackupsUnlocked()
        guard backups.count > limit else {
            return
        }

        let fileManager = FileManager.default
        for backup in backups.dropFirst(limit) {
            try fileManager.removeItem(at: backup.fileURL)
        }
    }

    private func listBackupsUnlocked() -> [BackupEntry] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: backupDirectory.path) else {
            return []
        }

        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .contentModificationDateKey,
            .creationDateKey,
            .fileSizeKey,
        ]
        guard
            let backupURLs = try? fileManager.contentsOfDirectory(
                at: backupDirectory,
                includingPropertiesForKeys: Array(resourceKeys),
                options: []
            )
        else {
            return []
        }

        let entries = backupURLs.compactMap { url -> BackupEntry? in
            guard url.pathExtension.lowercased() == "bak" else {
                return nil
            }
            guard
                let values = try? url.resourceValues(forKeys: resourceKeys),
                values.isRegularFile == true
            else {
                return nil
            }

            return BackupEntry(
                fileURL: url,
                fileName: url.lastPathComponent,
                createdAt: values.contentModificationDate
                    ?? values.creationDate
                    ?? .distantPast,
                fileSize: Int64(values.fileSize ?? 0)
            )
        }

        return entries.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.fileName > rhs.fileName
        }
    }
}

private final class ProfileFileCoordinator: @unchecked Sendable {
    static let shared = ProfileFileCoordinator()

    private let lock = NSLock()
    private var lastBackupDate = Date.distantPast

    func withLock<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try operation()
    }

    func nextBackupDate(after latestExistingDate: Date?) -> Date {
        var candidate = Date()
        if candidate < lastBackupDate {
            candidate = lastBackupDate
        }
        if let latestExistingDate, candidate <= latestExistingDate {
            candidate = latestExistingDate.addingTimeInterval(0.000_001)
        }
        if candidate <= lastBackupDate {
            candidate = lastBackupDate.addingTimeInterval(0.000_001)
        }

        lastBackupDate = candidate
        return candidate
    }
}
