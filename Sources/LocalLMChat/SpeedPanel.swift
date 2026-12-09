import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

/// View › Speedometer: a small floating window with the chat model's speed while it replies, and its last
/// call's numbers after. The SDK meters calls only while this is open (`MLXSpeedMeter.isLive`).
struct SpeedPanel: View {
    @ObservedObject var chat: ChatModel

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
        .onAppear { MLXSpeedMeter.isLive = true }
        .onDisappear { MLXSpeedMeter.isLive = false }
    }
}

/// View › Speedometer, ⌥⌘S.
struct SpeedPanelCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Speedometer") { openWindow(id: SpeedPanel.windowID) }
            .keyboardShortcut("s", modifiers: [.command, .option])
    }
}

extension SpeedPanel {
    static let windowID = "speed"
}
