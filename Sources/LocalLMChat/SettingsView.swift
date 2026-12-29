import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

struct SettingsView: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        TabView {
            GeneralSettings(chat: chat).tabItem { Label("General", systemImage: "gearshape") }
            ModelSettings(chat: chat).tabItem { Label("Models", systemImage: "cpu") }
            ToolSourcesPane(chat: chat).padding().tabItem { Label("Tool Sources", systemImage: "puzzlepiece.extension") }
            PrivacySettings(chat: chat).tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 640, height: 560)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.rememberKey) private var remember = true
    @AppStorage(AppSettings.compactsByModelKey) private var compactsByModel = true
    @AppStorage(AppSettings.searchesLongChatsKey) private var searchesLongChats = true
    @AppStorage(AppSettings.maxToolsKey) private var maxTools = 5
    @AppStorage(AppSettings.developerKey) private var developer = false
    @AppStorage(AppSettings.widgetContextKey) private var widgetContext = true
    @AppStorage(AppSettings.widgetMessagesKey) private var widgetMessages = false
    @AppStorage(SpeedPanel.onTopKey) private var speedometerOnTop = true

    var body: some View {
        Form {
            CustomInstructionsSection(chat: chat)
            Section("Conversations") {
                Toggle("Remember conversations", isOn: $remember)
                Text("When on, a reopened chat continues with the model's memory of it, and what the model saw, tool results included, is saved on this Mac. When off, you still see earlier chats, but the model starts fresh.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Summarize long chats when each model needs it", isOn: $compactsByModel)
                    .onChange(of: compactsByModel) { _, _ in chat.compactionSettingsChanged() }
                Text("A long chat's earlier messages become a summary at a size tested for each model, or sooner if this Mac's memory needs it, rather than at 32,000 tokens for every local model. Tested so far: Gemma 4 E4B, at 36,000, LFM2.5 24B, at 40,000, LFM3 1.7B, at 80,000, Gemma 4 12B, at 88,000, Gemma 4 31B, at 108,000, Gemma 4 26B, at 176,000, Nemotron 3.5 Lightning, Ternary Bonsai 2.5, Qwen3.8 27B, Spark X2.6 and Dory 2.0, at 200,000, Qwen4 35B, at 360,000, Mistral 5 Nano, at 384,000 (860,000 on Macs with M5 or later), Inkling 2 Mini, at 450,000, and Muse Glimmer 1.5, at 860,000, with earlier tool results kept whole. Other models summarize at 32,000 as before. Settings › Models sets your own point for a model. The open chat takes a change at once.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Let the model search long chats", isOn: $searchesLongChats)
                    .onChange(of: searchesLongChats) { _, _ in chat.searchSettingChanged() }
                Text("Once a chat's earlier messages have become a summary, the model can look up what was said and read in them, for details the summary left out. A reply that did says \u{201C}Searched this chat\u{201D}. The search stays on this Mac. Until a chat is summarized the model still sees all of it, and there's nothing to search. To have that happen sooner, choose a smaller size in Settings › Models › Long chats.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            FilesFolderSection(chat: chat)
            Section("Tools per message") {
                Stepper("At most \(maxTools) tools at a time", value: $maxTools, in: 1...12)
                Text("Fewer tools keep prompts short and answers fast. Apple's on-device model does best with 2–3; larger models take more.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Interactive views (MCP apps)") {
                Toggle("Views may share context with the model", isOn: $widgetContext)
                Toggle("Views may send messages as you", isOn: $widgetMessages)
            }
            Section("Speedometer") {
                Toggle("Keep the Speedometer on top of other windows", isOn: $speedometerOnTop)
                Text("Off, other windows can cover it. Open the Speedometer from View › Speedometer (⌥⌘S).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Developer") {
                Toggle("Developer mode", isOn: $developer)
                Text("Shows time to first token, prompt tokens restored from the cache, and the size of the tool block in each turn's tool chip.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A download's bar with how far it has got underneath: "42% · 7.3 GB of 17.3 GB".
private struct DownloadBar: View {
    let label: String
    let progress: DownloadProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ProgressView(value: progress.fraction) { Text(label) }
            Text(Self.amount(progress)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    /// "42% · 7.3 GB of 17.3 GB", or "42%" before the size is known.
    static func amount(_ progress: DownloadProgress) -> String {
        let percent = "\(Int((min(max(progress.fraction, 0), 1) * 100).rounded(.down)))%"
        guard progress.totalBytes > 0 else { return percent }
        let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return "\(percent) · \(size(progress.bytesReceived)) of \(size(progress.totalBytes))"
    }
}

/// Custom instructions, as in ChatAgain: the user's own words for every new chat; "Use in This Chat" for the chat under
/// way. Saved as typed, as macOS settings are; "Saved" shows once typing pauses.
private struct CustomInstructionsSection: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.customInstructionsKey) private var customInstructions = ""
    @State private var edits = 0
    @State private var saved = false
    @State private var applied: String?

    var body: some View {
        Section("Custom instructions") {
            TextEditor(text: $customInstructions)
                .font(.body)
                .frame(minHeight: 100)
                .onChange(of: customInstructions) { _, _ in edits += 1 }
            Text("Tell the assistant about you and how to answer (\"I'm a nurse; keep answers short; use metric units\"). Used by new chats. The chat you're in keeps the instructions it started with.")
                .font(.caption).foregroundStyle(.secondary)
            // Its own line, always laid out and only faded in, so nothing around it moves while typing.
            Label("Saved", systemImage: "checkmark")
                .font(.caption).foregroundStyle(.secondary)
                .opacity(saved ? 1 : 0)
                .accessibilityHidden(!saved)
            HStack {
                Button("Use in This Chat") {
                    applied = chat.useInstructionsInThisChat()
                        ? "The chat you're in now uses these. A long chat may keep some of its earlier habits."
                        : "Open a chat first (and wait for its reply to finish)."
                }
                .disabled(chat.controller == nil || chat.status != .ready)
                if let applied { Text(applied).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .task(id: edits) {
            guard edits > 0 else { return }
            applied = nil
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation { saved = true }
            try? await Task.sleep(for: .seconds(2))
            withAnimation { saved = false }
        }
    }
}

/// Files: each chat's own folder (scratch), and the user's folders the assistant may use,
/// each with an access level.
private struct FilesFolderSection: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        Section("Files") {
            HStack {
                Text("Each chat has its own folder for attachments, saved pages and files the assistant creates. It's deleted with the chat.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show This Chat's Folder") { chat.showFilesInFinder() }
                    .disabled(chat.filesFolder == nil)
            }
        }
        Section {
            ForEach(chat.workspaces) { workspace in
                WorkspaceSettingsRow(
                    workspace: workspace, isDefault: chat.defaultWorkspaceID == workspace.id, isAvailable: chat.isAvailable(workspace),
                    actions: WorkspaceSettingsActions(
                        rename: { chat.renameWorkspace(workspace.id, to: $0) },
                        setDescription: { text in chat.updateWorkspace(workspace.id) { $0.description = text } },
                        setAccess: { access in chat.updateWorkspace(workspace.id) { $0.access = access } },
                        setDefault: { on in chat.setDefaultWorkspace(on ? workspace.id : nil) },
                        showInFinder: { chat.showWorkspaceInFinder(workspace.id) },
                        remove: { chat.removeWorkspace(workspace.id) }))
            }
            HStack {
                Text(chat.workspaces.isEmpty
                     ? "Add a folder, such as your code or your notes, and the assistant can search and read it, and change files if you allow it. Secrets such as .env files and keys are never read."
                     : "Each chat works in at most one of these folders, the one you choose in its folder menu; other chats can't reach it. New chats start in the default folder, or in none. Secrets such as .env files and keys are never read, and removing a workspace leaves the folder alone.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Add Workspace…") { chat.addWorkspace() }
            }
        } header: {
            Text("Workspaces")
        }
    }
}

private struct ModelSettings: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.modelKey) private var model = defaultModel.description
    @AppStorage(AppSettings.toolPickerKey) private var toolPicker = ToolPickerChoice.apple.rawValue
    @AppStorage(AppSettings.thinkingKey) private var thinking = true
    @AppStorage(AppSettings.inklingEffortKey) private var inklingEffort = InklingEffort.standard.rawValue
    @AppStorage(AppSettings.thinkingCapKey) private var thinkingCap = ThinkingCap.standard.rawValue
    @AppStorage(AppSettings.qwenThinkingKey) private var qwenThinking = AppSettings.qwenThinking.rawValue
    @AppStorage(AppSettings.doryThinkingKey) private var doryThinking = AppSettings.doryThinking.rawValue
    @AppStorage(AppSettings.mtpKey) private var mtp = false
    @AppStorage(AppSettings.promptLookupKey) private var promptLookup = true
    @AppStorage(AppSettings.developerKey) private var developer = false
    @AppStorage(AppSettings.compactsByModelKey) private var compactsByModel = true

    var body: some View {
        Form {
            ChatModelSections(chat: chat, registry: chat.lab.models, model: $model, mtp: $mtp)
            Section("Test") {
                Button("Test Selected Model…") { chat.openModelTest(for: ModelID(model) ?? chat.modelID) }
                    .disabled(chat.status == .needsModel)
                Text("A few short messages, including tool calls, to see whether the model works in LocalLM Chat before you rely on it. A reply that hangs or loops is stopped. Opens in the chat window.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Answering") {
                if ModelID(model) == OfferedModels.inkling2Mini.id {
                    Picker("How much Inkling thinks", selection: $inklingEffort) {
                        ForEach(InklingEffort.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Text("Inkling always thinks before it answers. Less gives shorter thinking and slightly less careful answers. Applies from your next message.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let id = ModelID(model), QwenThinking.applies(to: id) {
                    Picker("How much Qwen4 thinks", selection: $qwenThinking) {
                        ForEach(QwenThinking.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Text("High suits reviews, plans and hard questions. Low plans briefly, then writes: good for long writing. Off answers straight away. Applies from your next message.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let id = ModelID(model), DoryThinking.applies(to: id) {
                    Picker("How much Dory thinks", selection: $doryThinking) {
                        ForEach(DoryThinking.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Text("Low suits most chats. Full does better on hard questions, but takes longer and can go round in circles. Off answers straight away. Dory is made for English. Applies from your next message.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if ModelID(model) == OfferedModels.lfm25_24B.id {
                    Text("LFM2.5 24B always thinks before it answers, so there's no switch for it.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                Toggle("Let the model think before answering", isOn: $thinking)
                Text("Qwen3.8, Gemma 4, Nemotron and similar models reason first (\"Thinking…\"), which helps with harder questions. Off, they answer straight away: faster, but less careful. Applies from your next message. Models without a switch, such as Apple's, ignore it.")
                    .font(.caption).foregroundStyle(.secondary)
                }
                if OfferedModels.isGlimmer15(ModelID(model)) {
                    Text("Muse Glimmer 1.5 always thinks: off, it thinks less. Changing this in a long chat makes the next reply slow to start, as the model reads the chat again.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if OfferedModels.isMistral5(ModelID(model)) {
                    Text("Mistral 5 Nano always thinks: off, it thinks less. Changing this in a long chat makes the next reply slow to start, as the model reads the chat again.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                let alwaysThinks = OfferedModels.alwaysThinks(ModelID(model))
                let id = ModelID(model)
                let thinksNow = id.map { QwenThinking.applies(to: $0) } == true ? qwenThinking != QwenThinking.off.rawValue
                    : id.map { DoryThinking.applies(to: $0) } == true ? doryThinking != DoryThinking.off.rawValue : thinking
                if thinksNow || alwaysThinks {
                    Picker("How long it may think", selection: $thinkingCap) {
                        ForEach(ThinkingCap.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Text("At the limit it stops thinking and answers, or does the next step. Standard suits most work; Long gives hard problems more room. With No limit, long writing can go round in circles: the model drafts in its thinking and keeps redrafting.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if ModelID(model) == OfferedModels.nemotron.id {
                    Text(thinking
                         ? "Nemotron thinks at length before it answers, so replies take a while even though it writes quickly."
                         : "Nemotron answers much less well with thinking off. Turn it on for anything but quick questions.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let head = chat.mtpHead {
                    Toggle("Speed helper (MTP)", isOn: $mtp)
                    Text(chat.mtpStatus).font(.callout).foregroundStyle(.secondary)
                    if mtp, let reply = chat.mtpLastReply {
                        Text("Last reply: \(reply)").font(.callout).foregroundStyle(.secondary)
                    }
                    if mtp, !chat.mtpHeadDownloaded {
                        if let progress = chat.mtpDownload {
                            DownloadBar(label: "Downloading \(head.repo)…", progress: progress)
                        } else {
                            Button("Download the Speed Helper (about \(head.size))") { Task { await chat.downloadMTPHead() } }
                        }
                    }
                    if let caption = chat.mtpCaption {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                    }
                } else if let withheld = chat.mtpWithheld {
                    Text(withheld).font(.caption).foregroundStyle(.secondary)
                }
                // Prompt lookup is on for everyone; developer mode can turn it off to compare.
                if developer, chat.supportsPromptLookup {
                    Toggle("Prompt lookup (developer)", isOn: $promptLookup)
                    Text(chat.promptLookupCaption).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let id = ModelID(model) { LongChatSection(chat: chat, id: id, compactsByModel: compactsByModel) }
            Section("Picking tools") {
                Picker("Tool picker", selection: $toolPicker) {
                    ForEach(ToolPickerChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: toolPicker) { _, _ in Task { await chat.choosePicker() } }
                Text(chat.pickerStatus).font(.callout).foregroundStyle(.secondary)
                if toolPicker != ToolPickerChoice.apple.rawValue, !chat.deciderDownloaded {
                    if let progress = chat.deciderDownload {
                        DownloadBar(label: "Downloading \(deciderRepo)…", progress: progress)
                    } else {
                        Button("Download the Decider (about 2.3 GB)") { Task { await chat.downloadDecider() } }
                    }
                }
                Text("A small model reads each message and picks the tool sources it needs, so the chat model sees only those. Apple's on-device model picks by default, and the decider (Qwen3-4B) when Apple Intelligence isn't available. Automatic uses the decider when it fits beside the chat model, and Apple's on-device model when it doesn't. Without either, tools are picked by keyword.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Prompt cache") {
                Text(chat.promptCacheSummary).font(.callout)
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings › Models › Long chats (2026-12-21): where the selected model's chats become a summary. Empty is the
/// default: its tested start point (`CompactionPolicy.measured`) when summarizing by model is on, else 32,000 (100,000
/// for a remote model). The user's point wins over both; this Mac's memory and the model's window still bring it
/// sooner (`CompactionPolicy.limit`).
private struct LongChatSection: View {
    @ObservedObject var chat: ChatModel
    let id: ModelID
    let compactsByModel: Bool
    @State private var share = 100

    private var tested: Int? { CompactionPolicy.measured[id.rawValue] }
    private var usual: Int { AppSettings.usualCompactionPoint(for: id.rawValue, byModel: compactsByModel) }
    /// The shares that stay above the smallest point (a 32,000 model has no 25%), and the one saved, whatever it is.
    private var choices: [Int] {
        let fitting = AppSettings.compactionShareChoices.filter { $0 == 100 || usual * $0 / 100 >= AppSettings.minimumCompactionPoint }
        return fitting.contains(share) ? fitting : (fitting + [share]).sorted(by: >)
    }

    var body: some View {
        Section("Long chats") {
            if !AppSettings.adjustsCompaction(usual: usual) {
                LabeledContent("Summarize at") { Text("\(usual.formatted()) tokens") }
                Text(fixedCaption).font(.caption).foregroundStyle(.secondary)
            } else {
                Picker("Summarize at", selection: Binding(get: { share }, set: { new in
                    AppSettings.setCompactionShare(new, for: id)
                    share = new
                    chat.compactionSettingsChanged()
                })) {
                    ForEach(choices, id: \.self) { percent in
                        Text("\(percent)% · \(AppSettings.compactionPoint(percent, of: usual).formatted()) tokens").tag(percent)
                    }
                }
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { share = AppSettings.compactionShare(for: id) }
        .onChange(of: id) { _, new in share = AppSettings.compactionShare(for: new) }
    }

    private var fixedCaption: String {
        let which = if compactsByModel, tested != nil { "where this model was tested" } else { "the standard size" }
        return "When a chat passes this size (\(which)), its earlier messages become a summary, or sooner if this Mac's "
            + "memory or the model's context window needs it. It can be changed only for models that summarize at "
            + "\(AppSettings.smallestAdjustableCompactionPoint.formatted()) tokens or more: lower would summarize every few messages."
    }

    private var caption: String {
        let full = if compactsByModel, tested != nil { "where this model was tested" }
            else if tested != nil { "the standard size, as summarizing by model is off" }
            else { "the standard size; this model's own point hasn't been tested" }
        return "When a chat passes this size, its earlier messages become a summary. 100% is \(usual.formatted()), \(full). "
            + "Smaller keeps the model sharper in a long chat, with more summaries; the summary still comes sooner if this "
            + "Mac's memory or the model's context window needs it. The open chat takes a change at once: past the new "
            + "size, it's summarized now, or after the reply in progress."
    }
}

/// A recommended model's name, with a badge on the one selected at first launch and on one that's tight on this Mac.
struct RecommendedModelTitle: View {
    let model: OfferedModel

    var body: some View {
        HStack(spacing: 6) {
            Text(model.name).fontWeight(.medium)
            if model.repo == OfferedModels.chat().repo { badge("Recommended", .accentColor) }
            if OfferedModels.isTightFit(model) { badge("Tight fit", .orange) }
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption).foregroundStyle(color).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
    }
}

/// Settings › Models' two model lists (2026-11-16):
/// - Recommended for this Mac: every tested chat model that fits its memory, best first, as at first launch
///   (`OfferedModels.recommended`), each saying what it's good for (`OfferedModels.summary`), whether it's downloaded, with its speed helper (size, downloaded or not) where it has one.
/// - Other available: what else is on this Mac and can chat (downloaded MLX models, Apple's on-device model),
///   without helper models (speed helpers, the decider). Picking one turns the speed helper off. Below it, any
///   other model can be added by its Hugging Face name (validated, downloaded and pinned by the SDK's onboarding flow).
private struct ChatModelSections: View {
    @ObservedObject var chat: ChatModel
    let registry: ModelRegistry
    @Binding var model: String
    @Binding var mtp: Bool
    @State private var failure: String?
    @State private var addRepoID = ""
    @State private var onboarding: ModelOnboardingModel?

    private var selected: ModelID? { ModelID(model) }
    private var recommended: [OfferedModel] { OfferedModels.recommended() }
    private var onDisk: Set<String> { Set(registry.installedModels.map(\.repoID)) }


    private var others: [ModelID] {
        let recommendedIDs = Set(recommended.map(\.id))
        var seen = Set<ModelID>()
        let installed = registry.installedModels.compactMap { ModelID(scheme: "mlx", rest: $0.repoID) }
        return (registry.knownModels + installed).filter { id in
            guard seen.insert(id).inserted, !recommendedIDs.contains(id) else { return false }
            if id.scheme == "mlx" { return onDisk.contains(id.rest) && !OfferedModels.isHelper(id.rest) }
            if case .available = registry.availability(for: id) { return true }
            return false
        }
        .sorted { name(for: $0).localizedStandardCompare(name(for: $1)) == .orderedAscending }
    }

    private func name(for id: ModelID) -> String {
        if let offered = OfferedModels.all.first(where: { $0.id == id }) { return offered.name }
        if id.scheme == "mlx" { return id.rest }
        return id.rest.isEmpty ? id.scheme : id.rest
    }

    var body: some View {
        Section {
            ForEach(recommended, id: \.repo) { offered in recommendedRow(offered) }
            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
        } header: {
            Text("Recommended for this Mac (\(OfferedModels.memoryGB) GB)")
        } footer: {
            Text("Tested with LocalLM Chat and fit this Mac's memory, best first. The model chosen here is the one new chats start with; each chat keeps its own model. To move a chat to another model, use Chat › Continue with Another Model.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            if others.isEmpty {
                Text("No other models on this Mac.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(others, id: \.rawValue) { id in
                Button {
                    model = id.description
                    mtp = false
                } label: {
                    HStack {
                        radio(selected == id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name(for: id))
                            imagesLine(for: id)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                TextField("Add a model from Hugging Face (namespace/model-id)", text: $addRepoID)
                    .textFieldStyle(.roundedBorder)
                    .disabled(onboarding != nil)
                    .onSubmit(startAdd)
                Button("Add", action: startAdd)
                    .disabled(addRepoID.trimmingCharacters(in: .whitespaces).isEmpty || onboarding != nil)
            }
            if let onboarding {
                ModelOnboardingView(
                    model: onboarding,
                    onFinished: { _ in
                        addRepoID = ""
                        self.onboarding = nil
                        chat.modelsChanged()
                    },
                    onDismiss: { self.onboarding = nil })
            }
        } header: {
            Text("Other available")
        } footer: {
            Text("Models already on this Mac that aren't recommended for it, and any you add. They haven't been tested with LocalLM Chat. Picking one turns the speed helper off.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func startAdd() {
        let repoID = addRepoID.trimmingCharacters(in: .whitespaces)
        guard !repoID.isEmpty, onboarding == nil else { return }
        let model = ModelOnboardingModel(requests: [ModelOnboardingRequest(repoID: repoID)],
                                         source: ModelOnboardingSource(registry: registry))
        onboarding = model
        model.start()
    }

    private func radio(_ on: Bool) -> some View {
        Image(systemName: on ? "largecircle.fill.circle" : "circle")
            .foregroundStyle(on ? Color.accentColor : .secondary)
    }

    @ViewBuilder
    private func recommendedRow(_ offered: OfferedModel) -> some View {
        let downloaded = onDisk.contains(offered.repo)
        HStack(alignment: .top) {
            Button { model = offered.id.description } label: { radio(selected == offered.id) }
                .buttonStyle(.plain)
                .disabled(!downloaded)
                .help(downloaded ? "Use \(offered.name)" : "Download it first")
            VStack(alignment: .leading, spacing: 2) {
                RecommendedModelTitle(model: offered)
                Text([offered.size, OfferedModels.summary(of: offered)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                downloadProgress(offered.repo)
                // The summary says it for the others; this one sees only with its vision part.
                if OfferedModels.visionParts[offered.repo] != nil { imagesLine(for: offered.id) }
                visionPartLine(for: offered)
                helperLine(for: offered)
            }
            Spacer()
            downloadState(offered.repo, downloaded: downloaded, label: "Download").fixedSize()
        }
    }

    /// Whether the model sees attached images, known once it's downloaded; nothing for one that doesn't.
    @ViewBuilder
    private func imagesLine(for id: ModelID) -> some View {
        if chat.sendsImages(to: id) {
            let checked = if case .checked = OfferedModels.all.first(where: { $0.id == id })?.images { true } else { false }
            Text(checked ? "Sees images" : "Sees images (not checked in LocalLM Chat)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The vision part of a model whose own download is text only, until it's on disk: `imagesLine` speaks after that.
    @ViewBuilder
    private func visionPartLine(for offered: OfferedModel) -> some View {
        if let part = OfferedModels.visionParts[offered.repo], !onDisk.contains(part.repo) {
            HStack(spacing: 6) {
                Text("To see images, \(part.size): \(isDownloading(part.repo) ? "downloading" : "not downloaded")")
                    .font(.caption).foregroundStyle(.secondary)
                downloadState(part.repo, downloaded: false, label: "Download Image Support").controlSize(.small)
            }
            downloadProgress(part.repo)
        }
    }

    @ViewBuilder
    private func helperLine(for offered: OfferedModel) -> some View {
        if let head = OfferedModels.mtpHead(for: offered.id), OfferedModels.isBuiltIn(head) {
            Text("Speed helper: included").font(.caption).foregroundStyle(.secondary)
        } else if let head = OfferedModels.mtpHead(for: offered.id) {
            let headOnDisk = onDisk.contains(head.repo)
            HStack(spacing: 6) {
                Text("Speed helper, \(head.size): \(headOnDisk ? "downloaded" : isDownloading(head.repo) ? "downloading" : "not downloaded")")
                    .font(.caption).foregroundStyle(headOnDisk ? .green : .secondary)
                if !headOnDisk { downloadState(head.repo, downloaded: false, label: "Download Helper").controlSize(.small) }
            }
            if !headOnDisk { downloadProgress(head.repo) }
        } else {
            Text(offered.id == OfferedModels.gemma4_26B_A4B.id ? "No speed helper: it didn't make this model faster"
                                                                : "No speed helper")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func progress(of repo: String) -> DownloadProgress? {
        ModelID(scheme: "mlx", rest: repo).flatMap { registry.downloads[$0] }
    }

    private func isDownloading(_ repo: String) -> Bool { progress(of: repo) != nil }

    /// A running download, on a line of its own under what it's for: beside the name, a model's and its helper's
    /// squeezed each other's text into columns (2026-12-26).
    @ViewBuilder
    private func downloadProgress(_ repo: String) -> some View {
        if let progress = progress(of: repo) {
            HStack(spacing: 6) {
                ProgressView(value: progress.fraction).frame(width: 120)
                Text(DownloadBar.amount(progress)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Button("Cancel") { registry.cancelDownload(repo) }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
        }
    }

    /// Whether it's downloaded, or the button that downloads it; nothing while it's downloading (`downloadProgress`).
    @ViewBuilder
    private func downloadState(_ repo: String, downloaded: Bool, label: String) -> some View {
        if downloaded {
            Text("Downloaded").font(.caption).foregroundStyle(.green)
        } else if !isDownloading(repo) {
            Button(label) {
                Task {
                    do { failure = nil; try await registry.startDownload(repo); chat.modelsChanged() }
                    catch is CancellationError {}
                    catch { failure = "\(repo) didn't download: \(error.localizedDescription)" }
                }
            }
        }
    }
}

private struct PrivacySettings: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.diskCacheKey) private var diskCache = false
    @AppStorage(AppSettings.quickResumeBudgetKey) private var budgetGB = 0
    @AppStorage(AppSettings.externalProgramsKey) private var externalPrograms = false
    @AppStorage(AppSettings.asksBeforeSendingReadContentKey) private var asksBeforeSending = true
    @State private var confirmClear = false
    @State private var confirmPrograms = false
    /// What Quick resume has stored on disk now, read off the main thread (nil while reading).
    @State private var stored: Int64?
    @State private var clearing = false

    var body: some View {
        Form {
            Section("Quick resume") {
                Toggle("Quick resume: chats you reopen after a relaunch start sooner (stored encrypted on this Mac)", isOn: $diskCache)
                Text("The model doesn't have to re-read a long chat when you come back to it. What's stored is encrypted with a key in your Keychain. Takes effect the next time the app opens.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Use up to", selection: $budgetGB) {
                    Text("Automatic (\(Int((Double(MLXPromptCacheDisk.defaultBudgetBytes) / 1e9).rounded())) GB on this Mac)").tag(0)
                    ForEach(AppSettings.quickResumeBudgetChoices, id: \.self) { Text("\($0) GB").tag($0) }
                }
                .disabled(!diskCache)
                Text("When it's full, the chats used least recently are dropped first. A long chat on a large model takes 4–5 GB. Takes effect the next time the app opens.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Clear Quick Resume Data") {
                        clearing = true
                        Task {
                            await chat.clearQuickResume()
                            await readStored()
                            clearing = false
                        }
                    }
                    .disabled(clearing || stored == 0)
                    if clearing {
                        ProgressView().controlSize(.small)
                    } else if let stored {
                        Text(stored == 0 ? "Nothing stored" : "\(String(format: "%.1f", Double(stored) / 1e9)) GB stored on this Mac")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .task { await readStored() }
            // One switch for every way the app could run a program on this Mac. It's permission to run programs at
            // all, not trust in any one of them: each still runs in its own sandbox profile, with its own approval
            // per call.
            Section("External programs") {
                Toggle("Allow external programs", isOn: Binding(
                    get: { externalPrograms },
                    set: { on in if on { confirmPrograms = true } else { externalPrograms = false } }))
                    .disabled(!ExternalPrograms.isSupported)
                Text(ExternalPrograms.isSupported
                     ? "Lets the assistant use programs on this Mac that you set up: your scripts and commands, and MCP servers that run as local programs. Each runs in a sandbox that keeps it to its own folder, with no network unless you allow it, and asks before it runs, as you choose."
                     : "Not available in the Mac App Store version: apps there can't run other programs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Sending text out") {
                Toggle("Ask before sending out text the assistant has read", isOn: $asksBeforeSending)
                Text("A file or web page can contain hidden instructions to send your information somewhere. With this on, you're asked when a call to an MCP server, or to a command with network access, contains text copied from something the assistant read, even if you trust the server or always allow the tool. It can miss short or reworded text.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Everything") {
                Text("Chats stay on this Mac. Clear All deletes every chat and its files, the prompt cache, and your tool sources with their sign-ins and tokens.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Clear All…", role: .destructive) { confirmClear = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Allow external programs?", isPresented: $confirmPrograms) {
            Button("Allow") { externalPrograms = true }
        } message: {
            Text("Programs you add can then run when a message needs them. Each one is sandboxed: it can write only in its own folder and temporary files, can't read the rest of your home folder, and has no network unless you allow it. You can turn this off at any time.")
        }
        .confirmationDialog("Delete every chat, the cache and all tool sources?", isPresented: $confirmClear) {
            Button("Clear All", role: .destructive) { chat.clearAll() }
        } message: {
            Text("This can't be undone.")
        }
    }
}

/// Plug-ins on or off, MCP servers (the SDK's server list), and how tool changes are handled.
@ViewBuilder private var driftChoices: some View {
    Text("Standard: ask about risky changes").tag("standard")
    Text("Strict: ask about every change").tag("strict")
    Text("Permissive: accept and log").tag("permissive")
}

struct ToolSourcesPane: View {
    @ObservedObject var chat: ChatModel
    @AppStorage(AppSettings.driftPolicyKey) private var drift = "standard"
    @AppStorage(AppSettings.untrustedDriftPolicyKey) private var untrustedDrift = "strict"
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $tab) {
                Text("Built-in").tag(0)
                Text("MCP Servers").tag(1)
                Text("Commands").tag(3)
                Text("Changes").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch tab {
            case 0: PluginList(chat: chat)
            case 1: MCPServerPickerView(manager: chat.servers, toolsMode: .dynamic)
            case 3: CommandList(chat: chat)
            default:
                Form {
                    Section("When a server changes its tools") {
                        Picker("Trusted servers", selection: $drift) { driftChoices }
                        Picker("Untrusted servers", selection: $untrustedDrift) { driftChoices }
                    }
                    Text("A server can change what its tools say they do. Standard asks you before using a tool whose description or permissions changed, and accepts harmless changes on its own; Strict asks about every change; Permissive accepts and logs. A change applies right away, to changes already waiting too.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct PluginList: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        List {
            ForEach(chat.lab.tools.plugins, id: \.id) { plugin in
                PluginRow(plugin: plugin)
            }
            Text("Plug-ins run on this Mac. Those that read personal data ask macOS for access the first time a message needs them.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Images: whether Apple's on-device model looks at photos for a chat model that can't see them. It does so as a tool
/// and returns what it saw as text. A chat model that sees is sent the pictures instead.
private struct ImageLookerToggle: View {
    @AppStorage(AppSettings.imageLookerKey) private var look = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Use Apple Intelligence to look at photos", isOn: $look)
            Text(ImagesPlugin.onDeviceLooker() == nil
                 ? "Apple Intelligence isn't available on this Mac, so a chat model that can't see images gets only the text in them."
                 : "For a chat model that can't see images, Apple's on-device model describes a photo and reads its label. Screenshots are read as text. A model that sees images looks at them itself. Applies to the next chat you open.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PluginRow: View {
    let plugin: any ToolPlugin
    @AppStorage private var enabled: Bool
    @AppStorage private var approval: String
    @State private var excluded: Set<String>

    init(plugin: any ToolPlugin) {
        self.plugin = plugin
        _enabled = AppStorage(wrappedValue: true, AppSettings.pluginKey(plugin.id))
        _approval = AppStorage(wrappedValue: PluginApprovalChoice(plugin.defaultApproval).rawValue,
                               AppSettings.pluginApprovalKey(plugin.id))
        _excluded = State(initialValue: AppSettings.pluginExcluded(plugin.id))
    }

    private var toolNames: [String] { plugin.makeTools().map(\.name) }

    /// "Calendar – 4 tools", "Clock – 1 tool", or "Calendar – 3 of 4 tools on" when some are unchecked: with the
    /// plug-in's name, since a bare count between two plug-ins read as either's (2026-11-24).
    private var toolsLabel: String {
        let names = toolNames
        let on = names.filter { !excluded.contains($0) }.count
        let all = names.count == 1 ? "1 tool" : "\(names.count) tools"
        return "\(plugin.displayName) – " + (on == names.count ? all : "\(on) of \(all) on")
    }

    /// Whether any of its tools can change data: only then does "Before a tool runs" mean anything.
    private var changesData: Bool {
        plugin.makeTools().contains { (($0 as? any ImpactRatedTool)?.impact ?? .mutate) > .read }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plugin.displayName)
                    Text(plugin.card.summary).font(.caption).foregroundStyle(.secondary)
                    if !plugin.requiredPermissions.isEmpty {
                        Text("Needs access to: " + plugin.requiredPermissions.map(\.rawValue).sorted().joined(separator: ", "))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            if plugin.id == "locallmlab.images" { ImageLookerToggle().disabled(!enabled).padding(.leading, 20) }
            if changesData {
                Picker("Before a tool runs", selection: $approval) {
                    ForEach(PluginApprovalChoice.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.menu)
                .disabled(!enabled)
                .padding(.leading, 20)
                if approval == PluginApprovalChoice.never.rawValue, !plugin.requiredPermissions.isEmpty {
                    Text("The model can add, change and delete \(plugin.displayName.lowercased()) items without asking you.")
                        .font(.caption).foregroundStyle(.orange)
                        .padding(.leading, 20)
                }
            }
            // One tool at a time (lab.tools.setToolExcluded): e.g. Calendar without deleting events. The label counts
            // them ("5 tools", "4 of 5 tools on"): the same "Tools" under every plug-in said nothing (2026-11-24).
            DisclosureGroup(toolsLabel) {
                ForEach(toolNames, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { !excluded.contains(name) },
                        set: { on in
                            if on { excluded.remove(name) } else { excluded.insert(name) }
                            UserDefaults.standard.set(excluded.sorted(), forKey: AppSettings.pluginExcludedKey(plugin.id))
                        }))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                }
                Text("Uncheck a tool to disable it.").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.caption)
            .disabled(!enabled)
            .padding(.leading, 20)
        }
    }
}

extension ChatModel {
    /// The user-facing sentence for the prompt cache (3.0).
    var promptCacheSummary: String {
        modelID.scheme == "mlx" ? mlx.promptCacheStatus(for: modelID).summary
            : "The prompt cache is for models running through MLX; Apple's model manages its own."
    }
}

/// Settings › Tool Sources › Commands: the user's commands, a changed script to review,
/// and a form to add one.
private struct CommandList: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if chat.commands.isEmpty {
                    Text("No commands yet. Add one below, or say \"here's my test script: ./scripts/test.sh\" in a chat.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(chat.commands) { command in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(command.name).bold()
                            Text(command.impact == .read ? "reads" : command.impact == .mutate ? "changes files" : "can delete")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Remove", role: .destructive) { chat.removeCommand(command.id) }
                        }
                        Text(command.displayLine).font(.system(size: 12, design: .monospaced))
                        Text("in \(chat.workspace(holding: command.workingDirectory).map { "the \($0.id) workspace (\($0.access.label))" } ?? command.workingDirectory) · network \(command.network == .none ? "off" : "on")")
                            .font(.caption).foregroundStyle(.secondary)
                        if let reason = chat.excludedCommands[command.id] {
                            Label("Not offered: \(reason).", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        let changed = command.changedFiles
                        if !changed.isEmpty {
                            HStack {
                                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                Text("\(changed.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")) changed since you added it. It won't run until you accept.")
                                Button("Accept") { chat.acceptCommandChange(command.id) }
                            }
                            .font(.caption)
                        }
                    }
                    Divider()
                }
                Text("Add a command").font(.headline)
                AddCommandForm(chat: chat)
            }
            .padding(.vertical, 4)
        }
    }
}

extension PrivacySettings {
    /// Quick resume's size on disk; walks the folder, so off the main thread.
    fileprivate func readStored() async {
        stored = await Task.detached { MLXPromptCacheDisk().storedBytes }.value
    }
}
