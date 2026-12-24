import AppKit
import Foundation
import Plane2SurgeCore
import SwiftUI

private enum PreviewTab: String, CaseIterable, Identifiable {
    case configuration
    case diff
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .configuration:
            return "配置预览"
        case .diff:
            return "差异对比 (Diff)"
        case .diagnostics:
            return "诊断与过滤明细"
        }
    }

    var systemImage: String {
        switch self {
        case .configuration:
            return "doc.plaintext"
        case .diff:
            return "plus.forwardslash.minus"
        case .diagnostics:
            return "stethoscope"
        }
    }
}

@MainActor
struct PreviewSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    let report: GenerationReport

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: PreviewTab = .configuration
    @State private var showValidationLog = false
    @State private var didCopy = false
    @State private var showSaveConfirmation = false
    @State private var pendingReload = false

    var body: some View {
        VStack(spacing: 0) {
            summaryBar

            Divider()

            tabPicker

            Divider()

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footer
        }
        .frame(width: 900, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("配置校验未通过", isPresented: $showSaveConfirmation) {
            Button("仍然保存", role: .destructive) {
                Task {
                    await viewModel.savePreview(shouldReload: pendingReload)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("surge-cli --check 返回失败。该配置可能无法被 Surge 正常加载，是否仍要继续保存？")
        }
        .onChange(of: report.id) { _, _ in
            selectedTab = .configuration
            showValidationLog = false
            didCopy = false
            showSaveConfirmation = false
        }
    }

    private var summaryBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("配置预览")
                        .font(.title2.bold())

                    Text(outputPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer()

                validationControls
            }

            HStack(spacing: 10) {
                MetricTile(
                    title: "总节点",
                    value: "\(report.generatedNodeCount)",
                    systemImage: "shippingbox.fill",
                    tint: .accentColor
                )
                MetricTile(
                    title: "已过滤",
                    value: "\(report.filteredNodeCount)",
                    systemImage: "line.3.horizontal.decrease.circle.fill",
                    tint: .blue
                )
                MetricTile(
                    title: "跳过",
                    value: "\(report.skippedNodeCount)",
                    systemImage: "nosign",
                    tint: report.skippedNodeCount > 0
                        ? .orange
                        : Color(nsColor: .secondaryLabelColor)
                )
                MetricTile(
                    title: "告警",
                    value: "\(report.warnings.count)",
                    systemImage: "exclamationmark.triangle.fill",
                    tint: report.warnings.isEmpty
                        ? Color(nsColor: .secondaryLabelColor)
                        : .orange
                )
            }

            sourceSummary

            if showValidationLog, viewModel.previewCLIState == .failed {
                validationLog
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var validationControls: some View {
        switch viewModel.previewCLIState {
        case .passed:
            StatusBadge(
                title: "surge-cli 校验通过",
                systemImage: "checkmark.seal.fill",
                tint: .green
            )

        case .failed:
            HStack(spacing: 8) {
                StatusBadge(
                    title: "surge-cli 校验失败",
                    systemImage: "xmark.octagon.fill",
                    tint: .red
                )

                Button(showValidationLog ? "收起错误日志" : "展开完整错误日志") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showValidationLog.toggle()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .unavailable:
            StatusBadge(
                title: "未找到 surge-cli",
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
            .help("请到「输出与设置」检查 surge-cli 路径")

        case .notRun:
            StatusBadge(
                title: "未执行校验",
                systemImage: "minus.circle",
                tint: Color(nsColor: .secondaryLabelColor)
            )
        }
    }

    private var sourceSummary: some View {
        Group {
            if report.fetchSummaries.isEmpty {
                Label("本次没有可统计的订阅来源", systemImage: "tray")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(report.fetchSummaries) { summary in
                            HStack(spacing: 6) {
                                Image(
                                    systemName: summary.errorMessage == nil
                                        ? "dot.radiowaves.left.and.right"
                                        : "exclamationmark.triangle.fill"
                                )
                                .font(.caption2)
                                .foregroundStyle(
                                    summary.errorMessage == nil
                                        ? Color.accentColor
                                        : Color.red
                                )

                                Text(
                                    summary.groupName.isEmpty
                                        ? "未命名订阅"
                                        : summary.groupName
                                )
                                .font(.caption.weight(.medium))
                                .lineLimit(1)

                                Text(
                                    "\(summary.acceptedNodeCount)/\(summary.rawNodeCount)"
                                )
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)

                                if summary.filteredNodeCount > 0 {
                                    Text("过滤 \(summary.filteredNodeCount)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                if summary.skippedNodeCount > 0 {
                                    Text("跳过 \(summary.skippedNodeCount)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.orange)
                                }

                                if summary.usedCachedResponse {
                                    Text("缓存")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.orange)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Color(nsColor: .windowBackgroundColor).opacity(0.65),
                                in: Capsule(style: .continuous)
                            )
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        Color(nsColor: .separatorColor).opacity(0.35),
                                        lineWidth: 1
                                    )
                            }
                            .help(summary.errorMessage ?? summary.url)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var validationLog: some View {
        let logText = validationLogText

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("surge-cli --check 完整错误日志")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                Spacer()
                if let exitCode = report.validation?.exitCode {
                    Text("退出码 \(exitCode)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                Text(logText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 132)
            .background(
                Color.red.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.22), lineWidth: 1)
            }
        }
    }

    private var tabPicker: some View {
        HStack {
            Spacer()
            Picker("预览内容", selection: $selectedTab) {
                ForEach(PreviewTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            Spacer()
        }
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .configuration:
            configurationTab
        case .diff:
            diffTab
        case .diagnostics:
            diagnosticsTab
        }
    }

    private var configurationTab: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(contentLineCount) 行 · UTF-8")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Spacer()

                Button {
                    copyConfiguration()
                } label: {
                    Label(
                        didCopy ? "已复制" : "复制配置",
                        systemImage: didCopy ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(report.content.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(
                    report.content.isEmpty
                        ? "# 暂无配置内容"
                        : report.content
                )
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    @ViewBuilder
    private var diffTab: some View {
        if !viewModel.previewHasExistingOutputFile {
            firstCreationView
        } else if let diff = viewModel.previewDiff {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("与现有目标文件逐行对比")
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    if diff.addedCount == 0, diff.removedCount == 0 {
                        Label("配置无变化", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }

                    Text("+\(diff.addedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.green)
                    Text("-\(diff.removedCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                    Text("\(diff.unchangedCount) 行未变化")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(diff.lines) { line in
                            DiffRow(line: line)
                        }
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        } else {
            ProgressView("正在计算差异…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var firstCreationView: some View {
        VStack(spacing: 13) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.tint)

            Text("首次创建配置文件")
                .font(.title3.bold())

            Text(outputPath)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)

            if let diff = viewModel.previewDiff {
                Text("将写入 \(diff.addedCount) 行配置")
                    .font(.subheadline.weight(.medium))
            }

            Text("目标文件尚不存在，因此没有旧内容可对比。首次保存不会生成旧文件备份；后续写入会自动保留历史版本。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var diagnosticsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DiagnosticSection(
                    title: "不支持而跳过的节点",
                    systemImage: "nosign",
                    count: renderSkippedItems.count,
                    emptyText: "没有被跳过的节点"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(renderSkippedItems) { item in
                            SkippedNodeRow(item: item, kind: .render)
                        }
                    }
                }

                DiagnosticSection(
                    title: "解析与处理告警",
                    systemImage: "exclamationmark.bubble.fill",
                    count: report.warnings.count,
                    emptyText: "没有解析或处理告警"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.warnings.indices, id: \.self) { index in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                                    .padding(.top, 2)
                                Text(report.warnings[index])
                                    .font(.callout)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                DiagnosticSection(
                    title: "被关键字过滤的节点",
                    systemImage: "line.3.horizontal.decrease.circle.fill",
                    count: filteredItems.count,
                    emptyText: "没有节点被关键字过滤"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(filteredItems) { item in
                            SkippedNodeRow(item: item, kind: .filter)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            saveStatusView

            HStack(spacing: 10) {
                Text("保存采用原子替换；已有目标文件会先创建备份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(viewModel.isSaving)

                Button("仅保存") {
                    requestSave(shouldReload: false)
                }
                .disabled(viewModel.isSaving)

                Button {
                    requestSave(shouldReload: true)
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isSaving {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(
                            viewModel.isSaving
                                ? "正在保存…"
                                : "保存并重载 Surge"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(viewModel.isSaving)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var saveStatusView: some View {
        switch viewModel.saveStatus {
        case .idle:
            EmptyView()

        case .failed(let message):
            NoticeBanner(
                title: "保存失败",
                message: message,
                style: .error
            )

        case .saved(let path, let backup, let didReload, let reloadResult):
            if didReload, reloadResult?.status == .passed {
                NoticeBanner(
                    title: "配置已保存并重载 Surge",
                    message: savedMessage(path: path, backup: backup),
                    style: .success
                )
            } else if didReload {
                NoticeBanner(
                    title: "配置已保存，但 Surge 重载失败",
                    message: reloadFailureMessage(
                        path: path,
                        backup: backup,
                        reloadResult: reloadResult
                    ),
                    style: .error
                )
            } else {
                NoticeBanner(
                    title: "配置已保存（未重载）",
                    message: savedMessage(path: path, backup: backup),
                    style: .success
                )
            }
        }
    }

    private var outputPath: String {
        report.outputFilePath ?? viewModel.config.outputFilePath
    }

    private var contentLineCount: Int {
        guard !report.content.isEmpty else {
            return 0
        }
        return report.content
            .split(separator: "\n", omittingEmptySubsequences: false)
            .count
    }

    private var renderSkippedItems: [SkippedNodeItem] {
        report.skippedItems.filter { $0.stage != "filter" }
    }

    private var filteredItems: [SkippedNodeItem] {
        report.skippedItems.filter { $0.stage == "filter" }
    }

    private var validationLogText: String {
        guard let validation = report.validation else {
            return "没有可显示的校验结果。"
        }

        var sections: [String] = []
        if let message = validation.message?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !message.isEmpty
        {
            sections.append(message)
        }

        let standardOutput = validation.standardOutput
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !standardOutput.isEmpty {
            sections.append("STDOUT:\n\(standardOutput)")
        }

        let standardError = validation.standardError
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !standardError.isEmpty {
            sections.append("STDERR:\n\(standardError)")
        }

        if sections.isEmpty {
            sections.append("surge-cli --check 返回失败，但没有输出错误信息。")
        }
        return sections.joined(separator: "\n\n")
    }

    private func copyConfiguration() {
        NSPasteboard.general.clearContents()
        _ = NSPasteboard.general.setString(
            report.content,
            forType: .string
        )
        didCopy = true
    }

    private func requestSave(shouldReload: Bool) {
        guard !viewModel.isSaving else {
            return
        }

        if viewModel.previewCLIState == .failed {
            pendingReload = shouldReload
            showSaveConfirmation = true
        } else {
            Task {
                await viewModel.savePreview(shouldReload: shouldReload)
            }
        }
    }

    private func savedMessage(
        path: String,
        backup: BackupEntry?
    ) -> String {
        var lines = ["已写入：\(path)"]
        if let backup {
            lines.append("原文件备份：\(backup.fileName)")
        } else {
            lines.append("未生成旧文件备份（首次写入或备份保留数为 0）。")
        }
        return lines.joined(separator: "\n")
    }

    private func reloadFailureMessage(
        path: String,
        backup: BackupEntry?,
        reloadResult: ValidationResult?
    ) -> String {
        var lines = ["配置文件已成功写入：\(path)"]
        if let backup {
            lines.append("原文件备份：\(backup.fileName)")
        }

        guard let reloadResult else {
            lines.append("Surge 重载未返回结果。")
            return lines.joined(separator: "\n")
        }

        if let message = reloadResult.message?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !message.isEmpty
        {
            lines.append(message)
        }

        let standardOutput = reloadResult.standardOutput
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !standardOutput.isEmpty,
           !lines.contains(where: { $0.contains(standardOutput) })
        {
            lines.append("STDOUT:\n\(standardOutput)")
        }

        let standardError = reloadResult.standardError
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !standardError.isEmpty,
           !lines.contains(where: { $0.contains(standardError) })
        {
            lines.append("STDERR:\n\(standardError)")
        }

        if lines.count == 1 {
            lines.append("Surge 重载失败，但没有返回错误信息。")
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
private struct MetricTile: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(value)
                .font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tint.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }
}

@MainActor
private struct DiffRow: View {
    let line: DiffLine

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(line.oldLineNumber.map(String.init) ?? "")
                .frame(width: 42, alignment: .trailing)
                .foregroundStyle(.tertiary)

            Text(line.newLineNumber.map(String.init) ?? "")
                .frame(width: 42, alignment: .trailing)
                .foregroundStyle(.tertiary)

            Text(sign)
                .frame(width: 24)
                .foregroundStyle(signColor)

            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(signColor)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 2)
        .padding(.trailing, 12)
        .background(rowBackground)
    }

    private var sign: String {
        switch line.kind {
        case .unchanged:
            return " "
        case .added:
            return "+"
        case .removed:
            return "-"
        }
    }

    private var signColor: Color {
        switch line.kind {
        case .unchanged:
            return .primary
        case .added:
            return .green
        case .removed:
            return .red
        }
    }

    private var rowBackground: Color {
        switch line.kind {
        case .unchanged:
            return .clear
        case .added:
            return .green.opacity(0.12)
        case .removed:
            return .red.opacity(0.11)
        }
    }
}

@MainActor
private struct DiagnosticSection<Content: View>: View {
    let title: String
    let systemImage: String
    let count: Int
    let emptyText: String
    let content: Content

    init(
        title: String,
        systemImage: String,
        count: Int,
        emptyText: String,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.count = count
        self.emptyText = emptyText
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Color.secondary.opacity(0.10),
                        in: Capsule(style: .continuous)
                    )
            }

            if count == 0 {
                Label(emptyText, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                content
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    Color(nsColor: .separatorColor).opacity(0.32),
                    lineWidth: 1
                )
        }
    }
}

@MainActor
private struct SkippedNodeRow: View {
    enum Kind {
        case render
        case filter
    }

    let item: SkippedNodeItem
    let kind: Kind

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: kind == .render ? "nosign" : "line.3.horizontal.decrease.circle")
                .font(.caption)
                .foregroundStyle(kind == .render ? Color.orange : Color.blue)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.originalName)
                        .font(.callout.weight(.medium))
                        .textSelection(.enabled)
                    Spacer()
                    Text(
                        item.groupName.isEmpty
                            ? "未命名订阅"
                            : item.groupName
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Text(reasonAndDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(0.55),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private var reasonAndDetail: String {
        let reasonText: String
        switch (kind, item.reason) {
        case (.filter, "excludedKeyword"):
            reasonText = "命中排除关键字"
        case (.filter, "notIncluded"):
            reasonText = "未命中包含关键字"
        case (.render, "unsupportedProtocol"):
            reasonText = "不支持的协议"
        case (.render, "renderFailed"):
            reasonText = "渲染失败"
        default:
            reasonText = item.reason
        }

        guard let detail = item.detail?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !detail.isEmpty,
            detail != item.reason
        else {
            return reasonText
        }
        return "\(reasonText)：\(detail)"
    }
}
