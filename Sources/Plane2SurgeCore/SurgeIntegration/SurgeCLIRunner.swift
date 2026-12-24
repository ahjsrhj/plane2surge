import Darwin
import Foundation

public struct SurgeCLIRunner: Sendable {
    private static let validationWrapper = """
        [General]
        dns-server = system

        [Proxy]
        #!include node.dconf

        [Rule]
        FINAL,DIRECT
        """

    public init() {}

    public func isCLIAvailable(at path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            return false
        }

        return FileManager.default.isExecutableFile(atPath: path)
    }

    public func validateProxyDconf(
        _ dconfContent: String,
        cliPath: String,
        timeoutSeconds: TimeInterval = 15
    ) async -> ValidationResult {
        guard isCLIAvailable(at: cliPath) else {
            return unavailableResult(cliPath: cliPath)
        }

        let fileManager = FileManager.default
        let validationDirectory = fileManager.temporaryDirectory
            .appendingPathComponent(
                "Plane2Surge-Validation-\(UUID().uuidString)",
                isDirectory: true
            )

        do {
            try fileManager.createDirectory(
                at: validationDirectory,
                withIntermediateDirectories: true
            )
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: validationDirectory.path
            )
            defer {
                try? fileManager.removeItem(at: validationDirectory)
            }

            let nodeURL = validationDirectory.appendingPathComponent("node.dconf")
            let wrapperURL = validationDirectory.appendingPathComponent("validate_wrapper.conf")

            try Data(dconfContent.utf8).write(to: nodeURL, options: [.atomic])
            try Data(Self.validationWrapper.utf8).write(to: wrapperURL, options: [.atomic])

            return await execute(
                cliPath: cliPath,
                arguments: ["--check", wrapperURL.path],
                workingDirectoryURL: validationDirectory,
                timeoutSeconds: timeoutSeconds,
                operationName: "Surge 配置校验"
            )
        } catch {
            return ValidationResult(
                status: .failed,
                checkedAt: Date(),
                executablePath: cliPath,
                message: "准备 Surge 校验文件失败：\(error.localizedDescription)"
            )
        }
    }

    public func reload(
        cliPath: String,
        timeoutSeconds: TimeInterval = 15
    ) async -> ValidationResult {
        guard isCLIAvailable(at: cliPath) else {
            return unavailableResult(cliPath: cliPath)
        }

        return await execute(
            cliPath: cliPath,
            arguments: ["reload"],
            workingDirectoryURL: nil,
            timeoutSeconds: timeoutSeconds,
            operationName: "Surge 配置重载"
        )
    }

    private func unavailableResult(cliPath: String) -> ValidationResult {
        ValidationResult(
            status: .failed,
            checkedAt: Date(),
            executablePath: cliPath,
            message: "surge-cli 不可用：\(cliPath)"
        )
    }

    private func execute(
        cliPath: String,
        arguments: [String],
        workingDirectoryURL: URL?,
        timeoutSeconds: TimeInterval,
        operationName: String
    ) async -> ValidationResult {
        let timeout = timeoutSeconds.isFinite ? max(0, timeoutSeconds) : 0
        guard timeout > 0 else {
            return ValidationResult(
                status: .failed,
                checkedAt: Date(),
                executablePath: cliPath,
                message: "\(operationName)超时"
            )
        }

        let fileManager = FileManager.default
        let outputDirectory = fileManager.temporaryDirectory
            .appendingPathComponent(
                "Plane2Surge-CLIOutput-\(UUID().uuidString)",
                isDirectory: true
            )
        let stdoutURL = outputDirectory.appendingPathComponent("stdout")
        let stderrURL = outputDirectory.appendingPathComponent("stderr")

        do {
            try fileManager.createDirectory(
                at: outputDirectory,
                withIntermediateDirectories: true
            )
            try Data().write(to: stdoutURL, options: [.atomic])
            try Data().write(to: stderrURL, options: [.atomic])
        } catch {
            return ValidationResult(
                status: .failed,
                checkedAt: Date(),
                executablePath: cliPath,
                message: "准备 surge-cli 输出文件失败：\(error.localizedDescription)"
            )
        }
        defer {
            try? fileManager.removeItem(at: outputDirectory)
        }

        let processControl = ProcessControl()
        let executableURL = URL(fileURLWithPath: cliPath)
        let runTask = Task.detached(priority: .userInitiated) {
            processControl.run(
                executableURL: executableURL,
                arguments: arguments,
                workingDirectoryURL: workingDirectoryURL,
                stdoutURL: stdoutURL,
                stderrURL: stderrURL
            )
        }
        let timeoutTask = Task.detached(priority: .utility) {
            do {
                try await Task.sleep(for: .seconds(timeout))
            } catch {
                return
            }

            processControl.requestTermination(reason: .timeout)

            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }

            processControl.forceTerminate()
        }

        let rawResult = await withTaskCancellationHandler {
            await runTask.value
        } onCancel: {
            processControl.requestTermination(reason: .cancelled)
        }
        timeoutTask.cancel()

        return makeValidationResult(
            rawResult,
            cliPath: cliPath,
            operationName: operationName
        )
    }

    private func makeValidationResult(
        _ rawResult: RawProcessResult,
        cliPath: String,
        operationName: String
    ) -> ValidationResult {
        let combinedOutput = Self.combinedOutput(
            standardOutput: rawResult.standardOutput,
            standardError: rawResult.standardError
        )

        if let launchError = rawResult.launchError {
            return ValidationResult(
                status: .failed,
                checkedAt: Date(),
                executablePath: cliPath,
                standardOutput: rawResult.standardOutput,
                standardError: rawResult.standardError,
                message: "无法启动 surge-cli：\(launchError)"
            )
        }

        if let terminationReason = rawResult.terminationReason {
            let reasonMessage: String
            switch terminationReason {
            case .timeout:
                reasonMessage = "\(operationName)超时"
            case .cancelled:
                reasonMessage = "\(operationName)已取消"
            }

            let message =
                combinedOutput.isEmpty
                ? reasonMessage
                : "\(reasonMessage)\n\(combinedOutput)"
            return ValidationResult(
                status: .failed,
                checkedAt: Date(),
                executablePath: cliPath,
                exitCode: rawResult.exitCode.map(Int.init),
                standardOutput: rawResult.standardOutput,
                standardError: rawResult.standardError,
                message: message
            )
        }

        let exitCode = rawResult.exitCode ?? -1
        let status: ValidationStatus = exitCode == 0 ? .passed : .failed
        let message: String?
        if status == .passed {
            message = combinedOutput.isEmpty ? nil : combinedOutput
        } else {
            message =
                combinedOutput.isEmpty
                ? "\(operationName)失败（退出码 \(exitCode)）"
                : combinedOutput
        }

        return ValidationResult(
            status: status,
            checkedAt: Date(),
            executablePath: cliPath,
            exitCode: Int(exitCode),
            standardOutput: rawResult.standardOutput,
            standardError: rawResult.standardError,
            message: message
        )
    }

    private static func combinedOutput(
        standardOutput: String,
        standardError: String
    ) -> String {
        let output = standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        return [output, error]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

private enum ProcessTerminationReason: Sendable {
    case timeout
    case cancelled
}

private struct RawProcessResult: Sendable {
    var exitCode: Int32?
    var standardOutput: String
    var standardError: String
    var launchError: String?
    var terminationReason: ProcessTerminationReason?
}

private final class ProcessControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var terminationReason: ProcessTerminationReason?
    private var isFinished = false

    func run(
        executableURL: URL,
        arguments: [String],
        workingDirectoryURL: URL?,
        stdoutURL: URL,
        stderrURL: URL
    ) -> RawProcessResult {
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle

        do {
            stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
            stderrHandle = try FileHandle(forWritingTo: stderrURL)
        } catch {
            return RawProcessResult(
                standardOutput: "",
                standardError: "",
                launchError: error.localizedDescription
            )
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectoryURL
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        lock.lock()
        if let terminationReason {
            lock.unlock()
            try? stdoutHandle.close()
            try? stderrHandle.close()
            return RawProcessResult(
                standardOutput: "",
                standardError: "",
                terminationReason: terminationReason
            )
        }

        self.process = process
        do {
            try process.run()
        } catch {
            isFinished = true
            self.process = nil
            lock.unlock()
            try? stdoutHandle.close()
            try? stderrHandle.close()
            return RawProcessResult(
                standardOutput: "",
                standardError: "",
                launchError: error.localizedDescription
            )
        }
        lock.unlock()

        process.waitUntilExit()
        let exitCode = process.terminationStatus

        lock.lock()
        isFinished = true
        let terminationReason = self.terminationReason
        self.process = nil
        lock.unlock()

        try? stdoutHandle.close()
        try? stderrHandle.close()

        let standardOutput = Self.readOutput(at: stdoutURL)
        let standardError = Self.readOutput(at: stderrURL)

        return RawProcessResult(
            exitCode: exitCode,
            standardOutput: standardOutput,
            standardError: standardError,
            terminationReason: terminationReason
        )
    }

    func requestTermination(reason: ProcessTerminationReason) {
        lock.lock()
        defer { lock.unlock() }

        guard !isFinished, terminationReason == nil else {
            return
        }

        terminationReason = reason
        if let process, process.isRunning {
            process.terminate()
        }
    }

    func forceTerminate() {
        lock.lock()
        defer { lock.unlock() }

        guard
            !isFinished,
            terminationReason != nil,
            let process,
            process.isRunning
        else {
            return
        }

        _ = Darwin.kill(process.processIdentifier, SIGKILL)
    }

    private static func readOutput(at url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }
}
