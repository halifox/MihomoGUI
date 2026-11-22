import SwiftUI
import AppKit

@main
struct MihomoGUIApp: App {
    @NSApplicationDelegateAdaptor(EditorApplicationDelegate.self) private var delegate
    @StateObject private var model = MihomoGUIModel()
    var body: some Scene {
        WindowGroup("MihomoGUI") {
            ConfigurationView().environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
                .background(EditorWindowBridge(delegate: delegate))
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1100, height: 800)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开…") { Task { await model.chooseAndOpen() } }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("保存") { Task { await model.save() } }
                    .keyboardShortcut("s", modifiers: .command)
                Button("另存为…") { Task { await model.chooseAndSaveAs() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
final class EditorApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak var model: MihomoGUIModel?
    private var discardConfirmed = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if discardConfirmed || model?.confirmDiscard() != false { discardConfirmed = true; return .terminateNow }
        return .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if discardConfirmed || model?.confirmDiscard() != false { discardConfirmed = true; return true }
        return false
    }
}

private struct EditorWindowBridge: NSViewRepresentable {
    let delegate: EditorApplicationDelegate
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.delegate = delegate }
    }
}
