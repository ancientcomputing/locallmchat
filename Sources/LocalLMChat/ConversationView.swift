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
                message: "Ask anything. Attach a PDF, Markdown or CSV file, or an image, to ask about it. Your calendar, reminders, contacts and location are used only when a question needs them, and only after you allow it.",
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
            // A long model name takes the thinking label's room, so that gives way first (its short form, then only its
            // icon), and the name is cut only when that isn't enough. Neither wraps: "Thinking" stood on four lines
            // beside "Nemotron Labs Cascade 3 30B A3B MLX" (2026-12-25).
            ViewThatFits(in: .horizontal) {
                ForEach(ThinkingToggle.Size.allCases, id: \.self) { size in
                    HStack(spacing: 12) {
                        ThinkingToggle(chat: chat, size: size)
                        ChatModelMenu(chat: chat)
                    }
                }
                HStack(spacing: 12) {
                    ThinkingToggle(chat: chat, size: .icon)
                    ChatModelMenu(chat: chat, cutsName: true)
                }
            }
            // Measured afresh for each model: going from a long name to a short one otherwise kept the short label.
            .id(chat.chatModelShown)
        }
    }
}

/// Thinking on or off, beside the model under the message box: Settings' switch, where it's at hand. Long writing goes
/// better with it off, reviews and plans with it on, and it was changed three times in one evening's story (2026-12-10).
/// For Inkling and Muse Glimmer 1.5, which always think, it's how much; models with no switch (Apple's, LFM2.5 24B) show none.
struct ThinkingToggle: View {
    /// How much of the label shows, by the room beside the model's name: "Thinks fully", "Fully", or the icon alone
    /// (tinted when on; its help and accessibility label still say which).
    enum Size: CaseIterable { case full, short, icon }

    @ObservedObject var chat: ChatModel
    var size = Size.full
    @AppStorage(AppSettings.thinkingKey) private var thinking = true
    @AppStorage(AppSettings.inklingEffortKey) private var inklingEffort = InklingEffort.standard.rawValue
    @AppStorage(AppSettings.qwenThinkingKey) private var qwenThinking = AppSettings.qwenThinking.rawValue
    @AppStorage(AppSettings.doryThinkingKey) private var doryThinking = AppSettings.doryThinking.rawValue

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
                label("Thinking: \(level.label)", short: level.label)
                    .foregroundStyle(level == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .disabled(chat.status == .responding)
            .help("How much Qwen4 thinks before answering. High: reviews, plans, hard questions. Low: a short plan, then it writes; good for long writing. Off: answers straight away. From the next message.")
            .accessibilityLabel("Thinking: \(level.label)")
        } else if DoryThinking.applies(to: model) {
            // Dory 2.0 too: Low, its default, with Full above it.
            let level = DoryThinking(rawValue: doryThinking) ?? .low
            Menu {
                Picker("Thinking", selection: $doryThinking) {
                    ForEach(DoryThinking.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            } label: {
                label("Thinking: \(level.label)", short: level.label)
                    .foregroundStyle(level == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .disabled(chat.status == .responding)
            .help("How much Dory thinks before answering. Low: quicker, good for most chats. Full: better on hard questions, slower, and can go round in circles. Off: answers straight away. From the next message.")
            .accessibilityLabel("Thinking: \(level.label)")
        } else if model.scheme == "mlx", model != OfferedModels.lfm25_24B.id {
            let inkling = model == OfferedModels.inkling2Mini.id
            // Muse Glimmer 1.5 and Mistral 5 Nano always think too: off, they think less.
            let thinksLess = inkling || OfferedModels.isGlimmer15(model) || OfferedModels.isMistral5(model)
            let on = inkling ? inklingEffort == InklingEffort.standard.rawValue : thinking
            Button {
                if inkling { inklingEffort = (on ? InklingEffort.less : .standard).rawValue } else { thinking.toggle() }
            } label: {
                label(thinksLess ? (on ? "Thinks fully" : "Thinks less") : (on ? "Thinking" : "No thinking"),
                      short: thinksLess ? (on ? "Fully" : "Less") : (on ? "On" : "Off"))
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.borderless)
            .disabled(chat.status == .responding)
            .help(on ? "Thinks before answering: better for reviews and plans, slower for long writing. Click to turn off from the next message."
                     : thinksLess ? "Thinks less before answering: faster. Click to think fully from the next message."
                     : "Answers straight away: faster, and best for long writing. Click to think first from the next message.")
            .accessibilityLabel(on ? "Thinking on" : "Thinking off")
        }
    }

    /// The brain and `full`, `short` or no words, on one line.
    @ViewBuilder
    private func label(_ full: String, short: String) -> some View {
        Group {
            switch size {
            case .full: Label(full, systemImage: "brain")
            case .short: Label(short, systemImage: "brain")
            case .icon: Label(full, systemImage: "brain").labelStyle(.iconOnly)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .fixedSize()
    }
}

/// The model under the message box, as a menu. A chat has one model for all its replies: while it has no messages the
/// menu chooses it; after that it offers to continue the chat in another model (a new chat, from a summary).
struct ChatModelMenu: View {
    @ObservedObject var chat: ChatModel
    /// Cuts the end of a name too long for the row, instead of running past it.
    var cutsName = false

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
        .lineLimit(1)
        .fixedSize(horizontal: !cutsName, vertical: true)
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

    /// The model's name and its quantization, shown apart ("Qwen3 8B", "4-bit"). An offered model has the name the lists
    /// give it (`OfferedModel.name`); any other's is made from its repo's. Made from the repo's for all of them, Mistral
    /// 5 Nano read "NemoChonk Nano 95B A7B Preview oQ4e mtp" (2026-12-25).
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
            if let offered = OfferedModels.all.first(where: { $0.id == self }) {
                // "(4-bit)" ends only some of the names, and not every repo says it: whichever does.
                guard let bits = offered.name.firstRange(of: /\ \(\d+-bit\)$/) else { return (offered.name, quant) }
                return (String(offered.name[..<bits.lowerBound]), quant ?? String(offered.name[bits].dropFirst(2).dropLast()))
            }
            return (words.joined(separator: " "), quant)
        default:
            return (rest.isEmpty ? scheme : rest, nil)
        }
    }
}
