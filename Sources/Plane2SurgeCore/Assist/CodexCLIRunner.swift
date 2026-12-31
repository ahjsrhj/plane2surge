import Darwin
import Foundation

public protocol CodexCLIRunning: Sendable {
    func isInstalled() async -> Bool

    func run(
        prompt: String,
        outputFilePath: String,
        timeoutSeconds: TimeInterval,
        onOutput: (@Sendable (String) -> Void)?
    ) async throws -> String
}

public extension CodexCLIRunning {
    func run(
        prompt: String,
        outputFilePath: String,
        timeoutSeconds: TimeInterval
    ) async throws -> String {
        try await run(
            prompt: prompt,
            outputFilePath: outputFilePath,
            timeoutSeconds: timeoutSeconds,
            onOutput: nil
        )
    }
}

public struct CodexCLIRunner: CodexCLIRunning {
    private let explicitExecutablePath: String?
    private let environment: [String: String]
    private let additionalSearchPaths: [String]

    public init(
        executablePath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        additionalSearchPaths: [String] = []
    ) {
        self.explicitExecutablePath = executablePath
        self.environment = environment
        self.additionalSearchPaths = additionalSearchPaths
    }

    public func isInstalled() async -> Bool {
        await locateExecutable() != nil
    }

    public func locateExecutable() async -> String? {
        if let explicitExecutablePath {
            return Self.isExecutable(at: explicitExecutablePath) ? explicitExecutablePath : nil
        }

        let home = environment["HOME"] ?? NSHomeDirectory()
        let pathDirectories = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let commonDirectories = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
        ]
        let candidates = pathDirectories + commonDirectories + additionalSearchPaths
        var seen = Set<String>()
        for directory in candidates where seen.insert(directory).inserted {
            let path = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent("codex")
                .path
            if Self.isExecutable(at: path) {
                return path
            }
        }

        let result = await CodexProcessControl.execute(
            executableURL: URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-lc", "command -v codex"],
            standardInputURL: nil,
            timeoutSeconds: 2,
            environment: environment
        )
        guard result.exitCode == 0, result.terminationReason == nil else {
            return nil
        }
        let path = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.isExecutable(at: path) ? path : nil
    }

    public func run(
        prompt: String,
        outputFilePath: String,
        timeoutSeconds: TimeInterval = 180,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let executablePath = await locateExecutable() else {
            throw AIAssistError.codexNotInstalled
        }
        let timeout = timeoutSeconds.isFinite ? max(0, timeoutSeconds) : 0
        guard timeout > 0 else {
            throw AIAssistError.codexTimeout
        }

        let fileManager = FileManager.default
        let temporaryDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("Plane2Surge-AIAssist-\(UUID().uuidString)", isDirectory: true)
        let stdoutURL = temporaryDirectory.appendingPathComponent("stdout.txt")
        let stderrURL = temporaryDirectory.appendingPathComponent("stderr.txt")
        let promptURL = temporaryDirectory.appendingPathComponent("prompt.txt")
        let lastMessageURL = temporaryDirectory.appendingPathComponent("last-message.txt")
        let fallbackURL = URL(fileURLWithPath: outputFilePath)

        do {
            try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(
                at: fallbackURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(prompt.utf8).write(to: promptURL, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: temporaryDirectory)
            throw AIAssistError.codexLaunchFailed(error.localizedDescription)
        }
        defer {
            try? fileManager.removeItem(at: temporaryDirectory)
            try? fileManager.removeItem(at: fallbackURL)
        }

        let result = await CodexProcessControl.execute(
            executableURL: URL(fileURLWithPath: executablePath),
            arguments: [
                "exec",
                "--skip-git-repo-check",
                "--sandbox", "workspace-write",
                "--add-dir", fallbackURL.deletingLastPathComponent().path,
                "-o", lastMessageURL.path,
                "-",
            ],
            standardInputURL: promptURL,
            stdoutURL: stdoutURL,
            stderrURL: stderrURL,
            workingDirectoryURL: temporaryDirectory,
            timeoutSeconds: timeout,
            environment: environmentWithExecutablePath(executablePath),
            onOutput: onOutput
        )

        if let launchError = result.launchError {
            throw AIAssistError.codexLaunchFailed(launchError)
        }
        if result.terminationReason == .timeout {
            throw AIAssistError.codexTimeout
        }
        if result.terminationReason == .cancelled {
            throw CancellationError()
        }
        guard result.exitCode == 0 else {
            let output = [result.standardError, result.standardOutput]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let exitDescription = result.exitCode.map { "退出码 \($0)" } ?? "未知退出状态"
            throw AIAssistError.codexFailed(
                output.isEmpty ? exitDescription : "\(exitDescription)\n\(output)"
            )
        }

        for url in [fallbackURL, lastMessageURL, stdoutURL] {
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            return text
        }
        throw AIAssistError.emptyAIOutput
    }

    private func environmentWithExecutablePath(_ executablePath: String) -> [String: String] {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let executableDirectory = URL(fileURLWithPath: executablePath)
            .deletingLastPathComponent()
            .path
        let additions = [
            executableDirectory,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
        ]
        let existing = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        var seen = Set<String>()
        let mergedPath = (existing + additions)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ":")

        var mergedEnvironment = environment
        mergedEnvironment["PATH"] = mergedPath
        return mergedEnvironment
    }

    private static func isExecutable(at path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
}

private enum CodexTerminationReason: Sendable {
    case timeout
    case cancelled
}

private struct CodexProcessResult: Sendable {
    var exitCode: Int32?
    var standardOutput = ""
    var standardError = ""
    var launchError: String?
    var terminationReason: CodexTerminationReason?
}

private final class CodexProcessControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var terminationReason: CodexTerminationReason?
    private var isFinished = false

    static func execute(
        executableURL: URL,
        arguments: [String],
        standardInputURL: URL?,
        stdoutURL: URL? = nil,
        stderrURL: URL? = nil,
        workingDirectoryURL: URL? = nil,
        timeoutSeconds: TimeInterval,
        environment: [String: String],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async -> CodexProcessResult {
        let fileManager = FileManager.default
        let outputDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("Plane2Surge-CodexOutput-\(UUID().uuidString)", isDirectory: true)
        let actualStdoutURL = stdoutURL ?? outputDirectory.appendingPathComponent("stdout.txt")
        let actualStderrURL = stderrURL ?? outputDirectory.appendingPathComponent("stderr.txt")

        do {
            try fileManager.createDirectory(
                at: actualStdoutURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if actualStderrURL.deletingLastPathComponent() != actualStdoutURL.deletingLastPathComponent() {
                try fileManager.createDirectory(
                    at: actualStderrURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            }
            try Data().write(to: actualStdoutURL, options: .atomic)
            try Data().write(to: actualStderrURL, options: .atomic)
        } catch {
            return CodexProcessResult(launchError: error.localizedDescription)
        }
        defer {
            if stdoutURL == nil, stderrURL == nil {
                try? fileManager.removeItem(at: outputDirectory)
            }
        }

        let control = CodexProcessControl()
        let streamTailer = onOutput.map { callback in
            CodexLogTailer(
                urls: [actualStderrURL, actualStdoutURL],
                onOutput: callback
            )
        }
        let tailTask: Task<Void, Never>? = streamTailer.map { tailer in
            Task.detached(priority: .utility) {
                while !Task.isCancelled {
                    tailer.poll(flushIncompleteUTF8: false)
                    do {
                        try await Task.sleep(for: .milliseconds(80))
                    } catch {
                        break
                    }
                }
            }
        }
        let runTask = Task.detached(priority: .userInitiated) {
            control.run(
                executableURL: executableURL,
                arguments: arguments,
                standardInputURL: standardInputURL,
                stdoutURL: actualStdoutURL,
                stderrURL: actualStderrURL,
                workingDirectoryURL: workingDirectoryURL,
                environment: environment
            )
        }
        let timeoutTask = Task.detached(priority: .utility) {
            do {
                try await Task.sleep(for: .seconds(timeoutSeconds))
            } catch {
                return
            }
            control.requestTermination(reason: .timeout)
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            control.forceTerminate()
        }

        let result = await withTaskCancellationHandler {
            await runTask.value
        } onCancel: {
            control.requestTermination(reason: .cancelled)
        }
        timeoutTask.cancel()
        tailTask?.cancel()
        if let tailTask {
            _ = await tailTask.value
        }
        streamTailer?.poll(flushIncompleteUTF8: true)
        return result
    }

    private func run(
        executableURL: URL,
        arguments: [String],
        standardInputURL: URL?,
        stdoutURL: URL,
        stderrURL: URL,
        workingDirectoryURL: URL?,
        environment: [String: String]
    ) -> CodexProcessResult {
        do {
            let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
            let stderrHandle = try FileHandle(forWritingTo: stderrURL)
            let stdinHandle = try standardInputURL.map { try FileHandle(forReadingFrom: $0) }
            defer {
                try? stdoutHandle.close()
                try? stderrHandle.close()
                try? stdinHandle?.close()
            }

            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            process.currentDirectoryURL = workingDirectoryURL
            process.standardInput = stdinHandle
            process.standardOutput = stdoutHandle
            process.standardError = stderrHandle
            process.environment = environment

            lock.lock()
            if let terminationReason {
                lock.unlock()
                return CodexProcessResult(terminationReason: terminationReason)
            }
            self.process = process
            do {
                try process.run()
            } catch {
                isFinished = true
                self.process = nil
                lock.unlock()
                return CodexProcessResult(launchError: error.localizedDescription)
            }
            lock.unlock()

            process.waitUntilExit()
            let exitCode = process.terminationStatus
            lock.lock()
            isFinished = true
            let reason = terminationReason
            self.process = nil
            lock.unlock()

            return CodexProcessResult(
                exitCode: exitCode,
                standardOutput: Self.readOutput(at: stdoutURL),
                standardError: Self.readOutput(at: stderrURL),
                terminationReason: reason
            )
        } catch {
            return CodexProcessResult(launchError: error.localizedDescription)
        }
    }

    private func requestTermination(reason: CodexTerminationReason) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished, terminationReason == nil else { return }
        terminationReason = reason
        if let process, process.isRunning {
            process.terminate()
        }
    }

    private func forceTerminate() {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished, terminationReason != nil, let process, process.isRunning else {
            return
        }
        _ = Darwin.kill(process.processIdentifier, SIGKILL)
    }

    private static func readOutput(at url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

private final class CodexLogTailer: @unchecked Sendable {
    private static let ansiEscapeRegex = try? NSRegularExpression(
        pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]"
    )

    private let urls: [URL]
    private let onOutput: @Sendable (String) -> Void
    private let lock = NSLock()
    private var offsets: [URL: Int] = [:]

    init(urls: [URL], onOutput: @escaping @Sendable (String) -> Void) {
        self.urls = urls
        self.onOutput = onOutput
    }

    func poll(flushIncompleteUTF8: Bool) {
        lock.lock()
        var emittedChunks: [String] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url) else {
                continue
            }
            let currentOffset = offsets[url] ?? 0
            guard data.count > currentOffset else {
                continue
            }
            let rawSlice = data[currentOffset..<data.count]
            let validByteCount = flushIncompleteUTF8
                ? rawSlice.count
                : Self.completeUTF8PrefixCount(in: rawSlice)
            guard validByteCount > 0 else {
                continue
            }
            let endOffset = currentOffset + validByteCount
            offsets[url] = endOffset
            let decoded = String(decoding: data[currentOffset..<endOffset], as: UTF8.self)
            let cleaned = Self.stripANSIEscapes(decoded)
            if !cleaned.isEmpty {
                emittedChunks.append(cleaned)
            }
        }
        lock.unlock()

        for chunk in emittedChunks {
            onOutput(chunk)
        }
    }

    private static func completeUTF8PrefixCount(in slice: Data.SubSequence) -> Int {
        let count = slice.count
        guard count > 0 else { return 0 }

        let maxTrailingCheck = min(count, 4)
        for trailingLength in 1...maxTrailingCheck {
            let startIndex = slice.index(slice.endIndex, offsetBy: -trailingLength)
            let leadByte = slice[startIndex]
            if leadByte & 0b1000_0000 == 0 {
                return count
            }
            if leadByte & 0b1100_0000 == 0b1100_0000 {
                let expectedLength: Int
                if leadByte & 0b1110_0000 == 0b1100_0000 {
                    expectedLength = 2
                } else if leadByte & 0b1111_0000 == 0b1110_0000 {
                    expectedLength = 3
                } else if leadByte & 0b1111_1000 == 0b1111_0000 {
                    expectedLength = 4
                } else {
                    return count
                }
                return trailingLength < expectedLength ? count - trailingLength : count
            }
        }
        return count
    }

    private static func stripANSIEscapes(_ text: String) -> String {
        guard let regex = ansiEscapeRegex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}
