import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKMCPAppsHost
import SwiftUI

// The transcript and the composer: the SDK's shared chat views (Components), so apps built on the SDK don't drift
// on the chat itself, with this app's parts in their slots: its starter suggestions, the MCP Apps widget, its add-command card,
// the status lights and the MLX model's name under the message box.

struct ConversationView: View {
    @ObservedObject var chat: ChatModel
    let controller: ChatController
    @AppStorage(AppSettings.developerKey) private var developer = false

    var body: some View {
        // Developer mode shows each tool call in detail; otherwise steps in everyday words.
        ChatTranscriptView(controller: controller, developer: developer, toolDetail: developer ? .detailed : .plain,
                           addWorkspace: { chat.addWorkspace(from: $0, path: $1, access: $2) },
                           openConversation: { chat.open($0) }) {
            ChatStarterView(
                message: "Ask anything. Attach a PDF, Markdown or CSV file to ask about it. Your calendar, reminders, contacts and location are used only when a question needs them, and only after you allow it.",
                suggestions: ["What's on my calendar tomorrow?", "Remind me to call Sam at 5", "What's the weather this weekend?"]
            ) { chat.send($0, attachments: []) }
        } replyExtras: { _ in
            EmptyView()
        } widget: { record in
            MCPAppWidgetSlot(record: record, context: chat.widgetContext, pool: chat.pool)
        } customCard: { card in
            if case .custom(AddCommandIntent.cardID, let payload) = card.kind {
                Label("Add a command", systemImage: "terminal").font(.headline)
                AddCommandForm(chat: chat, card: card, commandLine: payload["commandLine"] ?? "", name: payload["name"] ?? "")
            }
        }
    }
}

struct Composer: View {
    @ObservedObject var chat: ChatModel
    let controller: ChatController

    var body: some View {
        ChatComposer(controller: controller, isEnabled: chat.status != .needsModel && chat.missingModel == nil && chat.continuing == nil,
                     send: { chat.send($0, attachments: $1) }, addSource: { chat.showAddSource() }) {
            EmptyView()
        } leading: {
            // The status lights (StatusStrip.swift).
            StatusStrip(chat: chat)
        } modelLabel: {
            HStack(spacing: 12) {
                ThinkingToggle(chat: chat)
                ChatModelMenu(chat: chat)
            }
        }
    }
}

/// Thinking on or off, beside the model under the message box: Settings' switch, where it's at hand. Long writing goes
/// better with it off, reviews and plans with it on, and it was changed three times in one evening's story (2026-12-10).
/// For Inkling, which always thinks, it's its "how much" setting; models with no switch (Apple's, LFM2.5 24B) show none.
struct ThinkingToggle: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.thinkingKey) private var thinking = true
    @AppStorage(AppSettings.inklingEffortKey) private var inklingEffort = InklingEffort.standard.rawValue
    @AppStorage(AppSettings.qwenThinkingKey) private var qwenThinking = AppSettings.qwenThinking.rawValue

    var body: some View {
        let model = chat.chatModelShown
        if QwenThinking.applies(to: model) {
            // Qwen4 has three levels: a menu, as the model beside it.
            let level = QwenThinking(rawValue: qwenThinking) ?? .high
            Menu {
                Picker("Thinking", selection: $qwenThinking) {
                    ForEach(QwenThinking.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Thinking: \(level.label)", systemImage: "brain")
                    .font(.caption)
                    .foregroundStyle(level == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .disabled(chat.status == .responding)
            .help("How much Qwen4 thinks before answering. High: reviews, plans, hard questions. Low: a short plan, then it writes; good for long writing. Off: answers straight away. From the next message.")
        } else if model.scheme == "mlx", model != OfferedModels.lfm25_24B.id {
            let inkling = model == OfferedModels.inkling2Mini.id
            let on = inkling ? inklingEffort == InklingEffort.standard.rawValue : thinking
            Button {
                if inkling { inklingEffort = (on ? InklingEffort.less : .standard).rawValue } else { thinking.toggle() }
            } label: {
                Label(inkling ? (on ? "Thinks fully" : "Thinks less") : (on ? "Thinking" : "No thinking"), systemImage: "brain")
                    .font(.caption)
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.borderless)
            .disabled(chat.status == .responding)
            .help(on ? "Thinks before answering: better for reviews and plans, slower for long writing. Click to turn off from the next message."
                     : "Answers straight away: faster, and best for long writing. Click to think first from the next message.")
            .accessibilityLabel(on ? "Thinking on" : "Thinking off")
        }
    }
}

/// The model under the message box, as a menu. A chat has one model for all its replies: while it has no messages the
/// menu chooses it; after that it offers to continue the chat in another model (a new chat, from a summary).
struct ChatModelMenu: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        Menu {
            ChatModelMenuItems(chat: chat)
        } label: {
            let name = chat.chatModelShown.shortNameParts
            ChatModelLabel(name.model, detail: name.detail,
                           help: chat.isEmptyChat ? "Choose this chat's model" : "\(chat.chatModelShown.description): this chat's model")
        }
        .menuStyle(.borderlessButton)
        // The arrow says it's a menu: without it the name read as plain text, and Continue with Another Model went
        // unfound (2026-11-24).
        .menuIndicator(.visible)
        .fixedSize()
    }
}

/// The model menu's items: an empty chat's model to choose, or (once it has messages) the chat's model and the way to
/// continue it in another; then Test Selected Model. (A copy in the window toolbar was taken out on 2026-11-25: with
/// its arrow, the menu under the message box is found, and two read as duplicates.)
struct ChatModelMenuItems: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        if chat.isEmptyChat && chat.missingModel == nil {
            Section("Model for this chat") {
                ForEach(chat.chatModels, id: \.rawValue) { id in
                    Toggle(id.displayName, isOn: Binding(get: { id == chat.modelID },
                                                         set: { if $0 { chat.chooseModelForThisChat(id) } }))
                }
                // For this chat only: what new chats start with is Settings' choice.
                Text("New chats start with \(AppSettings.model.displayName) (Settings › Models)")
            }
        } else {
            Section(chat.missingModel != nil ? "This chat's model isn't on this Mac" : "This chat uses \(chat.chatModelShown.displayName)") {
                ContinueWithModelMenu(chat: chat)
            }
        }
        Divider()
        Button("Test Selected Model…") { chat.openModelTest(for: chat.modelID) }
            .disabled(chat.missingModel != nil)
    }
}

/// "Continue with Another Model": the models a chat can move to (all but its own).
struct ContinueWithModelMenu: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        Menu("Continue with Another Model") {
            ForEach(chat.chatModels.filter { $0 != chat.modelID || chat.missingModel != nil }, id: \.rawValue) { id in
                Button(id.displayName) { Task { await chat.continueChat(with: id) } }
            }
        }
        .disabled(chat.currentID == nil || chat.status != .ready || chat.continuing != nil || chat.isEmptyChat)
    }
}

extension ModelID {
    /// A short name for the UI: "mlx-community/Qwen3-8B-4bit" → "Qwen3 8B · 4-bit".
    var shortName: String {
        let parts = shortNameParts
        return ([parts.model] + (parts.detail.map { [$0] } ?? [])).joined(separator: " · ")
    }

    /// The model's name and its quantization, shown apart ("Qwen3 8B", "4-bit").
    var shortNameParts: (model: String, detail: String?) {
        switch scheme {
        case "system": return ("Apple on-device model", nil)
        case "mlx":
            var words = (rest.split(separator: "/").last.map(String.init) ?? rest).split(separator: "-").map(String.init)
            var quant: String?
            if let last = words.last?.lowercased(), last.hasSuffix("bit"), let bits = Int(last.dropLast(3)) {
                quant = "\(bits)-bit"
                words.removeLast()
            } else if let last = words.last?.lowercased(), ["bf16", "fp16", "f16"].contains(last) {
                quant = last
                words.removeLast()
            }
            return (words.joined(separator: " "), quant)
        default:
            return (rest.isEmpty ? scheme : rest, nil)
        }
    }
}
