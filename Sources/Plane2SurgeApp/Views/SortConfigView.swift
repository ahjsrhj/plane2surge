import AppKit
import Plane2SurgeCore
import SwiftUI

@MainActor
struct SortConfigView: View {
    @Binding var sortConfig: SortConfig

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("排序规则")
                        .font(.title2.bold())
                    Text("决定节点在最终 Surge 配置中的先后顺序。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                strategyCard
                priorityCard
            }
            .padding(24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var strategyCard: some View {
        EditorCard(
            title: "排序策略",
            systemImage: "arrow.up.arrow.down",
            subtitle: "主排序决定全局顺序，次排序用于同一优先级内继续细分"
        ) {
            VStack(alignment: .leading, spacing: 14) {
                LabeledField(
                    title: "主排序",
                    description: primaryDescription
                ) {
                    Picker("主排序", selection: $sortConfig.primaryMode) {
                        ForEach(SortPrimaryMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 300, alignment: .leading)
                }

                Divider()

                LabeledField(
                    title: "次排序",
                    description: secondaryDescription
                ) {
                    Picker("次排序", selection: $sortConfig.secondaryMode) {
                        ForEach(SortSecondaryMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 300, alignment: .leading)
                }

                NoticeBanner(
                    title: "排序结果会实时影响下一次生成",
                    message: "相同排序键仍会稳定保留订阅顺序与原始节点顺序。",
                    style: .info
                )
            }
        }
    }

    private var priorityCard: some View {
        EditorCard(
            title: "国家/地区优先级",
            systemImage: "globe.asia.australia",
            subtitle: "排在前面的国家/地区优先输出"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("当前 \(sortConfig.countryPriorityCodes.count) 个")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Spacer()

                    Menu {
                        ForEach(availablePresets) { rule in
                            Button {
                                addCountry(rule.code)
                            } label: {
                                Text("\(rule.emoji)  \(rule.name) · \(rule.code)")
                            }
                        }
                    } label: {
                        Label("添加国家/地区", systemImage: "plus")
                    }
                    .disabled(availablePresets.isEmpty)
                    .help(
                        availablePresets.isEmpty
                            ? "内置国家/地区已全部添加"
                            : "从内置国家库添加"
                    )

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            sortConfig.countryPriorityCodes =
                                SortConfig.defaultCountryPriorityCodes
                        }
                    } label: {
                        Label("恢复默认顺序", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(
                        sortConfig.countryPriorityCodes
                            == SortConfig.defaultCountryPriorityCodes
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if sortConfig.countryPriorityCodes.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "globe.desk")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        Text("尚未设置优先国家/地区")
                            .font(.subheadline.weight(.medium))
                        Text("没有优先项时，会按内置国家库顺序识别和排列。")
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
                    priorityList
                }

                Text("可直接拖动任意一行调整优先级；未列出的国家/地区会按内置国家库顺序排在后面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var priorityList: some View {
        List {
            ForEach(
                Array(sortConfig.countryPriorityCodes.enumerated()),
                id: \.element
            ) { index, code in
                CountryPriorityRow(
                    code: code,
                    index: index,
                    total: sortConfig.countryPriorityCodes.count,
                    onMoveUp: {
                        moveCountry(at: index, by: -1)
                    },
                    onMoveDown: {
                        moveCountry(at: index, by: 1)
                    },
                    onRemove: {
                        removeCountry(code)
                    }
                )
                .listRowInsets(
                    EdgeInsets(top: 3, leading: 4, bottom: 3, trailing: 4)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onMove { offsets, destination in
                withAnimation(.easeInOut(duration: 0.15)) {
                    sortConfig.countryPriorityCodes.move(
                        fromOffsets: offsets,
                        toOffset: destination
                    )
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(height: listHeight)
    }

    private var availablePresets: [CountryRule] {
        CountryRule.builtInPresets.filter { rule in
            !sortConfig.countryPriorityCodes.contains(rule.code)
        }
    }

    private var listHeight: CGFloat {
        let rowHeight: CGFloat = 50
        return min(max(CGFloat(sortConfig.countryPriorityCodes.count) * rowHeight + 8, 92), 410)
    }

    private var primaryDescription: String {
        switch sortConfig.primaryMode {
        case .countryPriority:
            return "先按国家/地区优先级列表排列。"
        case .groupOrder:
            return "先按左侧订阅源顺序分组。"
        case .nameNatural:
            return "先按节点名称自然排序，数字按数值大小比较。"
        }
    }

    private var secondaryDescription: String {
        switch sortConfig.secondaryMode {
        case .groupOrder:
            return "主排序相同时，按订阅源顺序继续排列。"
        case .countryPriority:
            return "主排序相同时，按国家/地区优先级继续排列。"
        case .nameNatural:
            return "主排序相同时，按节点名称自然顺序继续排列。"
        case .sourceOrder:
            return "主排序相同时，按节点在订阅中的原始来源顺序排列。"
        }
    }

    private func addCountry(_ code: String) {
        guard !sortConfig.countryPriorityCodes.contains(code) else {
            return
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            sortConfig.countryPriorityCodes.append(code)
        }
    }

    private func removeCountry(_ code: String) {
        guard
            let index = sortConfig.countryPriorityCodes.firstIndex(of: code)
        else {
            return
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            _ = sortConfig.countryPriorityCodes.remove(at: index)
        }
    }

    private func moveCountry(at index: Int, by offset: Int) {
        let target = index + offset
        guard
            sortConfig.countryPriorityCodes.indices.contains(index),
            sortConfig.countryPriorityCodes.indices.contains(target)
        else {
            return
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            sortConfig.countryPriorityCodes.swapAt(index, target)
        }
    }
}

@MainActor
private struct CountryPriorityRow: View {
    let code: String
    let index: Int
    let total: Int
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void

    private var rule: CountryRule? {
        CountryRule.preset(for: code)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help("拖动此行调整优先级")

            Text("\(index + 1)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24)

            Text(rule?.emoji ?? "🌐")
                .font(.system(size: 20))
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(rule?.name ?? code)
                    .font(.subheadline.weight(.medium))
                Text(code)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onMoveUp) {
                Image(systemName: "arrow.up")
            }
            .disabled(index == 0)
            .help("上移")

            Button(action: onMoveDown) {
                Image(systemName: "arrow.down")
            }
            .disabled(index >= total - 1)
            .help("下移")

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .help("从优先级列表移除")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
        .contentShape(Rectangle())
    }
}

private extension SortPrimaryMode {
    var displayName: String {
        switch self {
        case .countryPriority:
            return "国家/地区优先"
        case .groupOrder:
            return "订阅分组顺序"
        case .nameNatural:
            return "节点名称自然顺序"
        }
    }
}

private extension SortSecondaryMode {
    var displayName: String {
        switch self {
        case .groupOrder:
            return "订阅分组顺序"
        case .countryPriority:
            return "国家/地区优先"
        case .nameNatural:
            return "节点名称自然顺序"
        case .sourceOrder:
            return "节点来源顺序"
        }
    }
}
