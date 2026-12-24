import AppKit
import Foundation
import Plane2SurgeCore
import SwiftUI

@MainActor
struct SubscriptionEditorView: View {
    @Binding var subscription: SubscriptionSource
    @ObservedObject var viewModel: AppViewModel

    @State private var isURLVisible = false
    @State private var sampleName = "🇯🇵 日本02｜高级专线"

    private let customUserAgentTag = "__custom_user_agent__"
    private let userAgentPresets = [
        AppConfig.defaultUserAgent,
        "Clash.Meta/1.18.0",
        "mihomo/1.18.0",
        "Shadowrocket/2.2.0",
        "Quantumult%20X/1.4.0",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("订阅设置")
                        .font(.title2.bold())
                    Text("配置订阅来源、节点命名和过滤规则；更改会自动保存。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                basicCard
                namingCard
                filteringCard
            }
            .padding(24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var basicCard: some View {
        EditorCard(
            title: "基础设置",
            systemImage: "link",
            subtitle: "订阅地址、分组名称与请求身份"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $subscription.isEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用此订阅")
                        Text("停用后生成配置时会跳过该订阅源。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                LabeledField(title: "组名") {
                    TextField("例如：机场 A", text: $subscription.groupName)
                        .textFieldStyle(.roundedBorder)
                }

                LabeledField(
                    title: "订阅链接",
                    description: "支持 Clash YAML、Surge 节点列表及常见 URI 订阅。"
                ) {
                    HStack(spacing: 8) {
                        Group {
                            if isURLVisible {
                                TextField(
                                    "https://example.com/subscription",
                                    text: $subscription.url
                                )
                            } else {
                                SecureField(
                                    "https://example.com/subscription",
                                    text: $subscription.url
                                )
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                        Button {
                            isURLVisible.toggle()
                        } label: {
                            Image(systemName: isURLVisible ? "eye.slash" : "eye")
                                .frame(width: 18)
                        }
                        .buttonStyle(.borderless)
                        .help(isURLVisible ? "隐藏订阅链接" : "显示订阅链接")
                        .accessibilityLabel(isURLVisible ? "隐藏订阅链接" : "显示订阅链接")
                    }
                }

                LabeledField(
                    title: "User-Agent",
                    description: "可从常用预设中选择，也可以直接编辑为任意自定义值。"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("User-Agent 预设", selection: userAgentPresetBinding) {
                            ForEach(userAgentPresets, id: \.self) { preset in
                                Text(preset).tag(preset)
                            }
                            Divider()
                            Text("自定义").tag(customUserAgentTag)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: 280, alignment: .leading)

                        TextField(
                            "自定义 User-Agent",
                            text: $subscription.userAgent
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    }
                }

                if let lastFetchDate = subscription.lastFetchDate {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(
                            "上次生成：\(lastFetchDate.formatted(date: .abbreviated, time: .shortened))"
                        )
                        Text("·")
                        Text("保留 \(subscription.lastNodeCount) 个节点")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var namingCard: some View {
        EditorCard(
            title: "节点命名规则",
            systemImage: "character.cursor.ibeam",
            subtitle: "按顺序应用已启用的正则规则，并实时查看最终名称"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $subscription.showCountryEmoji) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("展示国家 Emoji")
                        Text("根据名称关键词或原始旗帜 Emoji 自动识别国家/地区。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                HStack(spacing: 8) {
                    Text("重命名规则链")
                        .font(.subheadline.weight(.semibold))
                    Text("\(subscription.renameRules.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Color.secondary.opacity(0.10),
                            in: Capsule(style: .continuous)
                        )
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button("插入 {groupName}") {
                        insertGroupNamePlaceholder()
                    }
                    .help("追加到最后一条规则的替换模板")

                    Button("填入示例规则") {
                        subscription.renameRules =
                            SubscriptionSource.userExampleRenameRules
                    }
                    .help("使用内置的编号与组名示例规则")

                    Spacer()

                    Button {
                        subscription.renameRules.append(
                            RenameRule(pattern: "", replacement: "")
                        )
                    } label: {
                        Label("添加规则", systemImage: "plus")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if subscription.renameRules.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text("还没有重命名规则")
                            .font(.subheadline.weight(.medium))
                        Text("节点仍会执行 Emoji 处理与最终名称清理。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .background(
                        Color(nsColor: .windowBackgroundColor).opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                Color(nsColor: .separatorColor).opacity(0.55),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach($subscription.renameRules) { $rule in
                            RenameRuleEditor(
                                rule: $rule,
                                index: subscription.renameRules.firstIndex(where: {
                                    $0.id == rule.id
                                }) ?? 0,
                                total: subscription.renameRules.count,
                                onMoveUp: {
                                    moveRule(id: rule.id, offset: -1)
                                },
                                onMoveDown: {
                                    moveRule(id: rule.id, offset: 1)
                                },
                                onDelete: {
                                    deleteRule(id: rule.id)
                                }
                            )
                        }
                    }
                }

                Divider()

                renameSandbox
            }
        }
    }

    @ViewBuilder
    private var renameSandbox: some View {
        let preview = viewModel.previewRename(
            sampleName: sampleName,
            source: subscription
        )
        let steps = [
            RenameSandboxStep(
                id: 0,
                title: "原名",
                value: preview.originalName,
                systemImage: "tag"
            ),
            RenameSandboxStep(
                id: 1,
                title: "剥离 Emoji",
                value: preview.afterEmojiRemoval,
                systemImage: "face.smiling"
            ),
            RenameSandboxStep(
                id: 2,
                title: "应用重命名规则",
                value: preview.afterRename,
                systemImage: "text.badge.checkmark"
            ),
            RenameSandboxStep(
                id: 3,
                title: "最终名称",
                value: preview.finalName,
                systemImage: "checkmark.seal.fill",
                isFinal: true
            ),
        ]

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("实时规则试算沙盒", systemImage: "flask.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("随输入实时更新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("输入测试节点名", text: $sampleName)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

            VStack(alignment: .leading, spacing: 7) {
                ForEach(steps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: step.systemImage)
                            .foregroundStyle(
                                step.isFinal ? Color.accentColor : Color.secondary
                            )
                            .frame(width: 18)

                        Text(step.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 104, alignment: .leading)
                            .padding(.top, 1)

                        Text(step.value.isEmpty ? "（空）" : step.value)
                            .font(.system(.callout, design: .monospaced))
                            .fontWeight(step.isFinal ? .semibold : .regular)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        step.isFinal
                            ? Color.accentColor.opacity(0.10)
                            : Color(nsColor: .controlBackgroundColor).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                }
            }

            if let detectedCountry = preview.detectedCountry {
                Label(
                    "识别地区：\(detectedCountry.emoji) \(detectedCountry.name)（\(detectedCountry.code)）",
                    systemImage: "globe.asia.australia.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if !preview.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(preview.warnings.indices, id: \.self) { index in
                        Label(
                            preview.warnings[index],
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(14)
        .background(
            Color.accentColor.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(0.18),
                    lineWidth: 1
                )
        }
    }

    private var filteringCard: some View {
        EditorCard(
            title: "关键字过滤",
            systemImage: "line.3.horizontal.decrease.circle",
            subtitle: "先执行排除，再按需限制包含范围"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                KeywordEditor(
                    title: "排除关键字",
                    placeholder: "输入关键字，回车或逗号分隔多个",
                    hint: "命中任一词即过滤；排除规则始终优先于包含规则。",
                    keywords: $subscription.filter.excludeKeywords,
                    commonButtonTitle: "填充常用公告排除词",
                    commonKeywords: FilterConfig.commonJunkExcludeKeywords
                )

                Divider()

                KeywordEditor(
                    title: "包含关键字",
                    placeholder: "输入关键字，回车或逗号分隔多个",
                    hint: "留空则保留全部；填写后只保留命中任一关键字的节点。",
                    keywords: $subscription.filter.includeKeywords
                )

                Divider()

                Toggle(isOn: $subscription.filter.useRegex) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("使用正则匹配")
                        Text("排除规则优先于包含规则。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                if !filterRegexErrors.isEmpty {
                    NoticeBanner(
                        title: "过滤正则存在错误",
                        message: filterRegexErrors.joined(separator: "\n"),
                        style: .warning
                    )
                }
            }
        }
    }

    private var userAgentPresetBinding: Binding<String> {
        Binding(
            get: {
                userAgentPresets.contains(subscription.userAgent)
                    ? subscription.userAgent
                    : customUserAgentTag
            },
            set: { newValue in
                if newValue == customUserAgentTag {
                    if userAgentPresets.contains(subscription.userAgent) {
                        subscription.userAgent = ""
                    }
                } else {
                    subscription.userAgent = newValue
                }
            }
        )
    }

    private var filterRegexErrors: [String] {
        guard subscription.filter.useRegex else {
            return []
        }

        let keywords =
            subscription.filter.excludeKeywords
            + subscription.filter.includeKeywords
        return keywords.compactMap { keyword in
            let trimmed = keyword
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return nil
            }
            do {
                _ = try NSRegularExpression(
                    pattern: trimmed,
                    options: [.caseInsensitive]
                )
                return nil
            } catch {
                return "“\(trimmed)”：\(error.localizedDescription)"
            }
        }
    }

    private func insertGroupNamePlaceholder() {
        if subscription.renameRules.isEmpty {
            subscription.renameRules.append(
                RenameRule(pattern: "", replacement: "{groupName}")
            )
        } else {
            subscription.renameRules[subscription.renameRules.count - 1]
                .replacement += "{groupName}"
        }
    }

    private func moveRule(id: UUID, offset: Int) {
        guard
            let index = subscription.renameRules.firstIndex(where: { $0.id == id })
        else {
            return
        }
        let target = index + offset
        guard subscription.renameRules.indices.contains(target) else {
            return
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            subscription.renameRules.swapAt(index, target)
        }
    }

    private func deleteRule(id: UUID) {
        guard let index = subscription.renameRules.firstIndex(where: { $0.id == id }) else {
            return
        }
        subscription.renameRules.remove(at: index)
    }
}

private struct RenameSandboxStep: Identifiable {
    let id: Int
    let title: String
    let value: String
    let systemImage: String
    var isFinal = false
}

@MainActor
private struct RenameRuleEditor: View {
    @Binding var rule: RenameRule
    let index: Int
    let total: Int
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("#\(index + 1)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 24, alignment: .leading)

                Toggle("启用", isOn: $rule.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                Spacer()

                Button(action: onMoveUp) {
                    Image(systemName: "arrow.up")
                }
                .disabled(index == 0)
                .help("上移规则")

                Button(action: onMoveDown) {
                    Image(systemName: "arrow.down")
                }
                .disabled(index >= total - 1)
                .help("下移规则")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .help("删除规则")
            }
            .buttonStyle(.borderless)

            VStack(alignment: .leading, spacing: 4) {
                Text("匹配正则")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "例如：(.+)(\\d\\d).+",
                    text: $rule.pattern
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                if let regexError {
                    Label(regexError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("替换模板")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "例如：$1$2[{groupName}]",
                    text: $rule.replacement
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            }

            Text("支持 $1 捕获组，以及 {groupName}、{protocol}、{index}、{index2} 占位符。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(0.72),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    Color(nsColor: .separatorColor).opacity(0.34),
                    lineWidth: 1
                )
        }
        .opacity(rule.isEnabled ? 1 : 0.68)
    }

    private var regexError: String? {
        guard !rule.pattern.isEmpty else {
            return nil
        }
        do {
            _ = try NSRegularExpression(pattern: rule.pattern)
            return nil
        } catch {
            return "正则无效：\(error.localizedDescription)"
        }
    }
}
