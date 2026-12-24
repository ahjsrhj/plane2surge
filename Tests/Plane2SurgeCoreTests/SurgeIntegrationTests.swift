import Foundation
import Testing

@testable import Plane2SurgeCore

@Suite("Surge 集成")
struct SurgeIntegrationTests {
    @Test("首次写入直接创建目标文件且不产生备份")
    func firstWriteCreatesFileWithoutBackup() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let writer = ProfileWriter(backupDirectory: fixture.backupDirectory)
        let targetPath = fixture.root
            .appendingPathComponent("nested/node.dconf")
            .path

        #expect(writer.readExistingContent(at: targetPath) == nil)

        let backup = try writer.writeAtomic(
            content: "first-content",
            to: targetPath,
            maxBackupCount: 3
        )

        #expect(backup == nil)
        #expect(writer.readExistingContent(at: targetPath) == "first-content")
        #expect(writer.listBackups().isEmpty)
    }

    @Test("覆盖写入前备份旧内容")
    func overwriteCreatesBackup() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let writer = ProfileWriter(backupDirectory: fixture.backupDirectory)
        let targetPath = fixture.root.appendingPathComponent("node.dconf").path
        let oldContent = "old-content"
        let newContent = "new-content"

        _ = try writer.writeAtomic(
            content: oldContent,
            to: targetPath,
            maxBackupCount: 5
        )
        let backup = try #require(
            try writer.writeAtomic(
                content: newContent,
                to: targetPath,
                maxBackupCount: 5
            )
        )

        #expect(backup.fileName.hasPrefix("node.dconf."))
        #expect(backup.fileSize == Int64(oldContent.utf8.count))
        #expect(
            try String(contentsOf: backup.fileURL, encoding: .utf8) == oldContent
        )
        #expect(writer.readExistingContent(at: targetPath) == newContent)
        #expect(writer.listBackups().map(\.fileName) == [backup.fileName])
    }

    @Test("备份数量上限会裁剪最旧记录")
    func backupLimitPrunesOldestEntries() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let writer = ProfileWriter(backupDirectory: fixture.backupDirectory)
        let targetPath = fixture.root.appendingPathComponent("node.dconf").path

        _ = try writer.writeAtomic(
            content: "v0",
            to: targetPath,
            maxBackupCount: 2
        )
        for version in 1...5 {
            _ = try writer.writeAtomic(
                content: "v\(version)",
                to: targetPath,
                maxBackupCount: 2
            )
        }

        let backups = writer.listBackups()
        let contents = try backups.map {
            try String(contentsOf: $0.fileURL, encoding: .utf8)
        }

        #expect(backups.count == 2)
        #expect(contents == ["v4", "v3"])
        #expect(writer.readExistingContent(at: targetPath) == "v5")
    }

    @Test("备份列表按创建时间倒序排列")
    func backupListIsNewestFirst() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let writer = ProfileWriter(backupDirectory: fixture.backupDirectory)
        let targetPath = fixture.root.appendingPathComponent("node.dconf").path

        _ = try writer.writeAtomic(
            content: "v0",
            to: targetPath,
            maxBackupCount: 10
        )
        for version in 1...3 {
            _ = try writer.writeAtomic(
                content: "v\(version)",
                to: targetPath,
                maxBackupCount: 10
            )
        }

        let backups = writer.listBackups()
        let contents = try backups.map {
            try String(contentsOf: $0.fileURL, encoding: .utf8)
        }

        #expect(contents == ["v2", "v1", "v0"])
        #expect(backups[0].createdAt > backups[1].createdAt)
        #expect(backups[1].createdAt > backups[2].createdAt)
    }

    @Test("回滚会恢复指定备份并保留当前版本备份")
    func restoreRecoversSelectedBackup() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let writer = ProfileWriter(backupDirectory: fixture.backupDirectory)
        let targetPath = fixture.root.appendingPathComponent("node.dconf").path

        _ = try writer.writeAtomic(
            content: "v0",
            to: targetPath,
            maxBackupCount: 3
        )
        _ = try writer.writeAtomic(
            content: "v1",
            to: targetPath,
            maxBackupCount: 3
        )
        _ = try writer.writeAtomic(
            content: "v2",
            to: targetPath,
            maxBackupCount: 3
        )

        let oldestBackup = try #require(writer.listBackups().last)
        try writer.restore(
            backup: oldestBackup,
            to: targetPath,
            maxBackupCount: 3
        )

        #expect(writer.readExistingContent(at: targetPath) == "v0")

        let backups = writer.listBackups()
        let contents = try backups.map {
            try String(contentsOf: $0.fileURL, encoding: .utf8)
        }
        #expect(backups.count == 3)
        #expect(contents == ["v2", "v1", "v0"])
    }

    @Test("行级 Diff 正确统计新增删除并保留行号内容")
    func profileDiffReportsChanges() {
        let oldContent = """
            [General]
            dns-server = system
            loglevel = notify

            [Proxy]
            old-node = ss, 192.0.2.1, 443, encrypt-method=aes-128-gcm, password=old
            """
        let newContent = """
            [General]
            dns-server = 192.0.2.53
            loglevel = notify

            [Proxy]
            old-node = ss, 192.0.2.1, 443, encrypt-method=aes-128-gcm, password=old
            new-node = hysteria2, 192.0.2.2, 443, password=new, sni=example.com
            """

        let result = ProfileDiff.compare(old: oldContent, new: newContent)

        #expect(result.addedCount == 2)
        #expect(result.removedCount == 1)
        #expect(result.unchangedCount == 5)
        #expect(
            result.lines.map(\.kind)
                == [
                    .unchanged,
                    .removed,
                    .added,
                    .unchanged,
                    .unchanged,
                    .unchanged,
                    .unchanged,
                    .added,
                ]
        )

        let removedLine = result.lines[1]
        #expect(removedLine.oldLineNumber == 2)
        #expect(removedLine.newLineNumber == nil)
        #expect(removedLine.text == "dns-server = system")

        let changedLine = result.lines[2]
        #expect(changedLine.oldLineNumber == nil)
        #expect(changedLine.newLineNumber == 2)
        #expect(changedLine.text == "dns-server = 192.0.2.53")

        let addedLine = result.lines[7]
        #expect(addedLine.oldLineNumber == nil)
        #expect(addedLine.newLineNumber == 7)
        #expect(
            addedLine.text
                == "new-node = hysteria2, 192.0.2.2, 443, password=new, sni=example.com"
        )
        #expect(
            result.lines
                == ProfileDiff.diff(from: oldContent, to: newContent)
        )
    }

    @Test("大文件少量改动时 Diff 仍保持准确统计")
    func profileDiffHandlesLargeInput() {
        let originalLines = (1...12_000).map { "line-\($0)" }
        var updatedLines = originalLines
        updatedLines[6_000] = "changed-line"
        updatedLines.insert("inserted-line", at: 8_000)

        let result = ProfileDiff.compare(
            old: originalLines.joined(separator: "\n"),
            new: updatedLines.joined(separator: "\n")
        )

        #expect(result.addedCount == 2)
        #expect(result.removedCount == 1)
        #expect(result.unchangedCount == 11_999)
        #expect(result.lines.count == 12_002)
    }

    @Test("CLI 路径不存在时返回不可用")
    func missingCLIIsUnavailable() throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let missingPath = fixture.root.appendingPathComponent("missing-surge-cli").path

        #expect(!SurgeCLIRunner().isCLIAvailable(at: missingPath))
    }

    @Test("reload 成功时捕获合并输出")
    func reloadSuccessWithMockCLI() async throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let scriptURL = try fixture.makeExecutableScript(
            name: "mock-surge-success",
            body: """
                if [ "$1" != "reload" ]; then
                  echo "unexpected argument: $1" >&2
                  exit 9
                fi
                echo "reload-ok"
                echo "reload-warning" >&2
                exit 0
                """
        )

        let result = await SurgeCLIRunner().reload(
            cliPath: scriptURL.path,
            timeoutSeconds: 5
        )

        #expect(result.status == .passed)
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.contains("reload-ok"))
        #expect(result.standardError.contains("reload-warning"))
        #expect(result.message?.contains("reload-ok") == true)
        #expect(result.message?.contains("reload-warning") == true)
    }

    @Test("reload 失败时返回非零退出码和错误信息")
    func reloadFailureWithMockCLI() async throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let scriptURL = try fixture.makeExecutableScript(
            name: "mock-surge-failure",
            body: """
                echo "mock reload failed" >&2
                exit 7
                """
        )

        let result = await SurgeCLIRunner().reload(
            cliPath: scriptURL.path,
            timeoutSeconds: 5
        )

        #expect(result.status == .failed)
        #expect(result.exitCode == 7)
        #expect(result.standardError.contains("mock reload failed"))
        #expect(result.message?.contains("mock reload failed") == true)
    }

    @Test("reload 超时会终止 mock 进程")
    func reloadTimesOutWithMockCLI() async throws {
        let fixture = try IntegrationFixture()
        defer { fixture.cleanup() }

        let scriptURL = try fixture.makeExecutableScript(
            name: "mock-surge-timeout",
            body: """
                exec /bin/sleep 5
                """
        )

        let result = await SurgeCLIRunner().reload(
            cliPath: scriptURL.path,
            timeoutSeconds: 0.2
        )

        #expect(result.status == .failed)
        #expect(result.message?.contains("超时") == true)
    }

    @Test("真实 surge-cli 校验合法与非法 Surge 6 节点")
    func realSurgeCLIValidation() async {
        let runner = SurgeCLIRunner()
        let cliPath = AppConfig.defaultSurgeCLIPath

        guard runner.isCLIAvailable(at: cliPath) else {
            return
        }

        let validNodes = """
            [Proxy]
            ss-node = ss, 192.0.2.10, 8388, encrypt-method=aes-128-gcm, password=test-password, udp-relay=true
            hysteria-node = hysteria2, 192.0.2.11, 443, password=test-password, sni=example.com
            vmess-node = vmess, 192.0.2.12, 443, username=00000000-0000-4000-8000-000000000001, tls=true, vmess-aead=true
            """
        let invalidNodes = """
            [Proxy]
            invalid-node = unsupported-protocol, 192.0.2.10, 443
            """

        let validResult = await runner.validateProxyDconf(
            validNodes,
            cliPath: cliPath
        )
        #expect(validResult.status == .passed, "合法 Surge 6 节点应通过校验")

        let invalidResult = await runner.validateProxyDconf(
            invalidNodes,
            cliPath: cliPath
        )
        #expect(invalidResult.status == .failed, "非法协议名应校验失败")
        #expect(invalidResult.message?.isEmpty == false)
    }
}

private struct IntegrationFixture {
    let root: URL

    var backupDirectory: URL {
        root.appendingPathComponent("backups", isDirectory: true)
    }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Plane2SurgeIntegrationTests-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
    }

    func makeExecutableScript(name: String, body: String) throws -> URL {
        let scriptURL = root.appendingPathComponent(name)
        let content = "#!/bin/sh\n\(body)\n"
        try Data(content.utf8).write(to: scriptURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: scriptURL.path
        )
        return scriptURL
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
