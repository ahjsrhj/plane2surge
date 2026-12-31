import Foundation
import Plane2SurgeCore
import Testing

@testable import Plane2SurgeApp

@MainActor
@Suite("应用状态层")
struct AppViewModelTests {
    @Test("至少保留一条订阅并支持增删")
    func keepsAtLeastOneSubscription() throws {
        let (viewModel, store, rootURL) = makeViewModel()
        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        #expect(viewModel.config.subscriptions.count == 1)
        #expect(!viewModel.canDeleteSelectedSubscription)

        viewModel.deleteSelectedSubscription()
        #expect(viewModel.config.subscriptions.count == 1)

        viewModel.addSubscription()
        #expect(viewModel.config.subscriptions.count == 2)
        #expect(viewModel.canDeleteSelectedSubscription)

        viewModel.deleteSelectedSubscription()
        #expect(viewModel.config.subscriptions.count == 1)
        #expect(!viewModel.canDeleteSelectedSubscription)

        viewModel.flushPendingConfig()
        #expect(store.load().subscriptions.count == 1)
    }

    @Test("重命名沙盒返回四步结果并报告非法正则")
    func renamePreviewReturnsFourStepsAndWarnings() {
        let (viewModel, _, rootURL) = makeViewModel()
        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        let source = SubscriptionSource(
            groupName: "测试组",
            showCountryEmoji: true,
            renameRules: [
                RenameRule(
                    pattern: #"(.+)(\d\d).+"#,
                    replacement: "$1$2[{groupName}]"
                ),
            ]
        )

        let preview = viewModel.previewRename(
            sampleName: "🇯🇵 日本02｜高级专线",
            source: source
        )
        #expect(preview.originalName == "🇯🇵 日本02｜高级专线")
        #expect(preview.afterEmojiRemoval == "日本02｜高级专线")
        #expect(preview.afterRename == "日本02[测试组]")
        #expect(preview.finalName == "🇯🇵 日本02[测试组]")
        #expect(preview.detectedCountry?.code == "JP")
        #expect(preview.warnings.isEmpty)

        var invalidSource = source
        invalidSource.renameRules = [
            RenameRule(pattern: "(", replacement: "invalid"),
        ]
        let invalidPreview = viewModel.previewRename(
            sampleName: "日本01",
            source: invalidSource
        )
        #expect(
            invalidPreview.warnings.contains {
                $0.contains("正则无效")
            }
        )
    }

    @Test("重命名沙盒支持 JS 脚本模式并反馈异常")
    func renamePreviewSupportsJavaScriptMode() {
        let (viewModel, _, rootURL) = makeViewModel()
        defer {
            try? FileManager.default.removeItem(at: rootURL)
        }

        let source = SubscriptionSource(
            groupName: "测试组",
            showCountryEmoji: true,
            renameMode: .javascript,
            renameRules: [.userExample],
            renameScript: "return `${name}[${groupName}]`;"
        )

        let preview = viewModel.previewRename(
            sampleName: "🇯🇵 日本02｜高级专线",
            source: source
        )
        #expect(preview.originalName == "🇯🇵 日本02｜高级专线")
        #expect(preview.afterEmojiRemoval == "日本02｜高级专线")
        #expect(preview.afterRename == "日本02｜高级专线[测试组]")
        #expect(preview.finalName == "🇯🇵 日本02｜高级专线[测试组]")
        #expect(preview.detectedCountry?.code == "JP")
        #expect(preview.warnings.isEmpty)

        var brokenSource = source
        brokenSource.renameScript = "return ("
        let brokenPreview = viewModel.previewRename(
            sampleName: "日本01",
            source: brokenSource
        )
        #expect(brokenPreview.afterRename == "日本01")
        #expect(brokenPreview.finalName == "🇯🇵 日本01")
        #expect(
            brokenPreview.warnings.contains {
                $0.contains("语法错误")
            }
        )
    }

    private func makeViewModel() -> (
        viewModel: AppViewModel,
        store: ConfigStore,
        rootURL: URL
    ) {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Plane2SurgeAppTests-\(UUID().uuidString)",
                isDirectory: true
            )
        let store = ConfigStore(
            fileURL: rootURL.appendingPathComponent("config.json")
        )
        let profileWriter = ProfileWriter(
            backupDirectory: rootURL.appendingPathComponent(
                "backups",
                isDirectory: true
            )
        )
        let viewModel = AppViewModel(
            store: store,
            profileWriter: profileWriter
        )
        return (viewModel, store, rootURL)
    }
}
