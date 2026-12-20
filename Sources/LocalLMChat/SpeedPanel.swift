import AppKit
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

/// View › Speedometer: a small window with the chat model's speed while it replies, and its last call's numbers
/// after. The SDK meters calls only while this is open (`MLXSpeedMeter.isLive`). It floats above other windows
/// unless that's turned off (Settings › General › Speedometer, or its right-click menu), when other windows can cover
/// it (2026-12-09).
struct SpeedPanel: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(SpeedPanel.onTopKey) private var onTop = true

    var body: some View {
        Group {
            if chat.modelID.scheme == "mlx" {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    LiveSpeedView(speed: MLXSpeedMeter.latest(for: chat.modelID.rest), modelName: chat.modelID.displayName,
                                  debugBuild: MLXSpeedMeter.isDebugBuild)
                }
            } else {
                Text("Speed is measured for local (MLX) models.").foregroundStyle(.secondary).padding(12)
                    .frame(minWidth: LiveSpeedView.minimumSize.width, maxWidth: .infinity,
                           minHeight: LiveSpeedView.minimumSize.height, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(WindowLevelSetter(floating: onTop))
        .contextMenu { Toggle("Keep on Top", isOn: $onTop) }
        .onAppear {
            MLXSpeedMeter.isLive = true
            UserDefaults.standard.set(true, forKey: SpeedPanel.openKey)
        }
        .onDisappear {
            MLXSpeedMeter.isLive = false
            if !SpeedPanel.quitting { UserDefaults.standard.set(false, forKey: SpeedPanel.openKey) }
        }
    }
}

/// Sets the level of the window it's in: floating (above other windows) or normal. A scene's `.windowLevel` is fixed
/// when the window opens; this follows the setting while it's open.
private struct WindowLevelSetter: NSViewRepresentable {
    let floating: Bool

    func makeNSView(context: Context) -> LevelView { LevelView() }
    func updateNSView(_ view: LevelView, context: Context) { view.floating = floating }

    final class LevelView: NSView {
        var floating = true { didSet { apply() } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        private func apply() { window?.level = floating ? .floating : .normal }
    }
}

/// View › Speedometer, ⌥⌘S: the one menu item for it (the Window menu's is removed, App.swift).
struct SpeedPanelCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Speedometer") { openWindow(id: SpeedPanel.windowID) }
            .keyboardShortcut("s", modifiers: [.command, .option])
    }
}

extension SpeedPanel {
    static let windowID = "speed"
    /// Whether the Speedometer floats above other windows; on by default.
    static let onTopKey = "speedometerOnTop"
    /// Whether the Speedometer was open when the app quit: it opens again at launch, so the first message after a
    /// relaunch is metered too (it meters only while open; 2026-12-20).
    static let openKey = "speedometerOpen"
    /// Set as the app quits (`applicationShouldTerminate`): its window closing then doesn't count as closed.
    nonisolated(unsafe) static var quitting = false
}

/// Opens the Speedometer as the main window first appears, when it was open at the last quit.
struct SpeedPanelReopener: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    nonisolated(unsafe) private static var done = false

    func body(content: Content) -> some View {
        content.onAppear {
            guard !Self.done else { return }
            Self.done = true
            if UserDefaults.standard.bool(forKey: SpeedPanel.openKey) { openWindow(id: SpeedPanel.windowID) }
        }
    }
}
