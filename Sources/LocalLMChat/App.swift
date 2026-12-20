import AppKit
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

/// The user guide, published from web/guide.html.
let userGuideURL = URL(string: "https://thisbrain.ai/locallmchat/guide.html")!

// OAuth callbacks arrive as a custom-scheme URL. Route them through the AppDelegate, not SwiftUI's
// .onOpenURL: WindowGroup opens an extra window per open-URL event (see mcp-app-browser).
private final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var chat: ChatModel?

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { MCPOAuthRedirectListener.shared.handleRedirect(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting during a reply stops it first and waits for the model to stop generating (exiting
    /// while it's still running on the GPU crashes in MLX), then briefly for the turn to end, which
    /// saves the conversation. The same for a compaction after a reply (2026-11-05: quitting while one ran crashed):
    /// it's dropped, and the chat stays as it was.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The Speedometer's window closing as the app quits isn't the user closing it: it opens again next launch.
        SpeedPanel.quitting = true
        guard let chat else { return .terminateNow }
        let compacting = chat.controller?.isCompacting == true
        guard chat.status == .responding || compacting else { return .terminateNow }
        if chat.status == .responding { chat.stop() }
        chat.controller?.cancelCompaction()
        Task { @MainActor in
            await MLXModelProvider.stopGenerating()
            for _ in 0..<20 where chat.status == .responding || chat.controller?.isCompacting == true {
                try? await Task.sleep(for: .milliseconds(50))
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct LocalLMChatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var chat: ChatModel

    init() {
        // A scheme of its own (Info.plist), so this app's OAuth callback can't reach another app: the bundle ID, the
        // reverse-domain form RFC 8252 asks for. Perplexity refused "locallmchat://" style schemes (2026-10-31).
        MCPOAuthFlow.redirectURI = "lab.locallm.chat:/oauth/callback"
        _chat = StateObject(wrappedValue: ChatModel())
    }

    var body: some Scene {
        WindowGroup("LocalLM Chat", id: "main") {
            RootView(chat: chat, library: chat.library)
                .onAppear { appDelegate.chat = chat }
                .modifier(SpeedPanelReopener())
        }
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1000, height: 760)
        .commands {
            // Continuity Camera: File › Import from iPhone; the photo lands in the composer.
            ImportFromDevicesCommands()
            // About: copyright, and what it's built with (AboutPanel).
            CommandGroup(replacing: .appInfo) {
                Button("About LocalLM Chat") { AboutPanel.show() }
            }
            // Help › LocalLM Chat Help: the user guide online (web/guide.html, published there). Without this, macOS's
            // own Help item said help isn't available.
            CommandGroup(replacing: .help) {
                Button("LocalLM Chat Help") { NSWorkspace.shared.open(userGuideURL) }
                    .keyboardShortcut("?", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Chat") { chat.newConversation() }.keyboardShortcut("n")
            }
            // View › Speedometer: the chat model's tok/s while it replies.
            CommandGroup(after: .toolbar) {
                SpeedPanelCommand()
            }
            CommandMenu("Chat") {
                Button("Stop") { chat.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(chat.status != .responding)
                Button("Retry Reply") { chat.regenerate() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!chat.canRegenerate)
                Button("Edit Last Message") { chat.editLast() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!chat.canRegenerate)
                Divider()
                Button("Add Tool Source…") { chat.showAddSource() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button("Tool Sources…") { chat.showSources = true }
                Divider()
                ContinueWithModelMenu(chat: chat)
                Button("Test Selected Model…") { chat.openModelTest(for: chat.modelID) }
                    .disabled(chat.status == .needsModel || chat.missingModel != nil)
            }
        }

        // A small window with the chat model's speed while it replies; it floats above other windows unless that's
        // turned off in Settings › General (SpeedPanel sets its level, so a change applies while it's open).
        Window("Speedometer", id: SpeedPanel.windowID) {
            SpeedPanel(chat: chat)
        }
        // Opened from View › Speedometer only: without this, macOS also lists it in the Window menu (2026-12-09).
        .commandsRemoved()
        // Its content keeps one size whatever the call shows (LiveSpeedView.minimumSize); the user can make it larger,
        // and macOS reopens it at the size and place it was left.
        .windowResizability(.contentMinSize)
        .defaultSize(LiveSpeedView.minimumSize)
        .defaultPosition(.topTrailing)

        Settings {
            SettingsView(chat: chat)
        }
    }
}
