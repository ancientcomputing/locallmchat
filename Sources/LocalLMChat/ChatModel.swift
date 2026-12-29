import AppKit
import Combine
import SwiftUI
import Foundation
import FoundationModels
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference
import LocalLMLabSDKMCPAppsHost

@MainActor
final class ChatModel: ObservableObject {
    enum Status: Equatable {
        case needsModel
        case ready
        case responding
    }

    /// Every chat on disk: Application Support/LocalLMChat/Conversations.
    let library = ConversationStore(directory: ChatModel.conversationsDirectory)
    let lab: LocalLMLab
    let mlx: MLXModelProvider
    let manager: MCPServerManager
    let servers: MCPServerManagerObservable
    let toolConfirm = ToolConfirmationPresenter()
    /// A server asking the user something in the middle of a tool call (MCP elicitation): a sheet.
    let elicitation = MCPElicitationPresenter()
    let widgetCache = MCPAppWidgetCache()
    let pool = MCPAppViewPool(limit: 3)
    private let authorizer: any ToolCallAuthorizer
    private let localServers = LocalServerIDs()
    /// Every security-relevant event the SDK reports, written as it happens (AuditLog.swift).
    let auditLog: AuditLog

    @Published private(set) var currentID: UUID?
    /// The open conversation's turn loop (the SDK's).
    @Published private(set) var controller: ChatController?
    /// The chosen model can run (downloaded, or Apple's): otherwise the onboarding flow shows.
    @Published private(set) var modelReady = false
    @Published private(set) var modelID = AppSettings.model
    @Published var errorMessage: String?
    @Published var showSources = false
    /// Which picker picks tools, and why (Settings › Picking tools).
    @Published private(set) var pickerStatus = "Not chosen yet."
    @Published private(set) var activePicker: ActiveToolPicker = .keyword
    /// The user's folders the assistant may use, shared by every chat.
    @Published private(set) var workspaces: [SavedWorkspace] = []
    @Published var deciderDownload: DownloadProgress?
    /// The speed helper's download progress, and which helpers are on disk (Settings › Models).
    @Published var mtpDownload: DownloadProgress?
    @Published private(set) var mtpHeadsOnDisk: Set<String> = []
    /// Why a click was refused while a reply runs ("Wait for this reply…"), under the chat list until it ends.
    @Published var busyNote: String?
    /// "Test Selected Model" (ModelTest.swift): its sheet, the model it tests, and the run it shows.
    @Published var showModelTest = false
    @Published var modelTestTarget = AppSettings.model
    /// The open chat's model when it isn't on this Mac: the chat is read-only, and can continue in another model.
    @Published private(set) var missingModel: ModelID?
    /// "Continue with Another Model": the model the open chat is being carried to, while its summary is written.
    @Published private(set) var continuing: ModelID?
    /// What the summary for Continue with Another Model is doing ("reading a 19,025-token prompt, 8,192 read · 1:20").
    @Published private(set) var continuingProgress: String?
    /// Cancel on the continuing note: checked by the summary's watch.
    private var continueCancelled = false
    /// Settings' model when `settingsChanged` last looked: the open chat moves only when that setting changes.
    private var defaultSeen = AppSettings.model
    let modelTest = ModelTest()

    private var cancellables: Set<AnyCancellable> = []

    /// Development builds only: LOCALLMCHAT_DATA_DIR keeps smoke runs and experiments out of the
    /// real chat list. Release builds don't read it.
    static var dataDirectory: URL {
        let standard = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LocalLMChat")
        #if DEBUG
        return ProcessInfo.processInfo.environment["LOCALLMCHAT_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? standard
        #else
        return standard
        #endif
    }
    static var conversationsDirectory: URL { dataDirectory.appendingPathComponent("Conversations", isDirectory: true) }
    /// The security audit trail (AuditLog.swift): one JSON line per event the SDK reports.
    static var auditDirectory: URL { dataDirectory.appendingPathComponent("Audit", isDirectory: true) }

    static let instructions = """
        You are a helpful assistant in a chat app on the user's Mac. Answer directly when you can. \
        Use a tool only when the request needs it: the user's calendar, reminders, contacts, location, \
        files they attached, the weather, or a connected service. Files the user attached are in your \
        documents folder under the names shown after the message. When a tool shows the user an \
        interactive view, keep your reply short and don't repeat what the view shows.
        """

    init() {
        AppSettings.register()
        WorkspaceStore.migrateSharedFolder()
        workspaces = WorkspaceStore.saved
        // The prompt cache is on (3.0); the encrypted disk tier only when the user opts in. A
        // change applies from the next launch: the provider is set up once.
        // Development builds only: LOCALLMCHAT_MODEL_CACHE uses an existing model cache (such as
        // the Hugging Face one) instead of the app's own. Release builds don't read it.
        #if DEBUG
        let cacheDir = ProcessInfo.processInfo.environment["LOCALLMCHAT_MODEL_CACHE"].map { URL(fileURLWithPath: $0) }
        #else
        let cacheDir: URL? = nil
        #endif
        var promptCache: MLXPromptCache = AppSettings.diskCache ? .tiered(disk: AppSettings.quickResumeDisk) : .automatic
        #if DEBUG
        // Development builds only: LOCALLMCHAT_PROMPT_CACHE=off reads every prompt in full, to tell a prompt-cache
        // fault from the model's own behavior (a replay with it on and off).
        if ProcessInfo.processInfo.environment["LOCALLMCHAT_PROMPT_CACHE"] == "off" { promptCache = .off }
        // LOCALLMCHAT_PROMPT_CACHE_DIR=<folder>: quick resume on, in that folder, unencrypted, so a relaunch test keeps
        // out of the user's cache and Keychain key (the first message after a relaunch read the whole chat,
        // 2026-12-19).
        if let dir = ProcessInfo.processInfo.environment["LOCALLMCHAT_PROMPT_CACHE_DIR"] {
            promptCache = .tiered(disk: MLXPromptCacheDisk(directory: URL(fileURLWithPath: dir, isDirectory: true), sensitive: false))
        }
        #endif
        var limits = MLXPreflightLimits()
        // No cap on model calls in a turn: a turn that worked through a list of edits (16 reads, searches and edits)
        // reached the SDK's 16, failed, and was rolled out of what the model reads, its edits kept and the prompt
        // cache no longer matching ("The Broom", 2026-12-20). A model that loops is stopped by the loop check, or Stop.
        mlx = MLXModelProvider(
            cacheDirectory: cacheDir, residentModelLimit: 2, preflightLimits: limits,
            pinnedRevisions: Dictionary(uniqueKeysWithValues: OfferedModels.pinned.map { ($0.repo, $0.revision) }),
            maxModelCallsPerTurn: .max, promptCache: promptCache)
        // Paired once, downloaded or not: the model is text only until its vision part is there.
        for (base, part) in OfferedModels.visionParts { mlx.pairVisionPart(MLXVisionPartSpec(repoID: part.repo), with: base) }
        // Chat models are MLX only: Apple's on-device model isn't offered as a chat model (the user's call,
        // 2026-10-24). It still looks at images for a chat model that can't (ImagesPlugin's looker, which uses it
        // directly). Script runs keep it as a provider, for the evals that run on it (-model system).
        var providers: [any ModelProvider] = [mlx]
        lab = LocalLMLab(configuration: .init(
            providers: providers,
            mcp: MCPSettings(handlers: MCPClientHandlers(elicitation: elicitation).advertisingMCPApps())))
        manager = lab.mcp
        servers = MCPServerManagerObservable(core: lab.mcp)
        auditLog = AuditLog(audit: lab.audit, directory: Self.auditDirectory)
        // Plug-ins: each one's own "Before a tool runs" (lab.tools, below). MCP servers: their own,
        // in the server list. hostTools covers only tools the app passes itself (none, today).
        let confirming = ConfirmingToolAuthorizer(channel: toolConfirm, hostTools: .ask(atOrAbove: .mutate, by: .user))
        let inner: any ToolCallAuthorizer
        inner = confirming
        // Local servers: every call asks, and so does every start.
        authorizer = LocalServerAskingAuthorizer(base: inner, local: localServers)
        manager.localServerStartApproval = { await LocalServerStartPrompt.ask($0) }
        // Servers are connected only for the turns that need them, then closed when idle.
        manager.idleTimeout = .seconds(180)
        manager.driftPolicy = AppSettings.driftPolicy(for: manager.servers)
        try? lab.models.register(decision: OpenJevDecisionProvider(mlx: mlx))
        lab.models.route(decision: .tools, to: ModelID(scheme: "openjev", rest: deciderRepo)!)
        lab.models.route(.chat, to: modelID)
        // From here on nothing security-relevant happens without a line in the audit trail.
        auditLog.start()
    }

    // MARK: launch

    func start() async {
        restoreServers()
        lab.externalProgramsEnabled = AppSettings.externalPrograms
        loadCommands()
        refreshModelStatus()
        refreshMTPHeads()
        updateMTP(rebuild: false)
        updatePromptLookup(rebuild: false)
        if status == .ready {
            if let last = UserDefaults.standard.string(forKey: AppSettings.lastConversationKey).flatMap(UUID.init),
               library.meta(last) != nil {
                open(last)
            } else if let first = library.conversations.first {
                open(first.id)
            }
            Task { await choosePicker() }
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.settingsChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.save()
                    // Local servers run until the app quits; nothing is left running after it.
                    self?.manager.stopLocalServers()
                }
            }
            .store(in: &cancellables)
        // Script mode (Smoke.swift) exists only in development builds.
    }

    func refreshModelStatus() {
        if case .available = lab.models.availability(for: modelID) {
            modelReady = true
        } else if status != .responding {
            modelReady = false
        }
    }

    /// The open chat's state, for views and smoke runs: a model to download, ready, or answering.
    var status: Status {
        guard modelReady else { return .needsModel }
        return controller?.status == .responding ? .responding : .ready
    }

    var session: LocalLMLabSession? { controller?.session }
    var cards: [ChatCard] { controller?.cards ?? [] }
    var editingLastMessage: String? {
        get { controller?.editingLastMessage }
        set { controller?.editingLastMessage = newValue }
    }
    var canRegenerate: Bool { controller?.canRegenerate ?? false }

    /// First launch: the onboarding flow downloaded the model.
    func modelInstalled() {
        refreshModelStatus()
        if status == .ready {
            if currentID == nil, let first = library.conversations.first { open(first.id) }
            Task { await choosePicker() }
        }
    }

    /// First launch: the chosen chat model is downloaded (and the decider, when it picks tools); use that chat model.
    func useDownloadedModel(_ model: ModelID) {
        UserDefaults.standard.set(model.description, forKey: AppSettings.modelKey)
        settingsChanged()
        modelInstalled()
    }


    /// The effort the open session was built with (`chatEffort`), to rebuild it when Settings change it.
    private var sessionEffort: Effort?? = .none
    /// The thinking cap the open session was built with (`chatThinkingBudget`), likewise.
    private var sessionThinkingBudget: Int?? = .none

    private func settingsChanged() {
        manager.driftPolicy = AppSettings.driftPolicy(for: manager.servers)
        lab.externalProgramsEnabled = AppSettings.externalPrograms
        session?.asksBeforeSendingReadContent = AppSettings.asksBeforeSendingReadContent   // the open chat's, from its next call
        for id in AppSettings.allPluginIDs {
            lab.tools.setEnabled(AppSettings.pluginEnabled(id), plugin: id)
            lab.tools.setToolApproval(AppSettings.pluginApproval(id), plugin: id)
        }
        applyPluginExclusions()
        // The thinking switch is set when a session is built: rebuild the open chat's, keeping it.
        if chatEffort != sessionEffort || chatThinkingBudget != sessionThinkingBudget, status == .ready { controller?.rebuildSession() }
        updateMTP(rebuild: true)
        updatePromptLookup(rebuild: true)
        // Settings' model is the one new chats start with. A chat keeps its model for all its replies (moving one to
        // another model is "Continue with Another Model"), so the choice moves the open chat only while it has no
        // messages — and the app's model when no chat is open (first launch).
        //
        // Only a change of that setting moves anything. This runs on every UserDefaults write, and comparing Settings'
        // model with the open chat's moved a chat whenever they differed: opening a continued chat saves "last chat",
        // and it was moved to Settings' model (2026-11-25).
        let chosen = AppSettings.model
        guard chosen != defaultSeen else { return }
        defaultSeen = chosen
        guard chosen != modelID, status != .responding, continuing == nil else { return }
        if let id = currentID {
            guard isEmptyChat, isUsable(chosen) else { return }
            library.update(id, touch: false) { $0.model = chosen.description }
            missingModel = nil
            activate(chosen)
            // The empty chat's session was built for the model being left.
            if status == .ready { controller?.rebuildSession(cacheIsCold: true) }
        } else {
            activate(chosen)
        }
    }

    /// Makes `chosen` the model replies come from: the open chat's. Unloads the model being left, first: on a 24 GB
    /// Mac two chat models don't fit together. The open chat's session must be built (or rebuilt) after this.
    private func activate(_ chosen: ModelID) {
        guard chosen != modelID, status != .responding else { return }
        // Unload the chat model being left. The provider keeps two models loaded so the decider fits beside the chat
        // model, but with Apple's picker (or no decider loaded) the second slot kept the old chat model instead: LFM2.5
        // 24B stayed loaded beside Gemma 4 12B on a 24 GB Mac and every prompt was refused for memory (2026-11-24).
        let previous = modelID
        if previous.scheme == "mlx", previous.rest != deciderRepo {
            // Recorded at once: it's unloaded before the next model's weights start loading, however the tasks run.
            mlx.unloadBeforeNextLoad(previous)
        }
        modelID = chosen
        lab.models.route(.chat, to: chosen)
        // Whether Apple's on-device model looks at images depends on whether this one sees them.
        if let id = currentID { configurePlugins(for: id) }
        refreshModelStatus()
        activePicker = .keyword
        pickerStatus = "Not chosen yet."
        updateMTP(rebuild: false)
        updatePromptLookup(rebuild: false)
        if status == .ready { Task { await choosePicker() } }
    }

    /// Whether a model can answer now: downloaded (or Apple's, available).
    func isUsable(_ id: ModelID) -> Bool {
        if case .available = lab.models.availability(for: id) { return true }
        return false
    }

    /// The model a chat's replies come from: its own, or (a chat saved before chats had their own) the default.
    func model(of id: UUID) -> ModelID {
        library.meta(id)?.model.flatMap { ModelID($0) } ?? AppSettings.model
    }

    /// The open chat's model as the menus name it: its own, even when it isn't on this Mac.
    var chatModelShown: ModelID { missingModel ?? modelID }

    /// The open chat has no messages yet: its model can still be chosen. A continuation isn't: it has no messages of its
    /// own, but it was made for the model chosen in Continue with Another Model. Counted as empty, it was moved back to
    /// Settings' model by the next settings change (opening it saves "last chat" in UserDefaults): continued in
    /// Qwen3.8 27B, it said Gemma 4 12B (2026-11-25).
    var isEmptyChat: Bool {
        guard let id = currentID, library.meta(id)?.continuation == nil else { return false }
        return (session?.hostTranscript.entries.isEmpty ?? true) && status != .responding
    }

    /// Opens the model test's sheet for `model`.
    func openModelTest(for model: ModelID) {
        modelTestTarget = model
        showModelTest = true
    }

    /// Chooses the open, empty chat's model (the model label's menu), for this chat only. What new chats start with is
    /// Settings › Models' choice: a coding model chosen for one chat used to become every later chat's (2026-11-26).
    func chooseModelForThisChat(_ id: ModelID) {
        guard let current = currentID, isEmptyChat, isUsable(id), id != modelID, continuing == nil else { return }
        library.update(current, touch: false) { $0.model = id.description }
        missingModel = nil
        activate(id)
        // The empty chat's session was built for the model being left.
        if status == .ready { controller?.rebuildSession(cacheIsCold: true) }
    }

    /// "Continue with Another Model": a new chat on `target` that starts from a summary of the open one, then
    /// opened. The summary is written by `target`, which is loaded first (the new chat needs it anyway): a small
    /// model leaving for a larger one wrote lines that never happened (Qwen3-4B, 2026-11-24). When it can't write
    /// one in time, the summary is put together from the chat's messages. The open chat stays as it is.
    func continueChat(with target: ModelID) async {
        guard let id = currentID, let controller, status == .ready, continuing == nil else {
            return refuse("Wait for this reply, or stop it, to continue in another model.")
        }
        guard isUsable(target) else { errorMessage = "\(target.shortName) isn't on this Mac."; return }
        continuing = target
        continueCancelled = false
        continuingProgress = nil
        defer { continuing = nil; continuingProgress = nil }
        let transcript = controller.modelTranscript
        save()
        let previous = modelID
        // The stronger of the two writes the summary: a small model summarizing a larger one's chat wrote lines that
        // never happened (Qwen3-4B, 2026-11-24). The one being left is loaded already, so when it writes, nothing is
        // swapped until the summary is done (and a Cancel costs no load). Sizes unknown, or the chat's model not on
        // this Mac: the target writes, as before.
        let writer = missingModel == nil ? (ChatHandoff.summarizer(leaving: previous, for: target) ?? target) : target
        if writer == target { activate(target) }
        // Watched by what the model does (loading, reading the chat, thinking, writing), with no time limit: 180 s cut
        // off Qwen3.8 27B while it worked (2026-11-25).
        let outcome = await ChatHandoff.summary(
            of: transcript ?? Transcript(entries: []), lab: lab, route: .chat,
            watch: GenerationWatch(activity: { Self.mlxActivity() }),
            isCancelled: { [unowned self] in continueCancelled },
            progress: { [unowned self] p in continuingProgress = Self.describe(p) })
        if outcome.cancelled {
            await MLXModelProvider.stopGenerating()
            if writer == target {
                activate(previous)   // back to the chat being left; nothing was made
                controller.rebuildSession()
            }
            return
        }
        // Stopped (stuck or looping) or failed: the generation may still be running on the GPU. Stopped before the
        // swap, so the model being left isn't still writing while the next one loads.
        if outcome.text == nil, outcome.problem != nil { await MLXModelProvider.stopGenerating() }
        if writer != target { activate(target) }
        let summary: ChatHandoff.Summary
        if let text = outcome.text {
            summary = .init(text: text, source: .model, by: writer.description)
        } else {
            summary = .init(text: transcript.flatMap(ChatHandoff.excerpt), source: .excerpt, problem: outcome.problem)
        }
        let seed = ChatHandoff.seed(instructions: chatSetup().newChatInstructions, summary: summary.text)
        let made = library.createContinuation(of: id, model: target.description, summary: summary, seed: seed)
        open(made.id)
    }

    /// Cancel on the continuing note: the summary stops, and the chat stays where it is.
    func cancelContinue() { continueCancelled = true }

    /// What the local models are doing besides writing, for a summary's watch: loading, reading a prompt. A prefill
    /// that doesn't report tokens read gets time for its whole prompt (30 tokens a second, slower than any model here).
    nonisolated static func mlxActivity() -> GenerationActivity? {
        guard let text = MLXActivityMonitor.now else { return nil }
        let unreported = MLXPrefillMonitor.active.filter { $0.readTokens == 0 }.map(\.promptTokens).max()
        return GenerationActivity(text: text, patience: unreported.map { .seconds(max(60, $0 / 30)) })
    }

    static func describe(_ progress: ChatHandoff.Progress) -> String {
        let seconds = Int(progress.elapsed.components.seconds)
        let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
        let doing = progress.answer > 0 ? "writing the summary (\(progress.answer) characters)"
            : progress.reasoning > 0 ? "thinking (\(progress.reasoning) characters)"
            : progress.activity ?? "starting"
        return "\(doing) · \(time)"
    }

    /// Models a chat can use: the recommended ones on this Mac, then the others installed, without the helpers
    /// (speed-helper heads, drafters, the decider). Settings and the model label's menu list the same.
    var chatModels: [ModelID] {
        let registry = lab.models
        let recommended = OfferedModels.recommended().map(\.id).filter(isUsable)
        let installed = registry.installedModels.compactMap { ModelID(scheme: "mlx", rest: $0.repoID) }
        var seen = Set(recommended)
        let others = (registry.knownModels + installed).filter { id in
            guard seen.insert(id).inserted, isUsable(id) else { return false }
            return id.scheme != "mlx" || !OfferedModels.isHelper(id.rest)
        }
        .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return recommended + others
    }

    // MARK: the speed helper (MTP)

    /// The head paired with the chat model now, if any.
    private var pairedMTPHead: String?

    /// The chat model's speed helper, if it has one (`OfferedModels.mtpHeads`).
    var mtpHead: OfferedModel? { OfferedModels.mtpHead(for: modelID) }
    var mtpHeadDownloaded: Bool { mtpHead.map { mtpHeadsOnDisk.contains($0.repo) } ?? false }

    /// A model, speed helper or vision part finished downloading from Settings: pair the chat model's helper if it was
    /// waiting for it, and send it pictures if it now sees them.
    func modelsChanged() {
        refreshMTPHeads()
        updateMTP(rebuild: true)
        updateImages()
    }

    /// Whether the open session was built to send its model pictures.
    private var sessionSendsImages: Bool?

    /// Rebuilds the open chat's session, keeping the chat, when its model has started to see images since it was built:
    /// its vision part was downloaded. While a reply is running it's left to the next message (`send`).
    private func updateImages() {
        guard status == .ready, let id = currentID, let built = sessionSendsImages, built != sendsImages(to: modelID) else { return }
        configurePlugins(for: id)
        controller?.rebuildSession(cacheIsCold: true)
    }

    // MARK: prompt lookup (on for every model that supports it; a switch in developer mode)

    /// The repo prompt lookup is on for now, if any.
    private var promptLookupRepo: String?

    /// Whether the chat model can use prompt lookup (Qwen3.8; Gemma 4 E4B, 26B-A4B and 31B).
    var supportsPromptLookup: Bool { OfferedModels.supportsPromptLookup(modelID) }

    /// Turns prompt lookup on for the chat model when it supports it (unless developer mode turned it off), off
    /// otherwise. A
    /// change applies from the next session; `rebuild` builds the open chat's now, keeping it.
    private func updatePromptLookup(rebuild: Bool) {
        let repo = AppSettings.promptLookup && supportsPromptLookup ? modelID.rest : nil
        guard repo != promptLookupRepo else { return }
        if let old = promptLookupRepo { mlx.setPromptLookup(nil, for: old) }
        if let repo { mlx.setPromptLookup(PromptLookupSpec(), for: repo) }
        promptLookupRepo = repo
        if rebuild, status == .ready { controller?.rebuildSession() }
    }

    /// Settings' caption under the prompt lookup switch.
    var promptLookupCaption: String {
        var text = "On for everyone outside developer mode. Speeds up replies that repeat text from the chat, such as proofreading a pasted document or editing pasted code: 1.6–3.2× faster in tests. It's only used when your message (with anything a tool read) is long, about 1,500 characters or more; other replies are unchanged. Applies from your next message."
        if mtpHead != nil, AppSettings.mtp, mtpHeadDownloaded { text += " While the speed helper is on, it's used instead." }
        return text
    }

    private func refreshMTPHeads() {
        let onDisk = Set(mlx.installed.map(\.repoID))
        mtpHeadsOnDisk = Set(OfferedModels.mtpHeads.values.map(\.repo)).intersection(onDisk)
    }

    /// Pairs the chat model with its speed helper when the user turned it on and it's downloaded, and unpairs it
    /// otherwise. A change applies from the next session; `rebuild` builds the open chat's now, keeping it.
    private func updateMTP(rebuild: Bool) {
        let head = AppSettings.mtp && mtpHeadDownloaded ? mtpHead?.repo : nil
        guard head != pairedMTPHead else { return }
        for base in OfferedModels.mtpHeads.keys where base != modelID.rest || head == nil { mlx.pairMTPHead(nil, with: base) }
        if let head { mlx.pairMTPHead(MTPDraftSpec(headRepoID: head), with: modelID.rest) }
        pairedMTPHead = head
        if rebuild, status == .ready { controller?.rebuildSession() }
    }

    /// What the head did on the latest model call: "MTP", "MTP not used: <reason>", or nil when none was paired.
    var mtpLastCall: String? { MLXModelProvider.lastMTPReport }

    /// Settings' "Last reply" line: whether the head drafted, with the call's speed and accepted share when known.
    var mtpLastReply: String? {
        guard let report = mtpLastCall else { return nil }
        var parts = [report == "MTP" ? "used the speed helper" : report]
        if let speed = MLXModelProvider.lastCallSpeed {
            parts.append("\(Int(speed.tokensPerSecond.rounded())) tokens/s")
            if let share = speed.acceptedShare { parts.append("\(Int((share * 100).rounded()))% of guesses kept") }
        }
        return parts.joined(separator: ", ")
    }

    /// The chat model's name as offered, or its id.
    private var modelName: String { OfferedModels.all.first { $0.id == modelID }?.name ?? modelID.description }

    /// Settings' caption under the speed-helper switch: what it does, the gain measured for this model, the download.
    var mtpCaption: String? {
        guard let head = mtpHead else { return nil }
        let download = OfferedModels.isBuiltIn(head) ? "It comes with the model: nothing more to download." : "It needs a \(head.size) download."
        return "A small extra part guesses \(modelName)'s next few words and the model checks them. The model still decides every word. \(head.speedNote ?? "") \(download) Applies from your next message."
    }

    /// Why a model that has a head on Hugging Face isn't offered one: Gemma 4 26B-A4B's didn't make it faster. A
    /// mixture-of-experts model checks a block of guesses slowly (about 1.8 plain steps), so its head won only on code.
    var mtpWithheld: String? {
        modelID == OfferedModels.gemma4_26B_A4B.id ? "No speed helper for Gemma 4 26B-A4B: in tests it didn't make this model faster." : nil
    }

    /// What Settings › Models says about the speed helper.
    var mtpStatus: String {
        guard let head = mtpHead else { return mtpWithheld ?? "No speed helper for \(modelName)." }
        if !AppSettings.mtp { return "Off." }
        if !mtpHeadDownloaded { return "On, but not used until it's downloaded (\(head.size))." }
        return "On: \(head.name) drafts the next words."
    }

    func downloadMTPHead() async {
        guard let head = mtpHead else { return }
        mtpDownload = DownloadProgress(bytesReceived: 0, totalBytes: 0, fraction: 0)
        do {
            for try await event in mlx.download(head.repo) {
                if case .progress(let received, let total, let fraction) = event {
                    mtpDownload = DownloadProgress(bytesReceived: received, totalBytes: total, fraction: fraction)
                }
            }
        } catch {
            errorMessage = "The speed helper download failed: \(error.localizedDescription)"
        }
        mtpDownload = nil
        refreshMTPHeads()
        updateMTP(rebuild: true)
    }

    // MARK: the decider

    private var deciderID: ModelID { ModelID(scheme: "openjev", rest: deciderRepo)! }

    var deciderDownloaded: Bool {
        if case .available = lab.models.availability(for: ModelID(scheme: "mlx", rest: deciderRepo)!) { true } else { false }
    }

    /// Whether Apple's on-device model can pick tools on this Mac (Apple Intelligence on, a supported Mac and region).
    var applePickerAvailable: Bool { SystemLanguageModel.default.availability == .available }

    /// Settles which picker picks tools (`ToolPickerChoice`): the decider when it's downloaded and fits beside the
    /// chat model, Apple's on-device model, or keywords. Automatic and the decider try the decider first, Apple's
    /// model asks for it first; whichever can't run says why in Settings.
    func choosePicker() async {
        let order: [ActiveToolPicker] = AppSettings.toolPicker == .apple ? [.apple, .decider] : [.decider, .apple]
        var whyNot: [String] = []
        for picker in order {
            switch picker {
            case .decider:
                if let why = await pairDecider() {
                    // Asked for by name and downloaded: used anyway, loaded when it picks (the chat model may be
                    // swapped out to make room, so replies are slower). For testing it on a smaller Mac.
                    if AppSettings.toolPicker == .decider, deciderDownloaded {
                        return use(.decider, "Qwen3-4B picks tools, as chosen, but \(why): replies may be slower while the models take turns in memory.")
                    }
                    whyNot.append(why)
                } else {
                    return use(.decider, "Qwen3-4B picks tools" + (modelID.scheme == "mlx"
                        ? ", paired with the chat model." : ", beside Apple's on-device model.") + Self.because(whyNot))
                }
            case .apple:
                if applePickerAvailable { return use(.apple, "Apple's on-device model picks tools." + Self.because(whyNot)) }
                whyNot.append("Apple Intelligence isn't available on this Mac")
            case .keyword: break
            }
        }
        use(.keyword, "Tools are picked by keyword." + Self.because(whyNot))
    }

    /// Nil when the decider is paired with the chat model; otherwise why it can't pick.
    private func pairDecider() async -> String? {
        guard deciderDownloaded else { return "the decider (Qwen3-4B) isn't downloaded" }
        // Apple's chat model doesn't share MLX memory; the decider can still run beside it.
        guard modelID.scheme == "mlx" else { return nil }
        do {
            _ = try await lab.models.pair(decision: .tools, generator: .chat)
            return nil
        } catch {
            return "the decider doesn't fit beside \(modelName) in this Mac's \(OfferedModels.memoryGB) GB"
        }
    }

    private static func because(_ reasons: [String]) -> String {
        guard let first = reasons.first else { return "" }
        let text = reasons.joined(separator: ", and ")
        return " (\(first.prefix(1).uppercased() + text.dropFirst()).)"
    }

    private func use(_ picker: ActiveToolPicker, _ status: String) {
        activePicker = picker
        pickerStatus = status
    }

    func downloadDecider() async {
        deciderDownload = DownloadProgress(bytesReceived: 0, totalBytes: 0, fraction: 0)
        do {
            for try await event in mlx.download(deciderRepo) {
                if case .progress(let received, let total, let fraction) = event {
                    deciderDownload = DownloadProgress(bytesReceived: received, totalBytes: total, fraction: fraction)
                }
            }
        } catch {
            errorMessage = "The decider download failed: \(error.localizedDescription)"
        }
        deciderDownload = nil
        await choosePicker()
    }

    /// Dynamic tools with the current matcher and budget.
    func currentDynamicTools() -> DynamicTools {
        let tools = standardDynamicTools()
        return tools
    }

    /// Chats that ran a turn in this process: their prompts may still be in the MLX cache. Release
    /// builds use it too (the cold-cache signal: a guessed tool that's never used is dropped only when that costs
    /// no extra read of the chat, as when the cache is cold).
    private var warmChats: Set<UUID> = []


    func matcher() -> any ToolMatcher {
        switch activePicker {
        case .decider: DecisionToolMatcher(lab: lab, route: .tools)
        case .apple: SystemToolMatcher()
        case .keyword: KeywordToolMatcher()
        }
    }

    /// The tools for each turn from the picker in use. Apple's picker runs as ChatAgain's does (6 tools, no history
    /// check): the setup the 2026-11-05 grand run measured (1 plug-in left out in 255 messages).
    private func standardDynamicTools() -> DynamicTools {
        activePicker == .apple
            ? DynamicTools.matching(SystemToolMatcher(), options: ToolMatchingOptions(maxTools: 6, additionThreshold: nil))
            : ChatSetup.dynamicTools(matcher: matcher(), maxTools: AppSettings.maxTools)
    }

    // MARK: conversations

    func newConversation(model: ModelID? = nil) {
        guard status != .responding else { return refuse("Wait for this reply, or stop it, to start a new chat.") }
        save()
        let meta = library.create()
        // New chats start with Settings' model (the last one chosen), or the one asked for (a model test's).
        library.update(meta.id, touch: false) { $0.model = (model ?? AppSettings.model).description }
        // A new chat starts in the default workspace (Settings), as a terminal starts in its folder.
        library.update(meta.id, touch: false) { $0.extra = ($0.extra ?? [:]).merging([Self.workspaceKey: WorkspaceStore.defaultID ?? ""]) { $1 } }
        open(meta.id)
    }

    func open(_ id: UUID) {
        // The open chat: nothing to do. Opening it again mid-reply built a second session from disk beside the
        // running turn, and that stale session's next save overwrote the model's history (2026-11-06).
        guard id != currentID else { return }
        guard status != .responding else { return refuse("Wait for this reply, or stop it, to switch chats.") }
        reload(id)
    }

    /// Saves the open chat and opens `id` from disk in a new session. Also the script runs' `!reopen`.
    func reload(_ id: UUID) {
        save()
        Task { await pool.releaseAll() }
        // "Use in This Chat" was for the chat being left.
        changedInstructionsNote.set(nil)
        replaceInstructionsOnRebuild = false
        currentID = id
        UserDefaults.standard.set(id.uuidString, forKey: AppSettings.lastConversationKey)
        // The chat's own model. A chat saved before chats had one keeps the model it's been using (the default now),
        // so a later change of the default can't move it. One that isn't on this Mac opens read-only.
        if library.meta(id)?.model == nil { library.update(id, touch: false) { $0.model = AppSettings.model.description } }
        let wanted = model(of: id)
        if isUsable(wanted) {
            missingModel = nil
            activate(wanted)
        } else {
            missingModel = wanted
        }
        configurePlugins(for: id)
        // Not run in this process and no disk tier: nothing of it is cached, so the next turn reads
        // it all anyway, and a stale guessed tool can go for free.
        controller = ChatController(lab: lab, store: library, conversation: id, configuration: configuration(for: id),
                                    openSession: status != .needsModel,
                                    cacheIsCold: !AppSettings.diskCache && !warmChats.contains(id))
    }

    /// Where the open chat's model compacts (`ChatConfiguration.compactionPolicy`): nil for the fixed rule.
    private func compactionPolicy() -> CompactionPolicy? {
        // Where each model needs it: its start point, or sooner when this Mac's window share or memory says
        // so; a model with no start point compacts at `compactsAbove`. Old tool results are then kept whole.
        var byModel = AppSettings.compactsByModel
        var startPoints = CompactionPolicy.measured
        #if DEBUG
        // Development builds only: LOCALLMCHAT_COMPACTION_POLICY=on|off|candidates, for the runs that test each start
        // point against the fixed 32,000 on the same chats; candidates adds the start points not yet through that test,
        // and a shipped model's new candidate (Gemma 4 12B's 88K over its 48K) takes its place, since that's what the
        // run tests.
        if let policy = ProcessInfo.processInfo.environment["LOCALLMCHAT_COMPACTION_POLICY"] {
            byModel = policy != "off"
            if policy == "candidates" { startPoints.merge(CompactionPolicy.candidates) { _, candidate in candidate } }
        }
        #endif
        // The user's own point for a model (Settings › Models › Long chats) over its tested one, and with the switch off.
        startPoints = AppSettings.startPoints(byModel: byModel, tested: startPoints)
        guard byModel || startPoints[modelID.rawValue] != nil else { return nil }
        let mlx = mlx
        return CompactionPolicy(startPoints: startPoints, memoryLimit: { mlx.promptCapacity(for: $0)?.maxTokens })
    }

    /// Settings › Models › Long chats, or General's switch, changed: the open chat takes it now, not when it's next
    /// opened, and compacts at once when it's past the new point and idle (`ChatController.compactIfNeeded`); during
    /// a reply, after it. A point set on 2026-12-21 waited for a reopen, and a chat at 210K never compacted.
    func compactionSettingsChanged() {
        controller?.configuration.compactionPolicy = compactionPolicy()
        controller?.compactIfNeeded()
    }

    /// Settings › General › "Let the model search long chats" changed: the open chat takes it from its next message.
    func searchSettingChanged() { controller?.setMemory(Self.chatMemory) }

    /// A summarized chat's model can search the chat (`searchChat`), by the setting. In a debug build LOCALLMCHAT_MEMORY=1
    /// or 0 decides for a test run instead.
    private static var chatMemory: ChatMemoryOptions? {
        #if DEBUG
        if let set = ProcessInfo.processInfo.environment["LOCALLMCHAT_MEMORY"] { return set == "1" ? ChatMemoryOptions() : nil }
        #endif
        return AppSettings.searchesLongChats ? ChatMemoryOptions() : nil
    }

    /// The open chat's turn loop, as this app sets it up.
    private func configuration(for id: UUID) -> ChatConfiguration {
        var configuration = ChatConfiguration.standard(
            lab: lab, setup: { [unowned self] in self.chatSetup() },
            dynamicTools: { [unowned self] in self.currentDynamicTools() },
            reportError: { [weak self] message in self?.errorMessage = message })
        // "Use in This Chat": the open chat's session is rebuilt with its instructions replaced.
        configuration.makeSession = { [unowned self] saved in
            let setup = self.chatSetup()
            var memory = saved
            if self.replaceInstructionsOnRebuild, let transcript = memory {
                memory = Self.replacingInstructions(in: transcript, with: setup.newChatInstructions)
                self.replaceInstructionsOnRebuild = false
            }
            return try setup.makeSession(lab: self.lab, restoring: memory, dynamicTools: self.currentDynamicTools())
        }
        configuration.isWorkspaceSaved = { [weak self] path in self?.workspaces.contains { $0.path == path } ?? false }
        // A saved folder named in a chat with none becomes its workspace; a chat with one keeps it. Before, it got no card
        // (already saved) and wasn't taken as the workspace either, so the model couldn't reach the folder.
        configuration.useSavedWorkspace = { [weak self] path in
            guard let self, self.currentWorkspaceID == nil, let entry = self.workspaces.first(where: { $0.path == path }) else { return nil }
            self.setWorkspace(entry.id)
            return self.currentWorkspaceID == entry.id ? entry.id : nil
        }
        // A command of the user's to register: the add-command card, prefilled.
        configuration.interceptMessage = { text in
            AddCommandIntent.detect(text).map { .custom(id: AddCommandIntent.cardID, payload: ["commandLine": $0.commandLine, "name": $0.name]) }
        }
        configuration.saveModelTranscript = { AppSettings.remember }
        // A long chat becomes a summary sooner for a local model, which answers less and less as it grows
        // (Qwen3.8-27B stopped in 6 of 14 turns past 100,000 tokens, none under 20,000; 2026-11-04).
        configuration.compactsAbove = modelID.scheme == "mlx" ? 32_000 : 100_000
        #if DEBUG
        // Development builds only: LOCALLMCHAT_COMPACTS_ABOVE=<tokens> moves the threshold, to time a compaction;
        // "off" never compacts, to measure a model past it.
        if let above = ProcessInfo.processInfo.environment["LOCALLMCHAT_COMPACTS_ABOVE"] {
            configuration.compactsAbove = above == "off" ? nil : Int(above) ?? configuration.compactsAbove
        }
        #endif
        configuration.compactionPolicy = compactionPolicy()
        configuration.memory = Self.chatMemory
        configuration.isRejectedToolCall = { isRejectedToolCall($0) }
        // Developer mode: what the parser refused, and the model's raw text (it can hold the call's
        // argument values, so it's shown only when asked for, never logged). Also during a model test, whose
        // prompts are the app's own, so Save Diagnostics can carry it.
        configuration.rejectedToolCallDetail = { error, session in
            guard AppSettings.developer || ModelTestDiagnostics.capturing, let d = rejectedToolCallDiagnostics(in: error) else { return nil }
            var text = "Rejected: \(d.reason) · \(d.format) · tool \(d.toolName ?? d.apparentToolName ?? "–")"
            if let name = d.apparentToolName, !session.offeredTools.contains(where: { $0.name == name }) {
                text += "\nThe model called \(name), which wasn't offered this turn."
            }
            if let detail = d.detail { text += "\n\(detail)" }
            return text + "\nRaw output (\(d.rawTextByteCount) bytes):\n\(d.rawTextPreview.prefix(1200))"
        }
        // Developer mode: what ended a turn that was cancelled without Stop (2026-11-04, cause not yet known).
        configuration.turnCancelled = { error, taskCancelled in
            guard AppSettings.developer else { return nil }
            let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
                .prefix(4).map { "\($0.domain) \($0.code)" }.joined(separator: " ← ")
            return "Cancelled: \(String(reflecting: type(of: error))) · \(chain) · turn task cancelled: \(taskCancelled ? "yes" : "no")"
        }
        configuration.restoredTokens = { MLXModelProvider.promptCacheStats.restoredTokens }
        configuration.turnStarted = { [weak self] in self?.warmChats.insert(id) }
        configuration.sessionReplaced = { [weak self] in Task { await self?.pool.releaseAll() } }
        return configuration
    }

    func delete(_ id: UUID) {
        guard id != currentID || status != .responding else { return refuse("Wait for this reply, or stop it, to delete this chat.") }
        library.delete(id)
        if id == currentID {
            currentID = nil
            controller = nil
            if let next = library.conversations.first { open(next.id) }
        }
    }

    /// Quick resume's data (the prompt cache's disk tier, with its Keychain key) and what the cache
    /// holds in memory. The disk folder is cleared whether or not this launch uses it: switching
    /// Quick resume on or off only takes effect at the next launch, and data from an earlier one
    /// must still go. Deleting a large folder takes a moment, so it runs off the main thread.
    func clearQuickResume() async {
        MLXModelProvider.clearPromptCache()
        await Task.detached { MLXPromptCacheDisk().clear() }.value
    }

    /// Settings → Clear All: every transcript, the prompt cache (memory and disk), and the tool
    /// sources with their Keychain tokens.
    func clearAll() {
        guard status != .responding else { return }
        library.deleteAll()
        Task { await clearQuickResume() }
        for id in manager.servers.keys { manager.removeServer(id) }
        if !WorkspaceStore.isScript {
            UserDefaults.standard.removeObject(forKey: savedServersKey)
            UserDefaults.standard.removeObject(forKey: savedServersV1Key)
        }
        currentID = nil
        controller = nil
    }

    /// Where a chat's workspace is kept: `ConversationMeta.extra`, an id, or "" for none (only the
    /// chat's own folder).
    static let workspaceKey = "workspace"

    /// The chat's one workspace, or nil for none. A chat saved before this has no
    /// entry and gets the default workspace, kept from then on; one whose workspace was removed has none.
    func workspaceID(for id: UUID) -> String? {
        guard let stored = library.meta(id)?.extra?[Self.workspaceKey] else {
            let assigned = WorkspaceStore.defaultID
            library.update(id, touch: false) { $0.extra = ($0.extra ?? [:]).merging([Self.workspaceKey: assigned ?? ""]) { $1 } }
            return assigned
        }
        return stored.isEmpty || !workspaces.contains(where: { $0.id == stored }) ? nil : stored
    }

    var currentWorkspaceID: String? { currentID.flatMap(workspaceID(for:)) }

    /// The folder button: this chat's workspace from the next message. Its tools' descriptions change,
    /// so that turn re-reads the conversation (fine for a deliberate switch).
    func setWorkspace(_ workspace: String?) {
        guard let id = currentID, status != .responding else { return }
        // Before the change, as SwiftUI expects: sent after it (and after the plug-ins were set up) the toolbar went on
        // reading "No workspace" for a second or more after a pick.
        objectWillChange.send()
        library.update(id, touch: false) { $0.extra = ($0.extra ?? [:]).merging([Self.workspaceKey: workspace ?? ""]) { $1 } }
        configurePlugins(for: id)
    }

    /// Where a chat on `model` sends attached images: to the model itself when it sees them. Apple's
    /// on-device model as the chat model (script runs only) keeps reading them with readImageText: it's then two models,
    /// one for chat and one for images (decided 2026-10-24).
    private func imageHandling(for model: ModelID) -> ChatImageHandling {
        if let set = AppSettings.imagesToModel { return set ? .toModel : .readText }
        return model.scheme == ModelID.system.scheme ? .readText : .automatic
    }

    /// Whether images attached to a chat on `model` go to it as pictures.
    func sendsImages(to model: ModelID) -> Bool {
        var setup = ChatSetup(route: .chat, instructions: "")
        setup.images = imageHandling(for: model)
        return setup.sendsImages(to: model, models: lab.models)
    }

    /// The Documents and Tables plug-ins read and write the open conversation's files; with the Files
    /// and Images plug-ins they see only the chat's own workspace.
    private func configurePlugins(for id: UUID) {
        let plugins = makePlugins(files: filesFolder(for: id), workspace: workspaceID(for: id),
                                  modelSees: sendsImages(to: modelID))
        for plugin in plugins {
            lab.tools.add(plugin, enabled: AppSettings.pluginEnabled(plugin.id))
        }
        // No workspaces: no Files plug-in (Documents and Tables still cover the chat's own folder).
        if !plugins.contains(where: { $0.id == "locallmlab.files" }) { lab.tools.remove("locallmlab.files") }
        applyPluginExclusions()
        applyCommands()
    }

    /// The tools unchecked under each plug-in in Settings.
    private func applyPluginExclusions() {
        for plugin in lab.tools.plugins {
            let excluded = AppSettings.pluginExcluded(plugin.id)
            for tool in plugin.makeTools() {
                lab.tools.setToolExcluded(excluded.contains(tool.name), plugin: plugin.id, tool: tool.name)
            }
        }
    }

    /// The chat's own folder, or the one folder all chats share (Settings › General › Files).
    /// The chat's own folder (scratch): attachments, saved pages and files the assistant creates.
    func filesFolder(for id: UUID) -> URL { library.files(id) }

    var filesFolder: URL? { currentID.map(filesFolder(for:)) }

    /// The workspaces changed (Settings, the toolbar, an Add workspace card): the Files plug-in follows
    /// from the next message.
    func workspacesChanged() {
        workspaces = WorkspaceStore.saved
        if let id = currentID { configurePlugins(for: id) }
        applyCommands()
    }

    /// Asks for a folder and adds it as a workspace (ask before changes unless told otherwise).
    @discardableResult
    func addWorkspace(startingAt start: URL? = nil, access: Workspace.Access = .askBeforeChanges) -> SavedWorkspace? {
        guard let url = WorkspaceStore.choose(startingAt: start), let entry = WorkspaceStore.add(url, access: access) else { return nil }
        workspacesChanged()
        return entry
    }

    /// The Add workspace card: the folder picker opens at the suggested folder (the user's pick is what
    /// grants access), the folder becomes this chat's workspace, as the folder menu's Add does, then the card is done.
    /// Added but not attached, the chat it was asked in couldn't read it: Inkling 2 Mini's reads failed twice there.
    func addWorkspace(from card: ChatCard, path: String, access: Workspace.Access) {
        guard let entry = addWorkspace(startingAt: URL(fileURLWithPath: path, isDirectory: true), access: access) else { return }
        setWorkspace(entry.id)
        // Then the message that raised the card, which waited above it: before, it had to be typed again.
        controller?.complete(card, notice: "Added \(entry.id) as this chat's workspace (\(entry.access.label)). Edit it in Settings › General › Files.",
                             resend: true)
    }

    func removeWorkspace(_ id: String) {
        WorkspaceStore.remove(id)
        workspacesChanged()
    }

    func updateWorkspace(_ id: String, _ change: (inout SavedWorkspace) -> Void) {
        WorkspaceStore.update(id, change)
        workspacesChanged()
    }

    /// The workspace reads and searches mean when none is named.
    var defaultWorkspaceID: String? { WorkspaceStore.defaultID }

    func setDefaultWorkspace(_ id: String?) {
        WorkspaceStore.setDefault(id)
        workspacesChanged()
    }

    /// Renames a workspace; returns why it couldn't, or nil.
    func renameWorkspace(_ id: String, to name: String) -> String? {
        let problem = WorkspaceStore.rename(id, to: name)
        if problem == nil { workspacesChanged() }
        return problem
    }

    func isAvailable(_ workspace: SavedWorkspace) -> Bool { WorkspaceStore.url(of: workspace) != nil }

    /// The open chat's workspace when the app can't open it (moved, or its permission lost): the chat has no
    /// workspace tools then, and says so above the message box.
    var unavailableWorkspace: SavedWorkspace? {
        guard let id = currentWorkspaceID, let entry = workspaces.first(where: { $0.id == id }), !isAvailable(entry) else { return nil }
        return entry
    }

    /// A workspace that can't be opened, picked again: the folder picker opens at it, and picking it renews
    /// the permission. It becomes the open chat's workspace (another folder picked is added and used instead).
    func chooseAgain(_ workspace: SavedWorkspace) {
        guard let entry = addWorkspace(startingAt: URL(fileURLWithPath: workspace.path, isDirectory: true), access: workspace.access) else { return }
        setWorkspace(entry.id)
    }

    /// The folder menu's Add: the new folder becomes this chat's workspace, and no other chat's.
    func addWorkspaceForThisChat() {
        guard let entry = addWorkspace() else { return }
        setWorkspace(entry.id)
    }

    func showWorkspaceInFinder(_ id: String) {
        guard let entry = workspaces.first(where: { $0.id == id }), let url = WorkspaceStore.url(of: entry) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Opens the open chat's files folder in Finder.
    func showFilesInFinder() {
        guard let folder = filesFolder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: sessions

    /// The open chat's session, set up the SDK's standard way; what's this app's own is
    /// its instructions, the thinking switch, the Images setting and, for the evals, the switches
    /// that turn a default off to compare.
    /// The effort a session for the chat model gets; nil (outer) when it isn't an MLX model and none is set.
    private var chatEffort: Effort?? {
        guard modelID.scheme == "mlx" else { return .none }
        if modelID == OfferedModels.inkling2Mini.id { return .some(AppSettings.inklingEffort.effort) }
        if QwenThinking.applies(to: modelID) { return .some(AppSettings.qwenThinking.effort) }
        if DoryThinking.applies(to: modelID) { return .some(AppSettings.doryThinking.effort) }
        // Muse Glimmer 1.5 takes a level: Meta's default, xhigh, with thinking on; `.off` is its `low` (the user, 2026-12-22).
        if OfferedModels.isGlimmer15(modelID) { return .some(AppSettings.thinking ? .xhigh : .off) }
        return .some(AppSettings.thinking ? .medium : .off)
    }

    /// The thinking cap for the chat model (`ThinkingCap`): MLX models that think now, nil for the rest.
    private var chatThinkingBudget: Int? {
        guard modelID.scheme == "mlx" else { return nil }
        let alwaysThinks = OfferedModels.alwaysThinks(modelID)
        let thinks = QwenThinking.applies(to: modelID) ? AppSettings.qwenThinking != .off
            : DoryThinking.applies(to: modelID) ? AppSettings.doryThinking != .off : AppSettings.thinking
        return alwaysThinks || thinks ? AppSettings.thinkingCap.tokens : nil
    }

    private func chatSetup() -> ChatSetup {
        var setup = ChatSetup(route: .chat, instructions: chatInstructions, authorizer: authorizer)
        // An MCP server the custom instructions name ("Use exa to search the web") is offered on every message, as in
        // ChatAgain: the picker reads only the message. The instructions as this session was built with them.
        let custom = AppSettings.customInstructions
        if !custom.isEmpty { setup.standingInstructions = { custom } }
        // Changed instructions ride on the next message too ("Use in This Chat"): a chat's own history outweighs its
        // instructions entry (ChatAgain: a chat in French stayed French, 2026-10-22). Read from the turn's task: a
        // note, never ChatModel itself.
        let changedInstructions = changedInstructionsNote
        setup.turnNotes = { [changedInstructions.take()].compactMap { $0 } }
        // Thinking is a real switch only on MLX models with a thinking toggle; other providers ignore it, so it's only
        // asked of MLX. Off: `.off`. On: an effort above `.off`, which Gemma 4 needs to think at all (its template thinks
        // only when asked); Qwen3 thinks by default and is unchanged by it.
        // Inkling 2 always thinks: its own "how much" setting instead (`InklingEffort`).
        setup.options.effort = chatEffort ?? nil
        sessionEffort = chatEffort
        setup.options.thinkingBudget = chatThinkingBudget
        sessionThinkingBudget = .some(chatThinkingBudget)
        // A reply that stops (nothing to show, a step announced and not taken, a loop) isn't run again quietly: each
        // quiet try started over and threw the thinking away, minutes a try, and the user watched the turn restart
        // (Inkling 2 Mini, "The Broom", 2026-12-19: three tries of about 9,000 characters' thinking each). The card says
        // so at once, with Continue and Retry.
        setup.retriesEmptyReply = false
        // A chat model that sees is sent the pictures; for one that doesn't, readImageText reads them, with
        // Apple's on-device model looking at photos (the Images setting) and text recognition keeping the exact words.
        setup.images = imageHandling(for: modelID)
        sessionSendsImages = sendsImages(to: modelID)
        setup.imagesLook = !sendsImages(to: modelID) && AppSettings.imageLooker && ImagesPlugin.onDeviceLooker() != nil
        setup.missingToolGuidance = AppSettings.missingToolGuidance
        setup.framesUntrustedContent = AppSettings.frameUntrustedContent
        setup.asksBeforeSendingReadContent = AppSettings.asksBeforeSendingReadContent
        // A compaction's summary runs no tools: it's stopped when nothing moves for a minute, loading and reading the
        // chat counting as movement, as Continue with Another Model's is. Otherwise a summarizer that went quiet held
        // the compaction, and the message sent after it, for good.
        setup.summaryWatch = GenerationWatch(activity: { Self.mlxActivity() })
        #if DEBUG
        // Development builds only: LOCALLMCHAT_TRIMS_OLD_RESULTS=off keeps every tool result whole, to see whether a model
        // fails for the chat's length or for what the trim took out. It was the trim: with results kept whole,
        // Qwen3.8 4-bit and Gemma 4 31B recalled all 23 facts to 107K, which the same models missed by 48K with it.
        if ProcessInfo.processInfo.environment["LOCALLMCHAT_TRIMS_OLD_RESULTS"] == "off" { setup.trimsOldResults = false }
        // LOCALLMCHAT_PROMISE_RETRY=off: a reply that ends on a promised step isn't run again, as before 2026-11-29, to
        // measure how often a model stops so. With it off, Qwen3.8 4-bit ended 40 turns on a promise at temperature
        // 0.6 and none at its own sampling.
        if ProcessInfo.processInfo.environment["LOCALLMCHAT_PROMISE_RETRY"] == "off" { EmptyReply.takesPromisedSteps = false }
        // LOCALLMCHAT_SUMMARY=context: a compaction's summary is asked for in the chat itself, so the model's reading of
        // the chat carries over (`ChatSetup.summarizesInContext`); default, a session of its own.
        if ProcessInfo.processInfo.environment["LOCALLMCHAT_SUMMARY"] == "context" { setup.summarizesInContext = true }
        #endif
        return setup
    }

    // MARK: custom instructions (Settings › General; as in ChatAgain)

    /// A new chat's instructions: this app's, then the user's custom instructions.
    private var chatInstructions: String {
        let custom = AppSettings.customInstructions
        guard !custom.isEmpty else { return Self.instructions }
        return Self.instructions + "\n\nThe user's custom instructions (follow them in every reply):\n" + custom
    }

    /// The next session built for the open chat gets the current instructions ("Use in This Chat").
    private var replaceInstructionsOnRebuild = false
    /// The changed custom instructions, said once with the open chat's next turn ("Use in This Chat").
    private let changedInstructionsNote = SendableText()

    /// Settings' "Use in This Chat": the open chat's session is rebuilt with the current instructions (custom ones
    /// included), keeping the conversation and the tools it was offered, and the next message carries them once as
    /// well, since the replies so far pull the other way. A new chat gets them anyway; this is for the chat under way.
    func useInstructionsInThisChat() -> Bool {
        guard status == .ready, let controller else { return false }
        // A chat reopened before the model was ready builds its session on the first turn; the flag waits for it.
        replaceInstructionsOnRebuild = true
        if controller.session != nil {
            controller.rebuildSession()
            replaceInstructionsOnRebuild = false
        }
        let custom = AppSettings.customInstructions
        changedInstructionsNote.set(custom.isEmpty
            ? "[The user has removed their custom instructions. From this message on, drop any earlier ones.]"
            : "[The user has changed their custom instructions. From this message on, follow these, even where earlier replies in this chat did otherwise:\n\(custom)\n]")
        return true
    }

    /// `transcript` with its instructions entry replaced by `text` (one added first when it has none).
    static func replacingInstructions(in transcript: Transcript, with text: String) -> Transcript {
        var entries = Array(transcript)
        let segments: [Transcript.Segment] = [.text(Transcript.TextSegment(content: text))]
        if let first = entries.first, case .instructions(let old) = first {
            entries[0] = .instructions(Transcript.Instructions(segments: segments, toolDefinitions: old.toolDefinitions))
        } else {
            entries.insert(.instructions(Transcript.Instructions(segments: segments, toolDefinitions: [])), at: 0)
        }
        return Transcript(entries: entries)
    }

    // MARK: turns and cards (the controller's; forwarded for the views and smoke runs)

    func send(_ text: String, attachments: [URL]) {
        guard status == .ready else { return }
        // A chat whose model isn't on this Mac is read-only: no other model answers in it.
        guard missingModel == nil else { return refuse("This chat's model isn't on this Mac. Continue it with another model.") }
        if currentID == nil { newConversation() }
        updateImages()   // the model's vision part may have arrived during the last reply
        controller?.send(text, attachments: attachments)
    }

    func run(_ prompt: String) { controller?.run(prompt) }
    func sendFromWidget(_ text: String, instance: String) { controller?.sendFromWidget(text, instance: instance) }
    func stop() { controller?.stop() }

    /// A refused click says why: a beep, and the note under the chat list.
    private func refuse(_ why: String) {
        NSSound.beep()
        busyNote = why
    }
    func regenerate() { controller?.regenerate() }
    func editLast() { controller?.editLast() }
    func dismiss(_ card: ChatCard) { controller?.dismiss(card) }
    func choose(_ option: SelectableTool, on card: ChatCard) { controller?.choose(option, on: card) }
    func checkServer(_ card: ChatCard) { controller?.checkServer(card) }
    func signIn(_ card: ChatCard) async { await controller?.signIn(card) }
    func allow(_ card: ChatCard) async { await controller?.allow(card) }
    func review(_ card: ChatCard, accept: Bool) { controller?.review(card, accept: accept) }
    func addSource(_ card: ChatCard, url: URL, name: String, authType: MCPAuthType, token: String?, trusted: Bool = false,
                   headers: [String: String] = [:]) async {
        await controller?.addSource(card, url: url, name: name, authType: authType, token: token, trusted: trusted, headers: headers)
    }
    func showAddSource() { controller?.showAddSource() }
    func sendWithoutKey(_ card: ChatCard) { controller?.sendWithoutKey(card) }

    // MARK: registered commands

    /// The user's commands, saved in settings; offered as one plug-in per folder while External
    /// programs is on.
    @Published private(set) var commands: [RegisteredCommand] = []
    private var commandPluginIDs: Set<PluginID> = []
    /// Smoke runs keep their own list (cleared when they start), so they never touch the user's.
    let commandsKey = WorkspaceStore.isScript ? "commands.smoke" : "commands.v1"

    func loadCommands() {
        commands = (UserDefaults.standard.data(forKey: commandsKey)
            .flatMap { try? JSONDecoder().decode([RegisteredCommand].self, from: $0) }) ?? []
        // Commands live in workspaces: a command whose folder isn't in one gets it added as
        // one (ask before changes). Commands only exist in the DMG build (no sandbox), where a bookmark
        // needs no folder picker.
        for command in commands where workspace(holding: command.workingDirectory) == nil {
            WorkspaceStore.add(URL(fileURLWithPath: command.workingDirectory, isDirectory: true), access: .askBeforeChanges)
        }
        workspaces = WorkspaceStore.saved
        applyCommands()
    }

    /// The workspace whose folder holds `path` (the deepest one).
    func workspace(holding path: String) -> SavedWorkspace? {
        let folder = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        return WorkspaceStore.saved.filter { entry in
            let root = URL(fileURLWithPath: entry.path).resolvingSymlinksInPath().standardizedFileURL.path
            return folder == root || folder.hasPrefix(root + "/")
        }.max { $0.path.count < $1.path.count }
    }

    /// Commands that aren't offered, and why (rated to change things, in a read-only workspace).
    var excludedCommands: [String: String] {
        let plugin = CommandsPlugin(commands: commands, workspaces: WorkspaceStore.resolved(), runner: lab.commandRunner)
        return Dictionary(plugin.excludedCommands.map { ($0.command.id, $0.reason) }) { first, _ in first }
    }

    private func saveCommands() {
        if let data = try? JSONEncoder().encode(commands) { UserDefaults.standard.set(data, forKey: commandsKey) }
        applyCommands()
    }

    /// The commands a chat may run: those in its workspace, and those registered
    /// in a folder outside every workspace, which every chat keeps. Two workspaces can each have an `xyz`
    /// that is a different program; "use xyz" means the one in this chat's workspace.
    private var chatCommands: (commands: [RegisteredCommand], workspaces: [Workspace]) {
        let mine = currentWorkspaceID
        let kept = commands.filter { command in
            guard let place = workspace(holding: command.workingDirectory) else { return true }
            return place.id == mine
        }
        return (kept, WorkspaceStore.resolved().filter { $0.id == mine })
    }

    /// One Commands plug-in over the chat's commands, placed in its workspace.
    private func applyCommands() {
        for id in commandPluginIDs { lab.tools.remove(id) }
        commandPluginIDs = []
        let (commands, workspaces) = chatCommands
        guard !commands.isEmpty else { return }
        let plugin = CommandsPlugin(commands: commands, workspaces: workspaces, runner: lab.commandRunner)
        lab.tools.add(plugin, enabled: true)
        commandPluginIDs = [plugin.id]
    }

    /// Adds a command from the card or Settings; returns why it couldn't be added, or nil.
    func addCommand(commandLine: String, name: String, description: String, folder: URL, impact: ToolImpact,
                    network: Bool, card: ChatCard? = nil) -> String? {
        switch RegisteredCommand.parse(commandLine: commandLine, name: name, description: description, folder: folder,
                                       impact: impact, network: network ? .any : .none) {
        case .failure(let error):
            return error.description
        case .success(let command):
            if let place = workspace(holding: command.workingDirectory), place.access == .readOnly, command.impact > .read {
                return "\(place.id) is a read-only workspace: rate the command \"Only reads\", or change the workspace's access in Settings › General › Files."
            }
            if workspace(holding: command.workingDirectory) == nil {
                WorkspaceStore.add(folder, access: .askBeforeChanges)
                workspacesChanged()
            }
            commands.removeAll { $0.id == command.id }
            commands.append(command)
            saveCommands()
            if let card {
                let place = workspace(holding: command.workingDirectory)?.id ?? folder.lastPathComponent
                controller?.complete(card, notice: "Added \(command.name): \(command.displayLine), in the \(place) workspace.")
            }
            return nil
        }
    }

    func removeCommand(_ id: String) {
        commands.removeAll { $0.id == id }
        saveCommands()
    }

    /// The user reviewed a changed script: its current files become the baseline.
    func acceptCommandChange(_ id: String) {
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return }
        commands[index] = commands[index].acceptingChanges()
        saveCommands()
    }

    // MARK: names

    func sourceName(_ source: ToolRef.Source) -> String { controller?.sourceName(source) ?? "\(source)" }

    /// What an inline MCP App widget needs from the chat (`MCPAppWidgetSlot`).
    var widgetContext: MCPAppWidgetContext {
        MCPAppWidgetContext(
            session: session, manager: manager, cache: widgetCache, hostName: "LocalLM Chat", hostVersion: "0.1",
            allowMessages: { AppSettings.allowWidgetMessages }, allowModelContext: { AppSettings.allowWidgetContext },
            sendMessage: { [weak self] text, instance in self?.sendFromWidget(text, instance: instance) },
            reportError: { [weak self] message in self?.errorMessage = message })
    }

    // MARK: saving

    func save() { controller?.save() }

    // MARK: MCP servers (saved list, restored disconnected: a turn connects what it needs)

    /// The list saved before `MCPServerSnapshot` (servers.v1), read once to migrate.
    private struct SavedServerV1: Codable {
        var url: URL
        var name: String
        var authType: MCPAuthType
        var manualClientID: String?
        var tools: [MCPToolDescriptor]
        var enabled: Bool
        var trust: MCPServerTrust?
        var toolApproval: ToolApproval?
        var toolApprovals: [String: ToolApproval]?
        var excludedTools: [String]?
    }

    /// The SDK's snapshots (cached tools, trust, approvals, exclusions, where drift stands), so a
    /// relaunch keeps tools held for review held. Saving only the tool list made a relaunch accept every pending change.
    private let savedServersKey = "servers.v2"
    private let savedServersV1Key = "servers.v1"

    private func restoreServers() {
        manager.restore(from: savedSnapshots())
        localServers.set(Set(servers.servers.values.filter { $0.stdio != nil }.map(\.id)))
        servers.$servers.dropFirst().sink { [weak self] states in
            guard let self else { return }
            self.localServers.set(Set(states.values.filter { $0.stdio != nil }.map(\.id)))
            self.persist()
            // A server trusted or untrusted: its drift policy follows (setting an equal policy is a no-op).
            self.manager.driftPolicy = AppSettings.driftPolicy(for: states)
        }.store(in: &cancellables)
        toolConfirm.useStandardMCPExtras(manager: manager, appName: "LocalLM Chat")
        let standard = toolConfirm.extras
        toolConfirm.extras = { [manager] call in
            guard case .mcp(let id, let name) = call.origin, let launch = manager.servers[id]?.stdio else {
                return standard?(call) ?? ToolConfirmationExtras()
            }
            return ToolConfirmationExtras(note: LocalServerStartPrompt.callNote(server: name, launch: launch))
        }
    }

    private func savedSnapshots() -> [MCPServerSnapshot] {
        // Script runs never use preferences: the unsandboxed debug build shares them with the user's own Chat, and an
        // eval's server (a prompt-injection test's "Team Board" server) once landed in the user's list. They start with no
        // servers, or with the ones an earlier run on the same data folder added (scriptServersFile).
        if WorkspaceStore.isScript {
            return Self.scriptServersFile.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONDecoder().decode([MCPServerSnapshot].self, from: $0) } ?? []
        }
        if let data = UserDefaults.standard.data(forKey: savedServersKey),
           let snapshots = try? JSONDecoder().decode([MCPServerSnapshot].self, from: data) {
            return snapshots
        }
        // servers.v1 kept no accepted list: its tools become the baseline, as before.
        let v1 = (UserDefaults.standard.data(forKey: savedServersV1Key)
            .flatMap { try? JSONDecoder().decode([SavedServerV1].self, from: $0) }) ?? []
        return v1.map {
            MCPServerSnapshot(id: MCPServerID(rawValue: $0.url.absoluteString), url: $0.url, displayName: $0.name,
                              authType: $0.authType, manualClientID: $0.manualClientID, enabled: $0.enabled, tools: $0.tools,
                              trust: $0.trust ?? .untrusted, toolApproval: $0.toolApproval, toolApprovals: $0.toolApprovals ?? [:],
                              excludedTools: Set($0.excludedTools ?? []))
        }
    }

    /// Script runs keep their servers in the run's own data folder (LOCALLMCHAT_DATA_DIR), never in preferences, so a
    /// second run on the same folder (`!continue`) restores them, held tools and all, as a relaunch would: the
    /// injection eval's drift cases need that. Nil without the folder, so the user's own Application Support isn't used.
    private static var scriptServersFile: URL? {
        guard WorkspaceStore.isScript, ProcessInfo.processInfo.environment["LOCALLMCHAT_DATA_DIR"] != nil else { return nil }
        return dataDirectory.appendingPathComponent("script-servers.json")
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(manager.snapshot()) else { return }
        if WorkspaceStore.isScript {
            if let file = Self.scriptServersFile { try? data.write(to: file, options: .atomic) }
            return
        }
        UserDefaults.standard.set(data, forKey: savedServersKey)
        UserDefaults.standard.removeObject(forKey: savedServersV1Key)
    }
}

// MARK: - message checks before a turn (the SDK's ComposerIntent covers servers, folders and keys)

/// "Here's my test script: `./scripts/test.sh`" → the add-command card, prefilled. Only the user's tap
/// adds it.
enum AddCommandIntent {
    /// The card's id in `ChatCard.Kind.custom`.
    static let cardID = "addCommand"

    static func detect(_ text: String) -> (commandLine: String, name: String)? {
        let lower = text.lowercased()
        let mentions = ["command", "script"].contains { lower.contains($0) }
        let wantsAdd = ["add", "register", "here's", "here is", "set up", "use"].contains { lower.contains($0) }
        guard mentions, wantsAdd else { return nil }
        var commandLine: String?
        if let match = text.firstMatch(of: /`([^`]+)`/) {
            commandLine = String(match.1)
        } else if let token = text.split(whereSeparator: \.isWhitespace).map(String.init)
                    .first(where: { $0.hasPrefix("./") || $0.hasPrefix("~/") }) {
            commandLine = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)\"'"))
            if commandLine?.hasPrefix("/") == true || commandLine?.isEmpty == true { commandLine = token }
        }
        guard let commandLine, !commandLine.isEmpty else { return nil }
        return (commandLine, suggestedName(commandLine))
    }

    /// `./scripts/test.sh` → `run_test`; `swift test` → `run_tests`.
    static func suggestedName(_ commandLine: String) -> String {
        let words = RegisteredCommand.splitCommandLine(commandLine)
        if words.contains(where: { $0 == "test" || $0 == "tests" || URL(fileURLWithPath: $0).lastPathComponent.lowercased().contains("test") }) {
            return "run_tests"
        }
        let base = URL(fileURLWithPath: words.first ?? "command").deletingPathExtension().lastPathComponent
        let slug = base.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return slug.isEmpty ? "run_command" : (slug.first!.isLetter ? "run_" + slug : "run_command")
    }
}


/// A string handed between the main actor and a turn's task (the changed custom instructions note).
final class SendableText: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ text: String?) { lock.withLock { value = text } }
    func take() -> String? { lock.withLock { defer { value = nil }; return value } }
}
