import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import SwiftUI

struct RootView: View {
    @ObservedObject var chat: ChatModel
    var library: ConversationStore
    @SceneStorage("sidebar") private var sidebarVisible = true

    var body: some View {
        NavigationSplitView {
            ChatSidebar(store: library, selection: chat.currentID, open: { chat.open($0) }, delete: { chat.delete($0) },
                        responding: chat.status == .responding, notice: chat.busyNote,
                        detail: { meta in meta.model.flatMap { ModelID($0) }?.shortNameParts.model })
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            Group {
                if chat.status == .needsModel {
                    OnboardingView(chat: chat)
                } else if let controller = chat.controller, controller.session != nil {
                    VStack(spacing: 0) {
                        ConversationView(chat: chat, controller: controller)
                        Divider()
                        if let workspace = chat.unavailableWorkspace {
                            UnavailableWorkspaceNote(workspace: workspace) { chat.chooseAgain(workspace) }
                        }
                        ChatModelNotes(chat: chat)
                        Composer(chat: chat, controller: controller)
                    }
                } else {
                    ChatEmptyStateView(title: "LocalLM Chat",
                                       message: "Everything runs on this Mac. Tools are picked for each message and connected only when needed.") {
                        chat.newConversation()
                    }
                }
            }
            // Free to shrink: without it the split view took the chat list's full height, the window's content was laid
            // out taller than the window, and the list had nothing to scroll (macOS 27, 2026-11-04).
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationTitle(chat.currentID.flatMap { library.meta($0)?.title } ?? "LocalLM Chat")
            .toolbar {
                ToolbarItemGroup {
                    if chat.status == .responding {
                        Button { chat.stop() } label: { Label("Stop", systemImage: "stop.circle") }
                    }
                    // One workspace per chat: pick it here; only it and the chat's own folder reach this chat's
                    // plug-ins, and the others don't exist for this chat. The button says which one it is; one the
                    // app can't open says so and offers to pick it again, rather than greying out (2026-11-12).
                    Menu {
                        Section("This chat works in") {
                            Toggle("None (this chat's folder only)", isOn: Binding(
                                get: { chat.currentWorkspaceID == nil }, set: { if $0 { chat.setWorkspace(nil) } }))
                            ForEach(chat.workspaces) { workspace in
                                if chat.isAvailable(workspace) {
                                    Toggle("\(workspace.id) (\(workspace.access.label))", isOn: Binding(
                                        get: { chat.currentWorkspaceID == workspace.id }, set: { if $0 { chat.setWorkspace(workspace.id) } }))
                                } else {
                                    Button("\(chat.currentWorkspaceID == workspace.id ? "✓ " : "")\(workspace.id): can't open, choose it again…") {
                                        chat.chooseAgain(workspace)
                                    }
                                }
                            }
                        }
                        .disabled(chat.currentID == nil || chat.status == .responding)
                        Divider()
                        Button("Show This Chat's Folder") { chat.showFilesInFinder() }
                            .disabled(chat.filesFolder == nil)
                        if let id = chat.currentWorkspaceID, chat.unavailableWorkspace == nil {
                            Button("Show \(id) in Finder") { chat.showWorkspaceInFinder(id) }
                        }
                        Button("Add a Folder for This Chat…") { chat.addWorkspaceForThisChat() }
                            .disabled(chat.currentID == nil || chat.status == .responding)
                    } label: {
                        Label {
                            Text(chat.currentWorkspaceID ?? "No workspace")
                        } icon: {
                            Image(systemName: chat.unavailableWorkspace != nil ? "exclamationmark.triangle" : "folder")
                        }
                        .labelStyle(.titleAndIcon)
                    }
                    .help(chat.unavailableWorkspace.map { "This chat's workspace, \($0.id), can't be opened" }
                          ?? chat.currentWorkspaceID.map { "This chat works in \($0); other chats can't reach it unless you choose it there" }
                          ?? "No workspace: this chat uses only its own folder")
                    Button { chat.showSources = true } label: { Label("Tool Sources", systemImage: "puzzlepiece.extension") }
                        .help("Plug-ins and MCP servers the assistant can use")
                    // Not disabled while a reply runs: a click says why it can't start one (busyNote).
                    Button { chat.newConversation() } label: { Label("New Chat", systemImage: "square.and.pencil") }
                }
            }
        }
        .frame(minWidth: 760, minHeight: 560)
        .onChange(of: chat.status) { _, status in if status != .responding { chat.busyNote = nil } }
        .sheet(isPresented: $chat.showSources) {
            VStack(alignment: .trailing) {
                ToolSourcesPane(chat: chat)
                Button("Done") { chat.showSources = false }.keyboardShortcut(.defaultAction)
            }
            .padding()
            .frame(minWidth: 620, minHeight: 560)
        }
        .toolConfirmationSheet(chat.toolConfirm)
        .mcpElicitationSheet(chat.elicitation)
        .sheet(isPresented: $chat.showModelTest) {
            ModelTestView(chat: chat, test: chat.modelTest)
        }
        // While a model test runs, its errors go in its report, not in an alert over it.
        .alert("Something went wrong", isPresented: Binding(get: { chat.errorMessage != nil && !chat.showModelTest }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("OK") { chat.errorMessage = nil }
        } message: {
            Text(chat.errorMessage ?? "")
        }
        .task { await chat.start() }
    }
}

/// First launch, in two steps:
/// 1. The tool picker (the decider), only when it would pick: Apple's on-device model picks tools by default
///    (2026-12-09), so the decider is downloaded here only when Apple Intelligence isn't available or another picker
///    was chosen. The user is told what it is and what it costs, and one OK downloads it. Otherwise this step is
///    left out, and Settings › Picking tools still offers the decider's download.
/// 2. The chat models recommended for this Mac, best first (OfferedModels.recommended): the first three, with the first
///    selected, and a button that shows the rest. OK downloads it, or the user picks another. (Apple's on-device model isn't
///    offered as a chat model.)
/// Each download is checked and pinned to a reviewed version. The app moves on once both are done, so
/// leaving this view never cuts the tool picker's download short.
private struct OnboardingView: View {
    @ObservedObject var chat: ChatModel
    @State private var decider: ModelOnboardingModel?
    @State private var chatDownload: ModelOnboardingModel?
    @State private var choice = OfferedModels.chat().repo
    @State private var showsAll = false
    /// The chat model to use once the tool picker is in.
    @State private var pending: ModelID?
    @State private var confirmCancel = false

    private let recommended = OfferedModels.chat()
    private var chatModel: OfferedModel { OfferedModels.all.first { $0.repo == choice } ?? recommended }
    /// Whether the decider would pick tools: when Apple's on-device model is the picker and can run, it's left out.
    private var needsDecider: Bool { AppSettings.toolPicker != .apple || !chat.applePickerAvailable }
    private var deciderReady: Bool { !needsDecider || chat.deciderDownloaded || decider?.isFinished == true }
    private var deciderAcknowledged: Bool { !needsDecider || chat.deciderDownloaded || decider != nil }
    private var downloading: Bool { decider?.isRunning == true || chatDownload?.isRunning == true }

    var body: some View {
        // Centered when it fits; it scrolls in a window too short for the tool picker's step and the models.
        GeometryReader { window in
            ScrollView { welcome.frame(maxWidth: .infinity, minHeight: window.size.height) }
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 40)).foregroundStyle(.tint)
            Text("Welcome to LocalLM Chat").font(.title.weight(.semibold))
            Text(needsDecider
                 ? "The assistant runs on this Mac, with two models downloaded once, each checked and pinned to a reviewed version."
                 : "The assistant runs on this Mac. Apple's on-device model picks the tools for each message, and the chat model is downloaded once, checked and pinned to a reviewed version.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            if needsDecider {
                step(1, "Tool picker", systemImage: "checklist") { toolPicker }
            }
            if deciderAcknowledged {
                step(needsDecider ? 2 : 1, "Chat model", systemImage: "bubble.left.and.text.bubble.right") { chatModelStep }
            }
            if let pending, !deciderReady {
                Label("Finishing the tool picker, then \(chatModel.name) is ready.",
                      systemImage: "hourglass").font(.callout).foregroundStyle(.secondary)
            }
            // Before step 2's own download starts, its card has the Cancel.
            if downloading && chatDownload != nil {
                Button("Cancel…") { confirmCancel = true }
            }
        }
        .padding(40)
        // LocalLM Chat can't work without its models, so cancelling quits the app.
        .confirmationDialog(downloading ? "Cancel the download?" : "Quit LocalLM Chat?", isPresented: $confirmCancel) {
            Button(downloading ? "Cancel Download and Quit" : "Quit", role: .destructive) {
                decider?.cancel()
                chatDownload?.cancel()
                // Let the downloads stop (a few seconds at most), then quit.
                Task {
                    for _ in 0..<30 where downloading { try? await Task.sleep(for: .milliseconds(100)) }
                    NSApp.terminate(nil)
                }
            }
            Button(downloading ? "Keep Downloading" : "Continue Setup", role: .cancel) {}
        } message: {
            Text(needsDecider ? "LocalLM Chat needs both models to work, so it quits. Open it again to start over."
                              : "LocalLM Chat needs a chat model to work, so it quits. Open it again to start over.")
        }
        .onChange(of: deciderReady) { _, _ in finishIfReady() }
        .onChange(of: chatDownload?.isFinished ?? false) { _, done in
            if done { pending = chatModel.id; finishIfReady() }
        }
    }

    @ViewBuilder private var toolPicker: some View {
        if chat.deciderDownloaded && decider == nil {
            Label("Ready: \(OfferedModels.decider.name).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if let decider {
            ModelOnboardingView(model: decider, showsCancel: false, onDismiss: { self.decider = nil })
        } else {
            Text("LocalLM Chat uses a small model to choose the right tools for each message, so the chat model only sees the ones it needs. It's part of the app: \(OfferedModels.decider.name), a \(OfferedModels.decider.size) download.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("OK") { decider = start(OfferedModels.decider, role: "Tool picker") }
                    .buttonStyle(.borderedProminent)
                Button("Cancel") { confirmCancel = true }
            }
        }
    }

    @ViewBuilder private var chatModelStep: some View {
        if let chatDownload {
            ModelOnboardingView(model: chatDownload, showsCancel: false, onDismiss: { self.chatDownload = nil })
        } else {
            Text("Recommended for this Mac's \(OfferedModels.memoryGB) GB of memory, best first:")
                .fixedSize(horizontal: false, vertical: true)
            modelRows
            if models.count > 3 {
                Button(showsAll ? "Show fewer" : "Show all \(models.count) models that can fit") { showsAll.toggle() }
                    .buttonStyle(.link)
            }
            HStack {
                Button(choice == recommended.repo ? "OK, Download It" : "Download \(chatModel.name)") {
                    chatDownload = start(chatModel, role: "Chat model")
                }
                .buttonStyle(.borderedProminent)
                Button("Cancel") { confirmCancel = true }
            }
            .fixedSize()
        }
    }

    private var models: [OfferedModel] { OfferedModels.recommended() }
    /// The first three, and the one chosen when it's further down.
    private var firstModels: [OfferedModel] {
        models.enumerated().filter { $0.offset < 3 || $0.element.repo == choice }.map(\.element)
    }

    /// Every model scrolls inside the card, so the buttons below stay in view.
    @ViewBuilder private var modelRows: some View {
        Group {
            if showsAll {
                ScrollView { rows(models) }.frame(height: 300)
            } else {
                rows(firstModels)
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private func rows(_ shown: [OfferedModel]) -> some View {
        VStack(spacing: 0) {
            ForEach(shown, id: \.repo) { model in
                if model.repo != shown.first?.repo { Divider() }
                let chosen = model.repo == choice
                Button { choice = model.repo } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(chosen ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            RecommendedModelTitle(model: model)
                            if let summary = OfferedModels.summary(of: model) {
                                Text(summary).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(model.size).font(.callout).foregroundStyle(.secondary).fixedSize()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(chosen ? Color.accentColor.opacity(0.1) : .clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, systemImage: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(number). \(title)", systemImage: systemImage).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func start(_ model: OfferedModel, role: String) -> ModelOnboardingModel {
        let flow = ModelOnboardingModel(
            requests: [ModelOnboardingRequest(role: role, repoID: model.repo, expectedRevision: model.revision)],
            source: ModelOnboardingSource(registry: chat.lab.models))
        flow.start()
        return flow
    }

    /// Both models are in: the chosen chat model becomes the app's, and the decider pairs.
    private func finishIfReady() {
        guard let pending, deciderReady else { return }
        chat.useDownloadedModel(pending)
    }
}

/// Above the message box when the chat's workspace can't be opened: its tools are gone, so say so and offer to pick
/// the folder again (the user's rule: what isn't available says so plainly, 2026-11-12).
private struct UnavailableWorkspaceNote: View {
    let workspace: SavedWorkspace
    let chooseAgain: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("This chat's workspace, \(workspace.id), can't be opened, so the assistant can't use it.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium)).foregroundStyle(.red)
            Spacer()
            Button("Choose It Again…", action: chooseAgain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.red.opacity(0.12))
    }
}

/// Over the message box: a chat whose model isn't on this Mac (read-only, with a way on), and a chat being carried
/// to another model while its summary is written.
private struct ChatModelNotes: View {
    @ObservedObject var chat: ChatModel

    var body: some View {
        if let target = chat.continuing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Summarizing this chat to continue it with \(target.displayName)…").foregroundStyle(.secondary)
                    // What the model is doing: loading, reading the chat, thinking, writing. No time limit; it's
                    // stopped only when nothing moves for a minute or it loops.
                    if let progress = chat.continuingProgress {
                        Text(progress).font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                    }
                }
                Spacer()
                Button("Cancel") { chat.cancelContinue() }
                    .help("Stop the summary and stay in this chat.")
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 8)
        } else if let missing = chat.missingModel {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("This chat's model, \(missing.displayName), isn't on this Mac, so the chat is read-only.")
                Spacer()
                ContinueWithModelMenu(chat: chat).fixedSize()
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}
