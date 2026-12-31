import Darwin
import Foundation

public protocol CodexCLIRunning: Sendable {
    func isInstalled() async -> Bool

    func run(
        prompt: String,
        outputFilePath: String,
        timeoutSeconds: TimeInterval
    ) async throws -> String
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
        timeoutSeconds: TimeInterval = 180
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
            environment: environmentWithExecutablePath(executablePath)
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
        environment: [String: String]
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
