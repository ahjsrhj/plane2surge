import AppKit
import Combine
import Plane2SurgeCore
import SwiftUI

@MainActor
struct MainSplitView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailView
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                StatusBadge(
                    title: viewModel.isSurgeCLIAvailable
                        ? "surge-cli 可用"
                        : "未找到 surge-cli",
                    systemImage: viewModel.isSurgeCLIAvailable
                        ? "checkmark.seal.fill"
                        : "exclamationmark.triangle.fill",
                    tint: viewModel.isSurgeCLIAvailable ? .green : .orange
                )
                .help(
                    viewModel.isSurgeCLIAvailable
                        ? viewModel.config.surgeCLIPath
                        : "请到「输出与设置」检查 surge-cli 路径"
                )

                Button {
                    Task {
                        await viewModel.generatePreview()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isGenerating {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "wand.and.stars")
                        }
                        Text(viewModel.isGenerating ? "正在生成…" : "生成并预览")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(viewModel.isGenerating)
                .help("获取所有启用的订阅并生成 Surge 配置（⌘R）")
            }
        }
        .sheet(isPresented: $viewModel.isPreviewPresented) {
            if let report = viewModel.previewReport {
                PreviewSheetView(viewModel: viewModel, report: report)
                    .interactiveDismissDisabled(viewModel.isSaving)
            }
        }
        .onAppear {
            viewModel.ensureSelectionIsValid()
            viewModel.refreshBackups()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.willTerminateNotification
            )
        ) { _ in
            viewModel.flushPendingConfig()
        }
    }

    private var sidebar: some View {
        List(selection: $viewModel.selection) {
            Section("订阅源") {
                ForEach(viewModel.config.subscriptions) { source in
                    SubscriptionSidebarRow(
                        source: source,
                        isEnabled: Binding(
                            get: {
                                viewModel.subscription(id: source.id)?.isEnabled
                                    ?? source.isEnabled
                            },
                            set: { isEnabled in
                                viewModel.setSubscriptionEnabled(
                                    id: source.id,
                                    isEnabled: isEnabled
                                )
                            }
                        )
                    )
                    .tag(SidebarSelection.subscription(source.id))
                }
                .onMove { offsets, destination in
                    viewModel.moveSubscriptions(
                        fromOffsets: offsets,
                        toOffset: destination
                    )
                }
            }

            Section("配置") {
                Label("排序规则", systemImage: "arrow.up.arrow.down.circle")
                    .tag(SidebarSelection.sort)

                Label("输出与设置", systemImage: "gearshape")
                    .tag(SidebarSelection.settings)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    viewModel.addSubscription()
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .help("添加订阅（⌘N）")

                Button {
                    viewModel.deleteSelectedSubscription()
                } label: {
                    Label("删除", systemImage: "minus")
                }
                .disabled(!viewModel.canDeleteSelectedSubscription)
                .help(
                    viewModel.config.subscriptions.count <= 1
                        ? "至少保留一条订阅"
                        : "删除当前选中的订阅"
                )

                Spacer()

                Text("\(viewModel.config.subscriptions.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .overlay(alignment: .top) {
                Divider()
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch viewModel.selection {
        case .subscription(let id):
            if let index = viewModel.config.subscriptions.firstIndex(where: {
                $0.id == id
            }) {
                SubscriptionEditorView(
                    subscription: $viewModel.config.subscriptions[index],
                    viewModel: viewModel
                )
                .id(id)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.person.crop")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text("请选择或添加一条订阅")
                        .font(.headline)
                    Text("每条订阅都有独立的关键字过滤与命名规则设置。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .sort:
            SortConfigView(sortConfig: $viewModel.config.sortConfig)

        case .settings:
            SettingsView(viewModel: viewModel)
        }
    }

    private var windowTitle: String {
        switch viewModel.selection {
        case .subscription(let id):
            let name = viewModel.subscription(id: id)?.groupName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (name?.isEmpty == false ? name : nil) ?? "订阅设置"
        case .sort:
            return "排序规则"
        case .settings:
            return "输出与设置"
        }
    }
}

@MainActor
private struct SubscriptionSidebarRow: View {
    let source: SubscriptionSource
    @Binding var isEnabled: Bool

    var body: some View {
        HStack(spacing: 9) {
            Toggle("", isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help(isEnabled ? "停用此订阅" : "启用此订阅")

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .lineLimit(1)
                    .foregroundStyle(isEnabled ? .primary : .secondary)

                Text(isEnabled ? "已启用" : "已停用")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Text("\(source.lastNodeCount)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(
                    source.lastNodeCount > 0
                        ? Color.accentColor
                        : Color(nsColor: .secondaryLabelColor)
                )
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    (source.lastNodeCount > 0
                        ? Color.accentColor
                        : Color(nsColor: .secondaryLabelColor))
                        .opacity(0.10),
                    in: Capsule(style: .continuous)
                )
                .help("上次生成保留 \(source.lastNodeCount) 个节点")
                .accessibilityLabel("\(source.lastNodeCount) 个节点")
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var displayName: String {
        let trimmed = source.groupName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名订阅" : trimmed
    }
}
