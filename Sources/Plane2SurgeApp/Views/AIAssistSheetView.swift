import AppKit
import Foundation
import Plane2SurgeCore
import SwiftUI

private enum AssistLoadState: Equatable {
    case loading
    case loaded
    case failed(String)
}

private enum AssistStage {
    case idle
    case checkingCLI
    case runningCodex
    case codexFailed(String)
    case manual
    case succeeded(AIAssistApplyOutcome)
}

@MainActor
struct AIAssistSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    let subscriptionID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var loadState: AssistLoadState = .loading
    @State private var nodes: [AssistNodeItem] = []
    @State private var searchText = ""
    @State private var stage: AssistStage = .idle
    @State private var manualPrompt = ""
    @State private var manualJSONText = ""
    @State private var manualErrorMessage: String?
    @State private var didCopyPrompt = false
    @State private var showPromptPreview = false
    @State private var codexLogText = ""
    @State private var showFailedCodexLog = false
    @State private var generationTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                loadContent
                stagePanel
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            footer
        }
        .frame(minWidth: 820, idealWidth: 900, minHeight: 620, idealHeight: 740)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(isBusy)
        .task {
            await loadNodes()
        }
        .onDisappear {
            generationTask?.cancel()
        }
    }

    private var currentSource: SubscriptionSource? {
        viewModel.subscription(id: subscriptionID)
    }

    private var disabledNodeCount: Int {
        nodes.filter { !$0.isEnabled }.count
    }

    private var renamedNodeCount: Int {
        nodes.filter(\.isRenamed).count
    }

    private var hasUserChanges: Bool {
        nodes.contains { $0.hasUserModification }
    }

    private var visibleNodeIndices: [Int] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return Array(nodes.indices)
        }
        return nodes.indices.filter { index in
            nodes[index].originalName.localizedCaseInsensitiveContains(query)
                || nodes[index].expectedName.localizedCaseInsensitiveContains(query)
        }
    }

    private var isBusy: Bool {
        switch stage {
        case .checkingCLI, .runningCodex:
            return true
        default:
            return false
        }
    }

    private var canGenerate: Bool {
        guard case .loaded = loadState else {
            return false
        }
        return !nodes.isEmpty && hasUserChanges && !isBusy
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(
                    Color.accentColor.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("辅助配置")
                    .font(.title2.bold())
                Text("关闭或修改节点名后，自动生成过滤与重命名配置并应用到当前订阅。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                AssistStatTile(
                    title: "总节点",
                    value: "\(nodes.count)",
                    systemImage: "shippingbox.fill",
                    tint: .accentColor
                )
                AssistStatTile(
                    title: "已关闭",
                    value: "\(disabledNodeCount)",
                    systemImage: "nosign",
                    tint: disabledNodeCount > 0
                        ? .orange
                        : Color(nsColor: .secondaryLabelColor)
                )
                AssistStatTile(
                    title: "已改名",
                    value: "\(renamedNodeCount)",
                    systemImage: "character.cursor.ibeam",
                    tint: renamedNodeCount > 0
                        ? .blue
                        : Color(nsColor: .secondaryLabelColor)
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var loadContent: some View {
        switch loadState {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在加载订阅节点…")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.32),
                        lineWidth: 1
                    )
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                NoticeBanner(
                    title: "加载节点失败",
                    message: message,
                    style: .error
                )
                HStack {
                    Spacer()
                    Button("重试") {
                        Task {
                            await loadNodes()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        case .loaded:
            nodeSection
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var nodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("搜索节点名称", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                    .disabled(isBusy)

                if !searchText.isEmpty {
                    Button("清除") {
                        searchText = ""
                    }
                    .buttonStyle(.borderless)
                    .disabled(isBusy)
                }

                Spacer()

                Text("显示 \(visibleNodeIndices.count) / \(nodes.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            nodeList
        }
    }

    @ViewBuilder
    private var nodeList: some View {
        if nodes.isEmpty {
            Text("没有可用于辅助配置的节点")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(0.32),
                            lineWidth: 1
                        )
                }
        } else if visibleNodeIndices.isEmpty {
            VStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("没有匹配“\(searchText)”的节点")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.32),
                        lineWidth: 1
                    )
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visibleNodeIndices, id: \.self) { index in
                        AssistNodeRow(
                            item: $nodes[index],
                            isBusy: isBusy
                        )
                        if index != visibleNodeIndices.last {
                            Divider()
                                .padding(.leading, 14)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.32),
                        lineWidth: 1
                    )
            }
        }
    }

    @ViewBuilder
    private var stagePanel: some View {
        switch stage {
        case .idle:
            EmptyView()

        case .checkingCLI:
            progressCard("正在检测 Codex CLI...", showLiveLog: false)

        case .runningCodex:
            progressCard("正在调用 Codex CLI 生成配置...", showLiveLog: true)

        case .codexFailed(let message):
            VStack(alignment: .leading, spacing: 12) {
                NoticeBanner(
                    title: "Codex CLI 生成失败",
                    message: message,
                    style: .error
                )

                if !codexLogText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 8) {
                        Button {
                            showFailedCodexLog.toggle()
                        } label: {
                            Label(
                                showFailedCodexLog ? "收起执行日志" : "查看执行日志",
                                systemImage: showFailedCodexLog ? "chevron.up" : "chevron.down"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            copyCodexLog()
                        } label: {
                            Label("复制日志", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()
                    }

                    if showFailedCodexLog {
                        codexLogConsole(height: 140)
                    }
                }

                HStack {
                    Spacer()
                    Button {
                        enterManualMode()
                    } label: {
                        Label("改用复制提示词手动配置", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

        case .manual:
            manualPanel

        case .succeeded(let outcome):
            successPanel(outcome)
        }
    }

    private func progressCard(_ message: String, showLiveLog: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)

                VStack(alignment: .leading, spacing: 3) {
                    Text(message)
                        .font(.callout.weight(.medium))
                    Text("请稍候，可在下方取消当前任务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if showLiveLog && !codexLogText.isEmpty {
                    Button {
                        copyCodexLog()
                    } label: {
                        Label("复制日志", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if showLiveLog {
                codexLogConsole(height: 170)
            }
        }
        .padding(14)
        .background(
            Color.accentColor.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(0.20),
                    lineWidth: 1
                )
        }
    }

    private func codexLogConsole(height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(
                        codexLogText.isEmpty
                            ? "等待 Codex CLI 输出日志..."
                            : codexLogText
                    )
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(codexLogText.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)

                    Color.clear
                        .frame(height: 1)
                        .id("codex-log-bottom")
                }
            }
            .frame(height: height)
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: 1
                    )
            }
            .onChange(of: codexLogText) { _, _ in
                proxy.scrollTo("codex-log-bottom", anchor: .bottom)
            }
        }
    }

    private var manualPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoticeBanner(
                title: "未检测到 Codex CLI",
                message: didCopyPrompt
                    ? "提示词已复制到剪贴板，请粘贴给外部 AI 生成 JSON 后贴回下方识别"
                    : "无法自动复制提示词，请展开提示词手动复制后粘贴给外部 AI 生成 JSON，再贴回下方识别",
                style: .warning
            )

            HStack(spacing: 8) {
                Button {
                    copyManualPrompt()
                } label: {
                    Label("重新复制提示词", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    showPromptPreview.toggle()
                } label: {
                    Label(
                        showPromptPreview ? "收起提示词" : "查看提示词",
                        systemImage: showPromptPreview
                            ? "chevron.up"
                            : "chevron.down"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }

            if showPromptPreview {
                ScrollView {
                    Text(manualPrompt)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 110)
                .background(
                    Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(0.55),
                            lineWidth: 1
                        )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("AI 返回 JSON")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $manualJSONText)
                    .font(.system(.callout, design: .monospaced))
                    .frame(height: 120)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(
                        Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(alignment: .topLeading) {
                        if manualJSONText.isEmpty {
                            Text("粘贴 AI 返回的 JSON...")
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 13)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                Color(nsColor: .separatorColor).opacity(0.55),
                                lineWidth: 1
                            )
                    }
            }

            if let manualErrorMessage {
                NoticeBanner(
                    title: "应用失败",
                    message: manualErrorMessage,
                    style: .error
                )
            }

            HStack(spacing: 10) {
                Button {
                    pasteFromClipboard()
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    applyManualJSON()
                } label: {
                    Label("识别并应用", systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    manualJSONText
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
                )
            }
        }
    }

    private func successPanel(_ outcome: AIAssistApplyOutcome) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NoticeBanner(
                title: "配置已应用",
                message: "已更新当前订阅并自动保存。",
                style: .success
            )

            VStack(alignment: .leading, spacing: 8) {
                assistSummaryRow(
                    title: "命名模式",
                    value: renameModeDescription(outcome.appliedRenameMode)
                )
                assistSummaryRow(
                    title: "新增禁用关键词",
                    value: outcome.addedExcludeKeywords.isEmpty
                        ? "无"
                        : outcome.addedExcludeKeywords.joined(separator: "、")
                )
                assistSummaryRow(
                    title: "AI 摘要",
                    value: trimmedText(outcome.summary) ?? "（无）"
                )
            }
            .padding(14)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.60),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.32),
                        lineWidth: 1
                    )
            }

            if !outcome.warnings.isEmpty {
                NoticeBanner(
                    title: "应用提示",
                    message: outcome.warnings.joined(separator: "\n"),
                    style: .warning
                )
            }
        }
    }

    private func assistSummaryRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)

            Text(value)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            footerStatus

            Spacer()

            footerControls
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var footerStatus: some View {
        switch stage {
        case .checkingCLI, .runningCodex:
            Text("Codex CLI 任务进行中，可随时取消。")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .manual:
            Text("粘贴外部 AI 返回的 JSON 后识别并应用。")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .succeeded:
            Text("配置已保存到当前订阅。")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .codexFailed:
            Text("可重新生成，或改用手动配置。")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .idle:
            if case .loaded = loadState {
                if hasUserChanges {
                    Text("已检测到 \(disabledNodeCount) 个关闭节点、\(renamedNodeCount) 个改名节点。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("请先关闭节点或修改期望节点名", systemImage: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } else if case .failed = loadState {
                Text("请先重试加载节点。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("正在加载节点…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var footerControls: some View {
        switch stage {
        case .checkingCLI, .runningCodex:
            Button("取消生成") {
                cancelGeneration()
            }
            .keyboardShortcut(.cancelAction)

        case .manual:
            Button("关闭") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

        case .succeeded:
            Button("关闭") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)

        case .codexFailed:
            Button("关闭") {
                dismiss()
            }
            Button("重新生成") {
                startGenerate()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canGenerate)

        case .idle:
            Button("关闭") {
                dismiss()
            }
            Button {
                startGenerate()
            } label: {
                Label("生成", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canGenerate)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func loadNodes() async {
        generationTask?.cancel()
        generationTask = nil
        stage = .idle
        manualErrorMessage = nil

        guard let source = currentSource else {
            nodes = []
            loadState = .failed("当前订阅不存在，请关闭弹窗后重试。")
            return
        }

        loadState = .loading
        do {
            let loadedNodes = try await viewModel.loadAssistNodes(for: source)
            guard !Task.isCancelled else {
                return
            }
            nodes = loadedNodes
            searchText = ""
            loadState = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else {
                return
            }
            nodes = []
            loadState = .failed("无法加载当前订阅节点：\(errorMessage(error))")
        }
    }

    private func startGenerate() {
        guard canGenerate, let source = currentSource else {
            return
        }

        let nodesSnapshot = nodes
        generationTask?.cancel()
        manualErrorMessage = nil
        codexLogText = ""
        showFailedCodexLog = false
        stage = .checkingCLI

        generationTask = Task {
            let installed = await viewModel.isCodexCLIInstalled()
            guard !Task.isCancelled else {
                return
            }

            if installed {
                stage = .runningCodex
                do {
                    let outcome = try await viewModel.runCodexAssistAndApply(
                        nodes: nodesSnapshot,
                        source: source,
                        onLogOutput: { chunk in
                            appendCodexLog(chunk)
                        }
                    )
                    guard !Task.isCancelled else {
                        return
                    }
                    generationTask = nil
                    stage = .succeeded(outcome)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else {
                        return
                    }
                    generationTask = nil
                    stage = .codexFailed(errorMessage(error))
                }
            } else {
                generationTask = nil
                enterManualMode(
                    source: source,
                    nodes: nodesSnapshot
                )
            }
        }
    }

    private func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        stage = .idle
    }

    private func enterManualMode(
        source: SubscriptionSource? = nil,
        nodes loadedNodes: [AssistNodeItem]? = nil
    ) {
        guard let targetSource = source ?? currentSource else {
            stage = .codexFailed("当前订阅不存在，无法生成提示词。")
            return
        }

        manualPrompt = viewModel.buildManualAssistPrompt(
            nodes: loadedNodes ?? nodes,
            source: targetSource
        )
        manualJSONText = ""
        manualErrorMessage = nil
        showPromptPreview = false
        copyManualPrompt()
        stage = .manual
    }

    private func copyManualPrompt() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        didCopyPrompt = pasteboard.setString(manualPrompt, forType: .string)
    }

    private func appendCodexLog(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        codexLogText.append(chunk)
        let maxCharacters = 100_000
        if codexLogText.count > maxCharacters {
            codexLogText = String(codexLogText.suffix(maxCharacters))
        }
    }

    private func copyCodexLog() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        _ = pasteboard.setString(codexLogText, forType: .string)
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            manualErrorMessage = "剪贴板中没有可粘贴的文本，请先复制 AI 返回的 JSON。"
            return
        }
        manualJSONText = text
        manualErrorMessage = nil
    }

    private func applyManualJSON() {
        manualErrorMessage = nil
        guard let source = currentSource else {
            manualErrorMessage = "当前订阅不存在，请关闭弹窗后重试。"
            return
        }

        do {
            let outcome = try viewModel.applyManualAssistJSON(
                manualJSONText,
                to: source
            )
            stage = .succeeded(outcome)
        } catch {
            manualErrorMessage = errorMessage(error)
        }
    }

    private func renameModeDescription(_ mode: RenameMode?) -> String {
        switch mode {
        case .regex:
            return "正则规则"
        case .javascript:
            return "JS 脚本"
        case nil:
            return "未修改"
        }
    }

    private func errorMessage(_ error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription {
            let trimmed = localized.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return error.localizedDescription
    }

    private func trimmedText(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

@MainActor
private struct AssistStatTile: View {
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
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(minWidth: 92, alignment: .leading)
        .background(
            tint.opacity(0.07),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }
}

@MainActor
private struct AssistNodeRow: View {
    @Binding var item: AssistNodeItem
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(item.originalName)
                .font(.callout)
                .foregroundStyle(item.isEnabled ? .primary : .secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(item.originalName)
                .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: $item.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(item.isEnabled ? "关闭此节点" : "启用此节点")
                .accessibilityLabel(
                    Text(item.isEnabled ? "关闭 \(item.originalName)" : "启用 \(item.originalName)")
                )

            TextField("期望节点名", text: $item.expectedName)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
                .frame(width: 260)
                .disabled(!item.isEnabled)
                .opacity(item.isEnabled ? 1 : 0.50)
                .help(item.isEnabled ? "修改该节点的期望名称" : "节点关闭时无法修改")
                .accessibilityLabel(Text("\(item.originalName) 的期望节点名"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            item.isEnabled
                ? Color.clear
                : Color.secondary.opacity(0.05)
        )
        .disabled(isBusy)
    }
}
