import AppKit
import Plane2SurgeCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        Task { @MainActor in
            for _ in 0..<12 {
                if let window = NSApp.windows.first(where: {
                    $0.canBecomeMain && !$0.isMiniaturized
                }) {
                    window.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        true
    }
}

@main
@MainActor
struct Plane2SurgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel: AppViewModel

    init() {
        _viewModel = StateObject(wrappedValue: AppViewModel())
    }

    var body: some Scene {
        WindowGroup("Plane2Surge") {
            MainSplitView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1120, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加订阅") {
                    viewModel.addSubscription()
                }
                .keyboardShortcut("n", modifiers: [.command])
            }

            CommandMenu("生成") {
                Button("生成并预览") {
                    Task {
                        await viewModel.generatePreview()
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(viewModel.isGenerating)
            }
        }
    }
}
