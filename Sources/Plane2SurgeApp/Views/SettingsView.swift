import AppKit
import Foundation
import Plane2SurgeCore
import SwiftUI

@MainActor
struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel

    @State private var pendingRestore: BackupEntry?
    @State private var showRestoreConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("输出与设置")
                        .font(.title2.bold())
                    Text("配置 Surge 输出位置、CLI 集成与历史备份策略。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                outputCard
                cliCard
                optionsCard
                backupCard
            }
            .padding(24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.refreshBackups()
        }
        .alert(
            "恢复历史备份？",
            isPresented: $showRestoreConfirmation,
            presenting: pendingRestore
        ) { backup in
            Button("恢复并覆盖当前文件", role: .destructive) {
                viewModel.restoreBackup(backup)
                pendingRestore = nil
            }
            Button("取消", role: .cancel) {
                pendingRestore = nil
            }
        } message: { backup in
            Text(
                "将用备份「\(backup.fileName)」覆盖：\n\(viewModel.config.outputFilePath)\n\n当前文件会先自动另存为一份新备份。"
            )
        }
    }

    private var outputCard: some View {
        EditorCard(
            title: "输出文件",
            systemImage: "doc.badge.gearshape",
            subtitle: "生成结果以原子替换方式写入此位置"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LabeledField(
                    title: "文件路径",
                    description: "默认使用 iCloud 中的 node.dconf；若目标文件已存在，覆盖前会自动创建备份。"
                ) {
                    HStack(spacing: 8) {
                        TextField(
                            AppConfig.defaultOutputFilePath,
                            text: $viewModel.config.outputFilePath
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                        Menu {
                            Button("选择现有文件…") {
                                chooseExistingOutputFile()
                            }
                            Button("选择或新建文件…") {
                                chooseNewOutputFile()
                            }
                        } label: {
                            Label("选择…", systemImage: "folder")
                        }
                        .help("使用 NSOpenPanel 选择现有文件，或使用 NSSavePanel 指定新位置")

                        Button("默认") {
                            viewModel.config.outputFilePath =
                                AppConfig.defaultOutputFilePath
                        }
                        .disabled(
                            viewModel.config.outputFilePath
                                == AppConfig.defaultOutputFilePath
                        )
                        .help("恢复默认 iCloud 输出路径")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Label(
                    "写入前会校验目标目录并自动创建缺失的父目录。",
                    systemImage: "checkmark.shield"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var cliCard: some View {
        EditorCard(
            title: "surge-cli 集成",
            systemImage: "terminal",
            subtitle: "用于生成预览校验与「保存并重载 Surge」"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("当前状态")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    StatusBadge(
                        title: viewModel.isSurgeCLIAvailable
                            ? "surge-cli 可用"
                            : "未找到 surge-cli",
                        systemImage: viewModel.isSurgeCLIAvailable
                            ? "checkmark.seal.fill"
                            : "exclamationmark.triangle.fill",
                        tint: viewModel.isSurgeCLIAvailable ? .green : .orange
                    )

                    Spacer()

                    Button {
                        viewModel.refreshCLIStatus()
                    } label: {
                        Label("重新检测", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                LabeledField(
                    title: "CLI 路径",
                    description: "生成预览时执行 --check；保存并重载时执行 reload。"
                ) {
                    HStack(spacing: 8) {
                        TextField(
                            AppConfig.defaultSurgeCLIPath,
                            text: $viewModel.config.surgeCLIPath
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                        Button {
                            chooseCLIExecutable()
                        } label: {
                            Label("浏览…", systemImage: "folder")
                        }

                        Button("默认") {
                            viewModel.config.surgeCLIPath =
                                AppConfig.defaultSurgeCLIPath
                            viewModel.refreshCLIStatus()
                        }
                        .disabled(
                            viewModel.config.surgeCLIPath
                                == AppConfig.defaultSurgeCLIPath
                        )
                        .help("恢复 Surge 默认 CLI 路径")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !viewModel.isSurgeCLIAvailable {
                    NoticeBanner(
                        title: "未找到可执行的 surge-cli",
                        message: "仍可生成并保存配置，但无法执行 --check 校验和 Surge 重载。",
                        style: .warning
                    )
                }
            }
        }
    }

    private var optionsCard: some View {
        EditorCard(
            title: "输出与备份选项",
            systemImage: "slider.horizontal.3",
            subtitle: "控制文件头注释与历史版本保留数量"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $viewModel.config.includeHeaderTimestamp) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在输出顶部包含生成时间戳注释")
                        Text("默认关闭，保持纯净的 [Proxy] 配置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("备份保留份数")
                            .font(.subheadline)
                        Text("设为 0 表示不保留历史备份；新写入时按上限裁剪。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text("\(viewModel.config.maxBackupCount) 份")
                        .font(.callout.monospacedDigit().weight(.medium))

                    Stepper(
                        "备份保留份数",
                        value: $viewModel.config.maxBackupCount,
                        in: 0...100,
                        step: 1
                    )
                    .labelsHidden()
                }

                if let persistenceError = viewModel.persistenceError {
                    NoticeBanner(
                        title: "配置自动保存失败",
                        message: persistenceError,
                        style: .error
                    )
                }
            }
        }
    }

    private var backupCard: some View {
        EditorCard(
            title: "历史备份",
            systemImage: "clock.arrow.circlepath",
            subtitle: "每次覆盖已有目标文件前自动创建"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(viewModel.backups.count) 份备份")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Spacer()

                    Button {
                        viewModel.refreshBackups()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if let backupStatus = viewModel.backupStatus {
                    backupStatusBanner(backupStatus)
                }

                if viewModel.backups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.badge.questionmark")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        Text("暂无历史备份")
                            .font(.subheadline.weight(.medium))
                        Text("下一次覆盖已有 node.dconf 时会自动创建第一份备份。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                    .background(
                        Color(nsColor: .windowBackgroundColor).opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(viewModel.backups) { backup in
                            BackupRow(
                                backup: backup,
                                isDisabled: viewModel.isRestoringBackup
                            ) {
                                pendingRestore = backup
                                showRestoreConfirmation = true
                            }
                        }
                    }
                }

                Text("恢复历史备份前会再次确认，并先把当前目标文件另存为一份新备份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func backupStatusBanner(
        _ status: BackupOperationStatus
    ) -> some View {
        switch status {
        case .restored(let backupName, let targetPath):
            NoticeBanner(
                title: "已恢复历史备份",
                message: "已用「\(backupName)」覆盖：\(targetPath)",
                style: .success
            )

        case .failed(let message):
            NoticeBanner(
                title: "恢复备份失败",
                message: message,
                style: .error
            )
        }
    }

    private func chooseExistingOutputFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 Surge 配置文件"
        panel.message = "选择现有的 node.dconf 或其他 Surge 配置文件"
        panel.prompt = "选择"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        configureDirectory(
            for: panel,
            currentPath: viewModel.config.outputFilePath
        )

        if panel.runModal() == .OK, let url = panel.url {
            viewModel.config.outputFilePath = url.path
        }
    }

    private func chooseNewOutputFile() {
        let panel = NSSavePanel()
        panel.title = "选择 Surge 配置输出位置"
        panel.message = "选择已有文件进行覆盖，或输入新的文件名"
        panel.prompt = "选择"
        panel.canCreateDirectories = true

        let currentURL = URL(
            fileURLWithPath: expandedPath(viewModel.config.outputFilePath)
        )
        let fileName = currentURL.lastPathComponent
        panel.nameFieldStringValue = fileName.isEmpty ? "node.dconf" : fileName
        let directory = currentURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: directory.path) {
            panel.directoryURL = directory
        }

        if panel.runModal() == .OK, let url = panel.url {
            viewModel.config.outputFilePath = url.path
        }
    }

    private func chooseCLIExecutable() {
        let panel = NSOpenPanel()
        panel.title = "选择 surge-cli"
        panel.message = "选择 Surge 自带的 surge-cli 可执行文件"
        panel.prompt = "选择"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        configureDirectory(
            for: panel,
            currentPath: viewModel.config.surgeCLIPath
        )

        if panel.runModal() == .OK, let url = panel.url {
            viewModel.config.surgeCLIPath = url.path
            viewModel.refreshCLIStatus()
        }
    }

    private func configureDirectory(
        for panel: NSOpenPanel,
        currentPath: String
    ) {
        let directory = URL(
            fileURLWithPath: expandedPath(currentPath)
        ).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: directory.path) {
            panel.directoryURL = directory
        }
    }

    private func expandedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        return (trimmed as NSString).expandingTildeInPath
    }
}

@MainActor
private struct BackupRow: View {
    let backup: BackupEntry
    let isDisabled: Bool
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .foregroundStyle(.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(backup.fileName)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                HStack(spacing: 6) {
                    Label(
                        backup.createdAt.formatted(
                            date: .abbreviated,
                            time: .standard
                        ),
                        systemImage: "clock"
                    )
                    Text("·")
                    Text(formattedSize)
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onRestore) {
                Label("恢复", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isDisabled)
            .help("恢复此备份（需要确认）")
        }
        .padding(10)
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(0.62),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    Color(nsColor: .separatorColor).opacity(0.30),
                    lineWidth: 1
                )
        }
    }

    private var formattedSize: String {
        ByteCountFormatter.string(
            fromByteCount: backup.fileSize,
            countStyle: .file
        )
    }
}
