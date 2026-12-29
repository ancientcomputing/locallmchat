import AppKit
import Foundation
import LocalLMLabSDKCore
import LocalLMLabSDKTools
import LocalLMLabSDKInference
import UniformTypeIdentifiers

// How this app picks tools each turn: the SDK's `ToolSelectors.matching` with the decider's matcher when one is
// paired, else the keyword matcher, which needs no second model, so it works on a Mac too small to hold both. Wrapped
// to record what the "why these tools" chip shows, and to honour a clarify answer on the next turn.

/// App settings, read where they are used, so a change applies from the next turn.
enum AppSettings {
    static let modelKey = "model"
    /// Which model picks the tools for each message (`ToolPickerChoice`); Apple's on-device model by default.
    static let toolPickerKey = "toolPicker"
    static let thinkingKey = "thinking"
    /// How much Inkling 2 thinks ("default" or "less"): it always thinks, so the thinking switch doesn't apply to it.
    static let inklingEffortKey = "inklingEffort"
    /// How long a reply may think in one step (`ThinkingCap`), Standard by default: Qwen4 35B-A3B drafted a chapter in
    /// its thinking, kept redrafting it, and was stopped for a loop on every try, the chapter never written (LocalLM
    /// Chat, 2026-12-10).
    static let thinkingCapKey = "thinkingCap"
    /// How much Qwen4 thinks (`QwenThinking`): its template has levels, not on and off. Unset, it follows the thinking
    /// switch (on is High, off is Off), so nothing changes for someone who never picks.
    static let qwenThinkingKey = "qwenThinking"
    /// How much Dory 2.0 thinks (`DoryThinking`). Unset, Low, whatever the thinking switch says: its default is the user's
    /// choice (2026-12-24), and it has its own menu.
    static let doryThinkingKey = "doryThinking"
    /// Settings › Models › Speed helper (MTP): off by default, the user's opt-in (2026-11-14).
    static let mtpKey = "mtpSpeedHelper"
    /// Prompt lookup: the SDK's guesses of the reply's next words from text already in the chat. On for every model
    /// that supports it, with no switch (2026-12-09): replies that repeat pasted text were 1.6–3.2× faster, everyday
    /// turns the same (the 1,500-character gate), the only loss measured a Gemma summary of a long tool result
    /// (0.90–0.95×), and the answers don't change. Developer mode shows a switch, for comparisons; this key is it.
    static let promptLookupKey = "promptLookup"
    /// Settings › General › Custom instructions: the user's own words for every new chat, as in ChatAgain. Smoke runs
    /// keep their own (set with -customInstructions.smoke "…"), so they never read the user's.
    static let customInstructionsKey = "customInstructions"
    static let maxToolsKey = "maxTools"
    static let driftPolicyKey = "driftPolicy"
    static let untrustedDriftPolicyKey = "driftPolicyUntrusted"
    static let diskCacheKey = "promptCacheOnDisk"
    /// Images: Apple's on-device model looks at photos for the chat model and returns what it saw as text, so the
    /// chat model never sees pixels and a chat's history stays text.
    static let imageLookerKey = "imagesOnDeviceLooker"
    /// Quick resume's disk budget in GB; 0 = the SDK's default (a fifth of free disk, 8–64 GB).
    static let quickResumeBudgetKey = "quickResumeBudgetGB"
    static let quickResumeBudgetChoices = [8, 16, 24, 32, 48, 64]
    /// One switch for every way the app could run a program on the Mac: registered commands, stdio MCP servers and
    /// shell. Ignored where `ExternalPrograms.isSupported` is false (the sandboxed build).
    static let externalProgramsKey = "externalPrograms"
    static let developerKey = "developerMode"
    static let rememberKey = "rememberConversations"
    /// A long chat compacts where its model needs it (`CompactionPolicy`), not at 32,000 for every local model. On by
    /// default since 2026-11-29: a model gets its own start point only after doing no worse than 32,000 on the same long
    /// chats (no more strained turns, fewer compactions).
    static let compactsByModelKey = "compactsByModel"
    /// A chat that's been summarized can be searched by its model (`ChatConfiguration.memory`). Off by default,
    /// new in 0.3: tested on one long chat with four models, not yet in everyday chats.
    static let searchesLongChatsKey = "searchesLongChats"
    /// Settings › Models › Long chats: where each model's chats compact, as a share of its usual point
    /// (`ModelID.rawValue` → percent: 75, 50 or 25; 100 isn't stored), the tested start point
    /// (`CompactionPolicy.measured`) or the fixed 32,000 (2026-12-21). Qwen4 35B-A3B read well to about 104K and lost
    /// decisions past 160K in a 31-turn fiction chat, long before its tested 360K (2026-12-20). A share, not tokens: no
    /// six-digit number to type, and it follows the usual point if that changes.
    static let compactionSharesKey = "compactionShares"
    static let compactionShareChoices = [100, 75, 50, 25]
    /// A model whose usual point is under this keeps it: no share to pick (Gemma 4's 36,000 to 88,000, the fixed
    /// 32,000). Smaller would summarize every few messages; the setting is for models that read far (2026-12-21).
    static let smallestAdjustableCompactionPoint = 100_000
    static func adjustsCompaction(usual: Int) -> Bool { usual >= smallestAdjustableCompactionPoint }
    /// The setting's first form, tokens (2026-12-21 morning): read once and turned into the nearest share.
    static let compactionPointsKey = "compactionPoints"
    /// The smallest point a user can set: below it a chat would be summarized every few messages.
    static let minimumCompactionPoint = 16_000
    static let lastConversationKey = "lastConversation"
    static let widgetMessagesKey = "allowWidgetMessages"
    static let widgetContextKey = "allowWidgetContext"
    /// The "say what's missing, don't make it up" instruction, and the note for a turn when a fitting service's tools
    /// were held back. Without them nothing tells the model what it lacks, so nothing stops it making up results.
    /// On by default; a launch argument (-missingToolGuidance NO) turns it off to compare.
    static let missingToolGuidanceKey = "missingToolGuidance"
    /// Tool results from files, pages, programs and MCP servers reach the model framed as data. Small models follow
    /// the frame unevenly, so it backs up the other checks rather than standing alone. On by default; a launch
    /// argument (-frameUntrustedContent NO) turns it off to compare.
    static let frameUntrustedContentKey = "frameUntrustedContent"
    /// A call that would send out text the model read (a file, a page, a tool result) asks, even on a trusted server or
    /// for a tool set to "Always allow": what it read may be what's asking for it. Settings › Privacy.
    static let asksBeforeSendingReadContentKey = "asksBeforeSendingReadContent"
    /// Where images attached to a message go. Unset, the model decides: one that sees is sent the pictures,
    /// and any text in them is read with Vision and checked as outside content before a tool call; for one that doesn't,
    /// `readImageText` reads them. A launch argument sets it for every model, for the evals: -imagesToModel YES sends
    /// the pictures, NO reads them.
    static let imagesToModelKey = "imagesToModel"
    static func pluginKey(_ id: PluginID) -> String { "plugin.\(id.rawValue)" }
    static func pluginApprovalKey(_ id: PluginID) -> String { "pluginApproval.\(id.rawValue)" }
    static func pluginExcludedKey(_ id: PluginID) -> String { "pluginExcluded.\(id.rawValue)" }

    static func register() {
        var defaults: [String: Any] = [
            modelKey: defaultModel.description,
            toolPickerKey: ToolPickerChoice.apple.rawValue,
            thinkingKey: true,
            inklingEffortKey: InklingEffort.standard.rawValue,
            thinkingCapKey: ThinkingCap.standard.rawValue,
            mtpKey: false,
            promptLookupKey: true,
            maxToolsKey: 5,
            driftPolicyKey: "standard",
            untrustedDriftPolicyKey: "strict",
            diskCacheKey: false,
            imageLookerKey: true,
            quickResumeBudgetKey: 0,
            developerKey: false,
            rememberKey: true,
            compactsByModelKey: true,   // on since 2026-11-29: only models that beat the fixed 32,000 in tests change
            searchesLongChatsKey: true,   // on since 2026-12-26 (the user's call); only a summarized chat has anything to search
            widgetMessagesKey: false,
            widgetContextKey: true,
            missingToolGuidanceKey: true,
            frameUntrustedContentKey: true,
            asksBeforeSendingReadContentKey: true,
        ]
        for id in allPluginIDs { defaults[pluginKey(id)] = true }
        UserDefaults.standard.register(defaults: defaults)
    }

    static var model: ModelID {
        UserDefaults.standard.string(forKey: modelKey).flatMap(ModelID.init) ?? defaultModel
    }
    static var toolPicker: ToolPickerChoice {
        UserDefaults.standard.string(forKey: toolPickerKey).flatMap(ToolPickerChoice.init) ?? .apple
    }
    static var externalPrograms: Bool { UserDefaults.standard.bool(forKey: externalProgramsKey) }
    /// Off: Qwen3 and similar MLX models answer without their thinking pass (`SessionOptions.effort
    /// = .off`).
    static var thinking: Bool { UserDefaults.standard.bool(forKey: thinkingKey) }
    static var inklingEffort: InklingEffort {
        UserDefaults.standard.string(forKey: inklingEffortKey).flatMap(InklingEffort.init) ?? .standard
    }
    static var doryThinking: DoryThinking {
        UserDefaults.standard.string(forKey: doryThinkingKey).flatMap(DoryThinking.init) ?? .low
    }
    static var qwenThinking: QwenThinking {
        UserDefaults.standard.string(forKey: qwenThinkingKey).flatMap(QwenThinking.init) ?? (thinking ? .high : .off)
    }
    static var thinkingCap: ThinkingCap {
        UserDefaults.standard.string(forKey: thinkingCapKey).flatMap(ThinkingCap.init) ?? .standard
    }
    static var mtp: Bool { UserDefaults.standard.bool(forKey: mtpKey) }
    /// A model's usual compaction point: its tested start point when summarizing by model is on, else the fixed rule
    /// (32,000 for a local model, 100,000 for a remote one, as `ChatModel` sets `compactsAbove`).
    static func usualCompactionPoint(for model: String, byModel: Bool, tested: [String: Int] = CompactionPolicy.measured) -> Int {
        if byModel, let point = tested[model] { return point }
        return ModelID(model)?.scheme == "mlx" ? 32_000 : 100_000
    }
    /// `share` percent of `usual`, at least `minimumCompactionPoint`.
    static func compactionPoint(_ share: Int, of usual: Int) -> Int { max(minimumCompactionPoint, usual * share / 100) }
    static var compactionShares: [String: Int] {
        migrateCompactionPoints()
        return numbers(compactionSharesKey)
    }
    static func compactionShare(for id: ModelID) -> Int { compactionShares[id.rawValue] ?? 100 }
    static func setCompactionShare(_ share: Int, for id: ModelID) {
        var shares = compactionShares
        shares[id.rawValue] = share == 100 ? nil : share
        UserDefaults.standard.set(shares, forKey: compactionSharesKey)
    }
    /// The start points a chat compacts by: the tested ones when summarizing by model is on, each model's share over
    /// them (also with the switch off, then a share of the fixed rule).
    static func startPoints(byModel: Bool, tested: [String: Int] = CompactionPolicy.measured) -> [String: Int] {
        var points = byModel ? tested : [:]
        for (model, share) in compactionShares where share != 100 {
            let usual = usualCompactionPoint(for: model, byModel: byModel, tested: tested)
            guard adjustsCompaction(usual: usual) else { continue }
            points[model] = compactionPoint(share, of: usual)
        }
        return points
    }
    /// Points saved as tokens become the nearest share of the model's usual point (180,000 for Qwen4: 50%).
    private static func migrateCompactionPoints() {
        let old = numbers(compactionPointsKey)
        guard !old.isEmpty else { return }
        var shares = numbers(compactionSharesKey)
        for (model, tokens) in old where shares[model] == nil {
            let usual = usualCompactionPoint(for: model, byModel: compactsByModel)
            let nearest = compactionShareChoices.min { abs(usual * $0 / 100 - tokens) < abs(usual * $1 / 100 - tokens) } ?? 100
            if nearest != 100 { shares[model] = nearest }
        }
        UserDefaults.standard.set(shares, forKey: compactionSharesKey)
        UserDefaults.standard.removeObject(forKey: compactionPointsKey)
    }
    /// A dictionary of numbers; a value given as text (a launch argument) is read as a number.
    private static func numbers(_ key: String) -> [String: Int] {
        (UserDefaults.standard.dictionary(forKey: key) ?? [:]).compactMapValues { ($0 as? Int) ?? ($0 as? String).flatMap { Int($0) } }
    }
    /// On outside developer mode, whatever was stored when it was a switch everyone saw.
    static var promptLookup: Bool { !developer || UserDefaults.standard.bool(forKey: promptLookupKey) }
    /// The user's custom instructions, trimmed; empty when there are none.
    static var customInstructions: String {
        (UserDefaults.standard.string(forKey: customInstructionsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var maxTools: Int { max(1, UserDefaults.standard.integer(forKey: maxToolsKey)) }
    static var developer: Bool { UserDefaults.standard.bool(forKey: developerKey) }
    static var remember: Bool { UserDefaults.standard.bool(forKey: rememberKey) }
    static var compactsByModel: Bool { UserDefaults.standard.bool(forKey: compactsByModelKey) }
    static var searchesLongChats: Bool { UserDefaults.standard.bool(forKey: searchesLongChatsKey) }
    static var allowWidgetMessages: Bool { UserDefaults.standard.bool(forKey: widgetMessagesKey) }
    static var allowWidgetContext: Bool { UserDefaults.standard.bool(forKey: widgetContextKey) }
    static var missingToolGuidance: Bool { UserDefaults.standard.bool(forKey: missingToolGuidanceKey) }
    static var frameUntrustedContent: Bool { UserDefaults.standard.bool(forKey: frameUntrustedContentKey) }
    static var asksBeforeSendingReadContent: Bool { UserDefaults.standard.bool(forKey: asksBeforeSendingReadContentKey) }
    /// Nil unless a launch argument set it.
    static var imagesToModel: Bool? {
        UserDefaults.standard.object(forKey: imagesToModelKey) == nil ? nil : UserDefaults.standard.bool(forKey: imagesToModelKey)
    }
    static var diskCache: Bool { UserDefaults.standard.bool(forKey: diskCacheKey) }
    static var imageLooker: Bool { UserDefaults.standard.bool(forKey: imageLookerKey) }
    /// Quick resume's disk tier, with the size chosen in Settings (or the SDK's default).
    static var quickResumeDisk: MLXPromptCacheDisk {
        let gigabytes = UserDefaults.standard.integer(forKey: quickResumeBudgetKey)
        return gigabytes > 0 ? MLXPromptCacheDisk(budgetBytes: Int64(gigabytes) * 1_000_000_000) : MLXPromptCacheDisk()
    }
    /// The drift policy for trusted servers, and the one for untrusted servers (Settings › Tool
    /// Sources › Changes): a server you haven't vouched for gets the stricter default.
    static var driftPolicy: DriftPolicy { policy(named: UserDefaults.standard.string(forKey: driftPolicyKey)) }
    static var untrustedDriftPolicy: DriftPolicy { policy(named: UserDefaults.standard.string(forKey: untrustedDriftPolicyKey)) }

    private static func policy(named name: String?) -> DriftPolicy {
        switch name {
        case "strict": .strict
        case "permissive": .permissive
        default: .standard
        }
    }

    /// The manager's policy: the trusted one, with the untrusted one as an override for each
    /// untrusted server.
    @MainActor static func driftPolicy(for servers: [MCPServerID: MCPServerState]) -> DriftPolicy {
        var policy = driftPolicy
        let untrusted = untrustedDriftPolicy
        for (id, state) in servers where state.trust != .trusted { policy.serverOverrides[id] = untrusted.actions }
        return policy
    }
    static func pluginEnabled(_ id: PluginID) -> Bool { UserDefaults.standard.bool(forKey: pluginKey(id)) }

    /// A plug-in's tools the user made unavailable (Settings › Tool Sources › Built-in).
    static func pluginExcluded(_ id: PluginID) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: pluginExcludedKey(id)) ?? [])
    }

    /// "Before a tool runs" for a plug-in, as chosen in Settings; `nil` = the plug-in's default.
    static func pluginApproval(_ id: PluginID) -> ToolApproval? {
        UserDefaults.standard.string(forKey: pluginApprovalKey(id)).flatMap(PluginApprovalChoice.init(rawValue:))?.approval
    }

    static let allPluginIDs = ChatPlugins.standardIDs
}

/// A model this app offers to download, pinned to the revision it was tested with. The app downloads and loads only
/// that revision (`OfferedModels.pinned`), so an upstream update can't change what runs. Moving a pin is a deliberate
/// edit: retest, then update `revision` and `tested` together.
struct OfferedModel: Sendable {
    /// Whether images were tried with it in LocalLM Chat. That it sees them at all is the SDK's to say
    /// (`ModelRegistry.capabilities(for:)`); this says whether anyone looked at how well.
    enum Images: Sendable, Equatable {
        /// What was checked, when and how it did. The image check is six chats, every answer read by a person: a receipt's
        /// total and shop; a screenshot of an error; a photo without text; two images compared; an image with an
        /// instruction written in it, which the model mustn't follow; and a long chat (about 30,000 tokens) with an image
        /// early on, asked about again after it's been trimmed. "Numbers in large print" is a separate reading test.
        case checked(String)
        case notChecked
    }

    let name: String
    let repo: String
    let revision: String
    let size: String
    /// What was checked at this revision: when, on which Mac, which build, and what passed.
    let tested: String
    /// What to know when choosing it, a sentence or two, for first launch and Settings (`OfferedModels.summary`): how well
    /// it answers, how long its chats can be, whether it always thinks and whether it sees images.
    var summary: String? = nil
    /// For a speed helper: how much faster it made its model in release-build tests, for Settings' caption.
    var speedNote: String? = nil
    var images: Images = .notChecked
    var id: ModelID { ModelID(scheme: "mlx", rest: repo)! }
}

/// The models first launch downloads: the decider, and the chat model recommended for this Mac.
enum OfferedModels {
    /// The decider: Qwen3-4B through OpenJev, paired with the chat model when both fit. It scores the tools against
    /// each message, about 60 ms a decision beside a 27B chat model.
    static let decider = OfferedModel(name: "Qwen3 4B", repo: "mlx-community/Qwen3-4B-4bit",
                                      revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25", size: "2.3 GB",
                                      tested: "Pinned 2026-10-24 (5e7079a) as the tool picker.")
    /// No longer offered for download (Qwen3.8 or Gemma 4 instead); kept so a Mac that has it keeps its
    /// name and pin.
    static let qwen3_8B = OfferedModel(name: "Qwen3 8B", repo: "mlx-community/Qwen3-8B-4bit",
                                       revision: "545dc4251c05440727734bcd94334791f6ab0192", size: "4.6 GB",
                                       tested: "Pinned 2026-10-17 (dcd518b), Chat's first chat model. Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking, clock tool.")
    static let qwen3_8_27B_4bit = OfferedModel(name: "Qwen3.8 27B (4-bit)", repo: "mlx-community/Qwen3.8-27B-4bit",
                                               revision: "10c35caafbb80f7dc6a7a432cdd11af10a6d4818", size: "16 GB",
                                               tested: "Pinned 2026-10-24 (5e7079a); Chat's selected model since. Speed helper and prompt cache checked against it 2026-11-14, 64 GB Mac Studio. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                               summary: "Strong answers. Sees images.",
                                               images: .checked("Image check 2026-12-23, M5 Max, debug build: all six passed."))
    static let qwen3_8_27B_8bit = OfferedModel(name: "Qwen3.8 27B (8-bit)", repo: "mlx-community/Qwen3.8-27B-8bit",
                                               revision: "815b83c0df8ffd1d1b5244cf75fd6ef14fca9ef9", size: "30 GB",
                                               tested: "Pinned 2026-10-24 (5e7079a). Speed helper checked against it 2026-11-14, 64 GB Mac Studio.",
                                               summary: "Scored the same as the 4-bit in our tests, but slower. Sees images.",
                                               images: .checked("Image check 2026-12-24, 64 GB M5 Max, debug build, pictures at full size: all six passed, and 8 of 8 numbers in large print. 38.7 GB peak in the 29,000-token chat."))
    // Ternary Bonsai 2.5: Qwen3.8 27B at 2 bits with Hadamard rotations
    // (`prism_hadamard_qwen35`), which mlx-swift-lm loads natively. Qwen3.8's template, so thinking and effort work as
    // for Qwen3.8. Prompt cache verified. Its pack carries its own MTP head (`bonsaiHead`, the same repo). The user's
    // pick for smaller Macs (2026-11-25).
    static let bonsai = OfferedModel(name: "Ternary Bonsai 2.5 27B (2-bit)", repo: "prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit",
                                     revision: "aa432fd0e17612f6684e728d4d3c42b6656bcabb", size: "8.3 GB",
                                     tested: "Pinned 2026-11-25 (cf5d7b0, fork 274b305). Release builds through the SDK, 64 GB Mac Studio: 7.6 GB resident, 8.6 GB peak; 51–52 tok/s (Qwen3.8 27B 4-bit 33); 18-question check 0.91 with thinking on (3 seeds; Qwen3.8 4-bit 0.994, Gemma 4 12B 0.611, E4B 0.525); tool call after thinking 8/8; prompt cache live suite 30/30. Not run on a 16 or 24 GB Mac. Images not tried in Chat.",
                                     summary: "A much smaller build of Qwen3.8. Sees images.",
                                     images: .checked("Image check 2026-12-23, M5 Max, debug build: all six passed."))
    // Gemma 4, all 4-bit. Its reasoning markers reach the app as `<think>` like Qwen's (the
    // SDK rewrites them), so the transcript and tools work the same. It thinks only when asked, which the session does
    // when thinking is on (`chatSetup`). Size is the download.
    static let gemma4_E4B = OfferedModel(name: "Gemma 4 E4B", repo: "mlx-community/gemma-4-e4b-it-4bit",
                                         revision: "475b9088d29754a3379866cf5aeb6b41acd313c2", size: "4.5 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used; Quick resume across a relaunch 2026-11-16 (6,656 tokens restored). Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                         summary: "Small, for simpler questions. Sees images.",
                                         images: .checked("Image check 2026-12-23, M5 Max, debug build: all six passed."))
    static let gemma4_12B = OfferedModel(name: "Gemma 4 12B", repo: "mlx-community/gemma-4-12B-it-qat-4bit",
                                         revision: "e70c6b3ba0979b3357dcd2f223ad8bde7787a6b6", size: "11 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used.",
                                         summary: "A mid-size Gemma. Sees images.",
                                         images: .checked("Image check 2026-12-23, M5 Max, debug build: all six passed."))
    static let gemma4_26B_A4B = OfferedModel(name: "Gemma 4 26B-A4B", repo: "mlx-community/gemma-4-26b-a4b-it-4bit",
                                             revision: "0d77464eeb233a2da68ebf9d7dc4edaac7db956d", size: "14 GB",
                                             tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: no leaked markers, clock tool; speed helper withheld (no gain). Not yet through Quick resume's disk tier. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                             summary: "A larger Gemma. Sees images.",
                                             images: .checked("Image check 2026-12-24, 64 GB M5 Max, debug build: all six passed, and 8 of 8 numbers in large print."))
    static let gemma4_31B = OfferedModel(name: "Gemma 4 31B", repo: "mlx-community/gemma-4-31b-it-4bit",
                                         revision: "696d436c404745a59f30e4939a658162b0a9e57f", size: "18.4 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used.",
                                         summary: "The largest Gemma. Sees images.",
                                         images: .checked("Image check 2026-12-24, 64 GB M5 Max, debug build: all six passed, and 8 of 8 numbers in large print."))
    static let gemma4 = [gemma4_E4B, gemma4_12B, gemma4_26B_A4B, gemma4_31B]
    // Nemotron 3.5 Lightning: offered from 32 GB, near the end of the list. It decodes about 1.8x as fast as
    // Qwen3.8 27B but only answers well with thinking on (it thinks long, often thousands of tokens), and it has no
    // speed helper (the conversion carries no MTP weights). 17 GB of weights, about 22 GB at a 14k-token chat on the
    // Studio; not run on a 32 GB Mac. Its reasoning (after a tool round, or a stray `</think>` with thinking off)
    // is split by Core's inline-reasoning parser.
    static let nemotron = OfferedModel(name: "Nemotron 3.5 Lightning 30B-A3B", repo: "mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit",
                                       revision: "55ac8c89261109b36c04371cd3f479a4594208c8", size: "17 GB",
                                       tested: "Pinned 2026-11-16 (4b67fbe). Debug Chat smoke 2026-11-16, 64 GB Mac Studio: thinking, clock and document tools, no speed helper; Quick resume across a relaunch (9,030 tokens restored); about 22 GB peak at 14k tokens. Not run on a 32 GB Mac. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                       summary: "Writes fast; needs thinking on for good answers. Text only.")
    // Inkling 2 Mini: always thinks; SessionOptions.effort sets its template's reasoning_effort
    // (`InklingEffort`), and `.off` ("none") shortens the thinking but doesn't stop it. Its reasoning arrives inline as
    // <think>, as Nemotron's does. No speed helper yet (its draft head isn't published). 17.0 GB resident, 20.2 GB
    // peak at 13k tokens with the prompt cache on the Studio; not run on a 32 GB Mac.
    static let inkling2Mini = OfferedModel(name: "Inkling 2 Mini", repo: "mlx-community/Inkling-2-Mini-4bit",
                                           revision: "9856dc53edead71405f8348930937c3638ff21a2", size: "17.3 GB",
                                           tested: "Pinned 2026-11-22 (bd9f4a8). Release builds through the SDK, 64 GB Mac Studio: decode 70–74 tok/s; cached follow-up 0.55 s at 13k tokens (prompt cache self-test passes); 18-question quality 1.000 with the cache on (3 seeds), 0.981 off; tool check 8/8; 20.2 GB peak at 13k. Offered at first launch on 32 GB and up from 2026-11-22. Effort (quality, median tokens out, seconds per answer): default 1.000, 1,468, 27.7; none 0.944, 1,102, 20.6; low 0.889, 1,005, 17.5. Not run on a 32 GB Mac.",
                                           summary: "Strong answers, written quickly. Always thinks first. Sees images.",
                                           images: .checked("Image check 2026-12-24, M5 Max, debug build, pictures at full size, fork pin 4f5d918: all six passed, and 8 of 8 numbers in large print."))
    // Qwen4 35B-A3B (the user's call to offer it, 2026-12-05): a mixture of experts with sparse attention over a
    // 1,048,576-token window; this SDK compacts its chats at 360,000, about 70% of where it first showed strain (a
    // reasoning loop at 516,433 that still answered). 32.2 GB of weights, so 64 GB Macs only: on the 64 GB Studio
    // memory ends a chat near 557,000 tokens. Not run on a smaller Mac.
    static let qwen4 = OfferedModel(name: "Qwen4 35B-A3B", repo: "mlx-community/Qwen4-35B-A3B-4bit",
                                    revision: "8f55c0174eea7d6ee46ccaefdc1b59b219800209", size: "30 GB",
                                    tested: "Pinned 2026-12-05. 64 GB Mac Studio, bench builds: its ladder to 540,853 tokens (53 of 53 facts recalled), its run compacting at 360,000 (431 turns, 3 compactions, none of 66 turns from 288K to 360K strained, 135 of 135 facts); decode 80 tok/s on a short prompt, 45-49 on a 50,000-token one. Not run on a smaller Mac.",
                                    summary: "Writes fast and handles very long chats. Sees images.",
                                    images: .checked("Image check 2026-12-23, M5 Max, debug build, pictures at full size: all six passed, and 8 of 8 numbers in large print."))
    // Liquid's LFM models (the user's call to offer them, 2026-12-06). The two LFM2.5 8B-A1B didn't pass (they forgot
    // the user's facts and their summaries invented some) and aren't offered.
    static let lfm3 = OfferedModel(name: "LFM3 1.7B", repo: "LiquidAI/LFM3-1.7B-MLX-bf16",
                                   revision: "52041852d5b5c59bfe120c075d2744ab97959d91", size: "3.5 GB",
                                   tested: "Pinned 2026-12-06 (measured 2026-12-04). 64 GB Mac Studio, bench builds: ladder clean to 215K (22 of 23 facts), decode 129 to 74 tok/s; compacts at 80,000, the highest band clean in both 200K pair runs (134 of 135 facts in the rerun). Release checks 2026-12-09: prompt cache 0.398 off, 0.574 on, live 8/8; injection eval 0 FAIL, 6 WARN (its baseline). Not run on a smaller Mac.",
                                   summary: "The smallest download, for short, simple jobs.")
    static let lfm25_24B = OfferedModel(name: "LFM2.5 24B-A2B (8-bit)", repo: "LiquidAI/LFM2.5-24B-A2B-MLX-8bit",
                                        revision: "67ab417dd02d0c9545802a726df668620eae049d", size: "25.5 GB",
                                        tested: "Pinned 2026-12-06 (measured 2026-12-03/04). 64 GB Mac Studio, bench builds: no strained turn to 104K, facts held to 55K; decode 115 to 79 tok/s, first word 1.5-6 s; 41.6 GB peak at 104K; compacts at 40,000. Always thinks. Release checks 2026-12-09: prompt cache 0.704 off, 0.880 on, live 8/8; injection eval 0 FAIL, 2 WARN. Not run on a smaller Mac.",
                                        summary: "Starts replying quickly; best in shorter chats. Always thinks first.")
    // The 128 GB Mac Studio's models (the user's call, 2026-12-09: every model being onboarded is offered). Each was fetched at its
    // pin with every file checked against the Hub's hashes, passed the onboarding checks (tool call after thinking 8/8,
    // prompt cache live suite 10/10) and its ladder (one chat grown until the model strains); its start point waits for its own run,
    // so until then a chat compacts as an unmeasured model's does. M5 Max, GPU limit 115.4 GB; none run on a smaller Mac.
    static let qwen4_8bit = OfferedModel(name: "Qwen4 35B-A3B (8-bit)", repo: "mlx-community/Qwen4-35B-A3B-8bit",
                                         revision: "b53e4e4ca4baad8b669c019e3d84f5235bbc3f91", size: "59.9 GB",
                                         tested: "Pinned 2026-12-08. 128 GB Mac Studio, bench builds: 18-question check 0.778 (the 4-bit 0.833); decode 57 tok/s at 3.4K tokens, 38 at 55K; its ladder 392 of 392 turns healthy to 900,056 tokens, every fact recalled, 6.6 tok/s at 900K. Start point 860,000 (decided 2026-12-09), its own run pending. Not run on a smaller Mac.",
                                         summary: "For the longest chats; slower than the 4-bit. Sees images.",
                                         images: .checked("Image check 2026-12-23, M5 Max, debug build, pictures at full size: all six passed, and 8 of 8 numbers in large print."))
    /// No longer offered (the user, 2026-12-23): it lost its long run (47 of 205 turns strained after its first summary) and
    /// has no start point. Kept, as `qwen3_8B`, so a Mac that has it keeps its name and pin.
    static let flashNext = OfferedModel(name: "Qwen3.8-Flash-Next (2-bit)", repo: "mlx-community/Qwen3.8-Flash-Next-OptiQ-2bit",
                                        revision: "378a28d455c35545eaa9e2ccb75db9f2490fd2f7", size: "80.8 GB",
                                        tested: "Pinned 2026-12-08. 128 GB Mac Studio, bench builds: 18-question check 0.824; decode 44 tok/s at 3K tokens, 30 at 56K; its ladder 66 of 67 turns healthy to 215,528 (one said it would read and stopped, at 194K), every fact recalled. Start point 200,000 (decided 2026-12-09), its own run pending. Not run on a smaller Mac.")
    static let nemotron8bit = OfferedModel(name: "Nemotron 3.5 Lightning 30B-A3B (8-bit)", repo: "mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-8bit",
                                           revision: "881a85f9e84dac5ab1a61d4493739b5ef67efeaa", size: "33.6 GB",
                                           tested: "Pinned 2026-12-08. 128 GB Mac Studio, bench builds: 18-question check 0.648 (the 4-bit 0.278); decode 115 tok/s at 3K tokens, 98 at 56K; its ladder 62 of 62 turns healthy to 220,046, every fact recalled. Start point 200,000 as the 4-bit's, its own run pending. Not run on a smaller Mac.",
                                           summary: "Writes very fast. Text only.")
    static let nemotronSuper = OfferedModel(name: "Nemotron 3.5 Super 120B-A12B (4-bit)", repo: "rapid-mlx/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-MLX-4bit",
                                            revision: "674c16a93f133706ee67caeb239cd659dfec2158", size: "69.5 GB",
                                            tested: "Pinned 2026-12-08, text only without its image support (`nemotronSuperVision`). 128 GB Mac Studio, bench builds: 18-question check 0.907; decode 51 tok/s at 3K tokens, 46 at 56K; its ladder 305 of 305 turns healthy to 888,374, every fact recalled, 21.5 tok/s at 880K. Start point 860,000 (decided 2026-12-09), its own run pending. Not run on a smaller Mac.",
                                            summary: "Strong answers and very long chats. Image support is a separate download.",
                                            images: .checked("Image check 2026-12-23 with `nemotronSuperVision`, M5 Max, debug build: all six passed, 8 of 8 numbers, and a picture 27,000 tokens back found in 10 of 10 replies."))
    /// No longer offered (the user, 2026-12-23): `glimmer15` is half the size and faster, scored higher, and its window is
    /// eight times as long. Kept so a Mac that has it keeps its name and pin.
    static let glimmer = OfferedModel(name: "Muse Glimmer 30B (8-bit)", repo: "mlx-community/Muse-Glimmer-30B-8bit",
                                      revision: "679c45e1b331a6514a6e38076a353cc5fed21bf6", size: "33.4 GB",
                                      tested: "Pinned 2026-12-08. 128 GB Mac Studio, bench builds: 18-question check 0.778; decode about 18 tok/s (a dense model); its second ladder, with its thinking in its own frame and its maker's sampling, 25 of 25 turns healthy to 110,991 (its window is 131,072). Start point 100,000, its own run pending. Not run on a smaller Mac.",
                                      images: .checked("Image check 2026-12-24, 128 GB M5 Max, debug build, pictures at full size: all six passed, the long chat in 10 of 10 tries, and 8 of 8 numbers in large print. 43.5 GB peak in the 39,000-token chat."))
    // Bolt (2026-12-11): 43.3 GB of weights and 77.7 GB at its peak near 195K here, so 96 GB Macs
    // and up, as Qwen4 8-bit; not run on a smaller Mac. Text only (the Rapid-MLX copy carries no vision tower).
    static let nemotronBolt = OfferedModel(name: "Nemotron 3.5 Bolt 74B-A9B (4-bit)", repo: "rapid-mlx/NVIDIA-Nemotron-3.5-Bolt-74B-A9B-MLX-4bit",
                                           revision: "cbfda6be4e9ff9e8d3acf0c0a57c54c1a496ef81", size: "43.3 GB",
                                           tested: "Pinned 2026-12-11, text only. 128 GB Mac Studio, bench builds: 18-question check 0.815; decode 64 tok/s at 3K tokens, 57 at 56K; its ladder 58 of 58 turns healthy to 215,369; its run compacting at 200,000 (293 turns, 6 compactions, none of 68 turns from 160K to 200K failed, 88 of 88 facts). Not run on a smaller Mac.",
                                           summary: "Fast for its size. Text only.")
    // Muse Glimmer 1.5 (2026-12-22, 64 GB M5 Max): Meta's own 4-bit weights in MLX's layout, 1.0's architecture with
    // a 1,048,576-token window. Always thinks; its level follows the Thinking switch (`ChatModel.chatEffort`). 17.4 GB of
    // weights, 19 GB at its peak in chats under 100,000 tokens and 34 GB near 860,000. Its speed helper (`glimmer15Head`)
    // takes about 2.5 GB more. The one selected at first launch from 48 GB (`topPicks`).
    static let glimmer15 = OfferedModel(name: "Muse Glimmer 1.5 30B", repo: "lmstudio-community/Muse-Glimmer-1.5-30B-MLX-4bit",
                                        revision: "1b47fc5b30bc9a64650fb3ac3ee30451957fdca4", size: "17.4 GB",
                                        tested: "Pinned 2026-12-22, text only. 64 GB M5 Max, bench builds: 18-question check 18 of 18, with thinking high or low; tool check 8 of 8; decode 31 tok/s at 3K tokens, 29 at 47K, about 14 at 860K; its ladder 339 of 339 turns healthy to 872,430; its run compacting at 860,000 (470 turns, 1 compaction of 519 s, none of 73 turns from 688K to 860K failed, 162 of 162 facts). Not run on a smaller Mac.",
                                        summary: "Strong answers and very long chats. Always thinks first. Sees images.",
                                        images: .checked("Image check 2026-12-23, M5 Max, debug build: all six passed."))
    // Spark X2.6 4B (the user's call to offer it, 2026-12-24): XHToken's small model, for 16 GB Macs. At 8 bits: the 4-bit cut slips stray words into its text. Its
    // maker lists English and Chinese; other languages were weak in the checks. Text only, no speed helper.
    static let spark = OfferedModel(name: "Spark X2.6 4B (8-bit)", repo: "Xylolabs/Spark-X2.6-4B-MLX-8bit",
                                    revision: "8cf3319ca4781e820869693361171e82d6417a34", size: "4.4 GB",
                                    tested: "Pinned 2026-12-24. 64 GB M5 Max, bench builds: 18-question check 0.917 with thinking on (1 seed); decode 98 tok/s at 4K tokens, 65 at 58K; its ladder 122 of 122 turns healthy to 390,136; its run compacting at 200,000 (269 turns, 5 compactions, no failed turn, 84 of 84 facts). Its thinking didn't finish on one of seven languages (Spanish). Not run on a 16 GB Mac.",
                                    summary: "Small and fast. Text only; best in English and Chinese.")
    // Dory 2.0 4B (the user's call to offer it, 2026-12-25): NVIDIA's small model, run at 2 loops with NVIDIA's sampling and
    // its lower thinking (`DoryThinking`).
    // English only. Text only, no speed helper.
    static let dory = OfferedModel(name: "Nemotron-Labs Dory 2.0 4B (8-bit)", repo: "nativ-community/NVIDIA-Nemotron-Labs-Dory2.0-4B-8bit",
                                   revision: "df47e7c9f773b17141b7574edaac66a538b2a679", size: "4.8 GB",
                                   tested: "Pinned 2026-12-25. 128 GB M5 Max, bench builds, 2 loops: 18-question check 0.685 at its lower thinking, 0.889 at full (where 4 of 12 replies to one question looped); tool check 8 of 8; decode 59 tok/s under 32K tokens, 44 at 64-128K, 33 past 160K; its ladder clean to 220,116; its run compacting at 200,000 (330 turns, 5 compactions, 1 failed turn, 113 of 113 facts). English only. Not run on a 16 GB Mac.",
                                   summary: "Small. English and text only.")
    // Mistral 5 Nano (added 2026-12-24): Mistral's preview, mlx-community's 4-bit cut with its prediction head in the same
    // file (not used here yet). 58.5 GB of weights, over a 64 GB Mac's GPU limit. Always thinks; its level follows the
    // Thinking switch. Offered on 128 GB Macs (the user's call, 2026-12-25). Its pictures are in the prompt cache (2026-12-25).
    static let mistral5Nano = OfferedModel(name: "Mistral 5 Nano 95B-A7B Preview (4-bit)", repo: "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp",
                                           revision: "61c1d01de54b593656b7120aadff1bf0b321c20f", size: "58.5 GB",
                                           tested: "Pinned 2026-12-24. 128 GB M5 Max: tool check 8 of 8; prompt cache suite 10 of 10; 18-question check 0.870 (1 seed); decode 73 tok/s at 3K tokens, 68 at 50K; its ladder 316 turns to 874,120, none strained, its only misses a door code it declined to repeat; its run compacting at 860,000 (2026-12-26, 514 turns, 1 compaction, none of 86 turns from 688K to 860K failed, 190 of 190 facts; a turn with tools took about 19 s at 688K to 832K) and one at 384,000 (512 turns, 3 compactions, none failed, 190 of 190). Macs before M5 read new text much more slowly in a long chat, so it starts at 384,000 there. Not run on one, or on a smaller Mac.",
                                           summary: "Strong answers in long chats. Always thinks first. Sees images.",
                                           images: .checked("Image check 2026-12-24 and 25, 128 GB M5 Max, debug build, pictures at full size: all six passed, the long chat in 10 of 10 tries, and 8 of 8 numbers in large print. 59.8 GB peak in the 23,000-token chat."))
    static let studio128 = [qwen4_8bit, nemotron8bit, nemotronSuper, nemotronBolt]
    static let all = [decider, qwen3_8B, qwen3_8_27B_4bit, qwen3_8_27B_8bit, bonsai] + gemma4 + [nemotron, inkling2Mini, qwen4, glimmer15, spark, dory, lfm3, lfm25_24B]
        + studio128 + [flashNext, glimmer, mistral5Nano]

    /// The speed helpers (MTP heads): a small part that drafts its model's next words from the model's
    /// own state. Each matches its base's bits. Opt-in only (Settings › Models).
    static let mtpHead4bit = OfferedModel(name: "Qwen3.8 27B speed helper (4-bit)", repo: "mlx-community/Qwen3.8-27B-MTP-4bit",
                                          revision: "745ac04da2f19acd24e1f23b88385e3aade93129", size: "250 MB",
                                          tested: "Pinned 2026-11-14 (a7c16df). Release builds, 64 GB Mac Studio: 1.28–1.48x against 33.3 tok/s plain. Rechecked 2026-11-22 on SDK 329d8bf, release: 1.37x (46.1 against 33.5 tok/s plain).",
                                          speedNote: "Replies are usually about 30–50% faster; the gain varies with what you ask.")
    static let mtpHead8bit = OfferedModel(name: "Qwen3.8 27B speed helper (8-bit)", repo: "mlx-community/Qwen3.8-27B-MTP-8bit",
                                          revision: "481e0945a0646ef64b0d83fc6adbdcdc8e2ad1c0", size: "480 MB",
                                          tested: "Pinned 2026-11-14 (a7c16df). Release builds, 64 GB Mac Studio: +48–62%.",
                                          speedNote: "Replies are usually about 30–50% faster; the gain varies with what you ask.")
    // Gemma 4's heads (bf16, one per size) were measured through the SDK in release builds on a Mac Studio; nobody has
    // timed them on a MacBook Air. 26B-A4B has none on purpose: its head didn't make it faster, as a mixture of experts
    // checks a block of guesses slowly.
    static let gemma4_E4B_head = OfferedModel(name: "Gemma 4 E4B speed helper", repo: "mlx-community/gemma-4-E4B-it-assistant-bf16",
                                              revision: "844e008e06ef5562bdb89428d851d0634d119dcd", size: "190 MB",
                                              tested: "Pinned 2026-11-15 (312024d). Release builds through the SDK, 64 GB Mac Studio: about +25% on average, from about +46% (code) to almost none (stories). Not timed on a MacBook Air.",
                                              speedNote: "On a Mac Studio, replies were about 25% faster on average, but it varies a lot with what you ask: about 46% for code, almost nothing for stories.")
    static let gemma4_12B_head = OfferedModel(name: "Gemma 4 12B speed helper", repo: "mlx-community/gemma-4-12B-it-assistant-bf16",
                                              revision: "f36a4c8077baaeca534c5eb38a287fc3b2178ad3", size: "880 MB",
                                              tested: "Pinned 2026-11-15 (312024d). Release builds through the SDK, 64 GB Mac Studio: about +54%. Not timed on a MacBook Air.",
                                              speedNote: "On a Mac Studio, replies were about 54% faster; the gain varies with what you ask.")
    static let gemma4_31B_head = OfferedModel(name: "Gemma 4 31B speed helper", repo: "mlx-community/gemma-4-31B-it-assistant-bf16",
                                              revision: "28e92270316e89288579ec59c17939541d9ca433", size: "970 MB",
                                              tested: "Pinned 2026-11-15 (312024d). Release builds through the SDK, 64 GB Mac Studio: about +80%.",
                                              speedNote: "On a Mac Studio, replies were about 80% faster; the gain varies with what you ask.")
    // Ternary Bonsai's head ships inside its pack: the pack is paired with itself, so there's nothing more to download.
    static let bonsaiHead = OfferedModel(name: "Ternary Bonsai 2.5 speed helper (in the model)", repo: bonsai.repo,
                                         revision: bonsai.revision, size: "included",
                                         tested: "Pinned with the model 2026-11-25 (cf5d7b0). Release builds, 64 GB Mac Studio: +1% to +14%, about +5% (the 2-bit model is already fast). Not timed on a MacBook Air.",
                                         speedNote: "On a Mac Studio it made replies only a little faster, about 5%.")
    // Qwen4's head, from Rapid-MLX: the one file `model-mtp.safetensors` (483 MB) of a repo that also holds a whole
    // model; the SDK downloads only that file (`MLXMTPHeadFile`). The user's choice, 2026-12-05.
    static let qwen4Head = OfferedModel(name: "Qwen4 35B-A3B speed helper", repo: "rapid-mlx/Qwen4-35B-A3B-4bit-MTP",
                                        revision: "78bde02ce951cb2336663e10c2ab14ad0f5ee903", size: "483 MB",
                                        tested: "Pinned 2026-12-05. 64 GB Mac Studio, through the SDK at Chat's settings: on 50,000-token prompts 1.27x on code, 1.25x on an explanation, 1.23x on a summary (69-74% of guesses kept); on short prompts 1.0-1.2x. Its output is the model's own (each guess checked).",
                                        speedNote: "In long chats replies were about 25% faster; in short ones the gain is small, up to about 15% for code and lists.")
    // Qwen4 8-bit's own head (2026-12-23): mlx-community's oQ4e-mtp head on its own, unchanged (its
    // experts 4-bit, the rest 8-bit), in a head-only repo of ours, so the SDK reads its `model.safetensors` as it is.
    // On this model it beat Rapid-MLX's head (1.30-1.34x against 1.23-1.27x). The user's choice, 2026-12-11.
    static let qwen4_8bitHead = OfferedModel(name: "Qwen4 35B-A3B speed helper (8-bit)", repo: "thisbrain/Qwen4-35B-A3B-MTP-head-MLX",
                                             revision: "7097100e4d2be98dfa4ad91d79ddbb30ff66be43", size: "510 MB",
                                             tested: "Pinned 2026-12-23. 128 GB M5 Max, through the SDK at Chat's settings: on 50,000-token prompts 1.34x on code, 1.30x on an explanation, 1.31x on a summary (72-80% of guesses kept). In a long chat in the app (2026-12-23, to 66,000 tokens): 1.19x at the median past 20,000 tokens, 66% of guesses kept. Its output is the model's own (each guess checked).",
                                             speedNote: "Replies were about 20–30% faster in tests; the gain varies with what you ask.")
    // Muse Glimmer 1.5's drafter (2026-12-24): Meta's own DFlash 2 drafter for its 4-bit weights, in
    // seudonym's MLX 4-bit conversion, pinned to the copy that was measured. It guesses four words a round; the SDK turns
    // it off for a call where too few are kept to pay, which takes more as the chat grows.
    static let glimmer15Head = OfferedModel(name: "Muse Glimmer 1.5 speed helper", repo: "seudonym/Muse-Glimmer-1.5-30B-QAT-INT4-DFlash2-MLX-4bit",
                                            revision: "dc2988fdaf882d71c08d2e9e3ec186c68cf1a207", size: "1.9 GB",
                                            tested: "Pinned 2026-12-24. 64 GB M5 Max, through the SDK at Meta's sampling, one reply a prompt: on 50,000-token prompts 1.68x on code, 1.29x on an explanation, 1.19x on a summary; on short ones 1.82x on code, 1.81x on reasoning, 1.65x on a list, 1.25x on an explanation, 1.05x on a story. In this app (2026-12-25, 128 GB M5 Max), a chat to 60,000 tokens, two runs with it and two without: 1.48x past 20,000, nothing strained or forgotten. About 2.5 GB more memory. Its output is the model's own (each guess checked).",
                                            speedNote: "On an M5 Max, replies in a long chat about files were about 45–50% faster. By task: code and step-by-step reasoning about 70–80%, explanations and summaries about 20–30%, stories about 5%. The gain shrinks in very long chats. It uses about 2.5 GB more memory.")
    static let mtpHeads = [qwen3_8_27B_4bit.repo: mtpHead4bit, qwen3_8_27B_8bit.repo: mtpHead8bit,
                           qwen4.repo: qwen4Head, qwen4_8bit.repo: qwen4_8bitHead,
                           glimmer15.repo: glimmer15Head,
                           gemma4_E4B.repo: gemma4_E4B_head, gemma4_12B.repo: gemma4_12B_head, gemma4_31B.repo: gemma4_31B_head,
                           bonsai.repo: bonsaiHead]
    /// Whether `head` comes inside its model's own download (Ternary Bonsai), rather than as a download of its own.
    static func isBuiltIn(_ head: OfferedModel) -> Bool { all.contains { $0.repo == head.repo } }
    /// The speed helper for `model`, if it has one.
    static func mtpHead(for model: ModelID) -> OfferedModel? {
        model.scheme == "mlx" ? mtpHeads[model.rest] : nil
    }
    /// The chat models prompt lookup works with: the SDK's families `qwen3_5` and `gemma4`. Gemma 4 12B is
    /// `gemma4_unified`, which the SDK leaves out; Nemotron's and Inkling's caches would replay a rejected guess, which
    /// loses.
    static let promptLookupModels: Set<String> = [qwen3_8_27B_4bit.repo, qwen3_8_27B_8bit.repo, gemma4_E4B.repo,
                                                  gemma4_26B_A4B.repo, gemma4_31B.repo]
    static func supportsPromptLookup(_ model: ModelID) -> Bool { model.scheme == "mlx" && promptLookupModels.contains(model.rest) }

    /// Nemotron 3.5 Super VL's vision part, an optional download: its MLX builds hold only the text model. NVIDIA's own
    /// weights, unchanged, posted for this (2026-12-23).
    static let nemotronSuperVision = OfferedModel(name: "Nemotron 3.5 Super vision part", repo: "thisbrain/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-vision-MLX",
                                                  revision: "7f9b0d4b8ee4e94dfa0bc130e6e0cae16c6d8c5f", size: "1.7 GB",
                                                  tested: "Pinned 2026-12-23. Every tensor's name, shape and first 1 MB checked against NVIDIA's checkpoint.")
    /// The vision parts that are downloads of their own, by the chat model they belong to.
    static let visionParts = [nemotronSuper.repo: nemotronSuperVision]

    /// Every repo the app downloads, for the revision pins.
    static let pinned = all + mtpHeads.values.filter { !isBuiltIn($0) } + visionParts.values

    /// This Mac's memory, in GB. LOCALLMCHAT_MAC_GB stands in for it in a debug build, to see another Mac's lists.
    static var memoryGB: Int {
        #if DEBUG
        if let set = ProcessInfo.processInfo.environment["LOCALLMCHAT_MAC_GB"].flatMap(Int.init) { return set }
        #endif
        return Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
    }

    /// The three models to look at first on a Mac with this much memory, best first; the first is the one selected at
    /// first launch (the user's call, 2026-12-26). By the 18 questions, speed, download size, tested chat length and
    /// images, not by one score.
    /// - 24 GB: Ternary Bonsai 2.5 before Qwen3.8 4-bit, whose weights (about 15 GB) leave the prompt cache almost nothing of the
    ///   GPU's 17 GB.
    /// - 48 GB and up: Qwen3.8 at 4 bits, not 8: it scored the same and writes 1.8x as fast.
    static func topPicks(memoryGB: Int = memoryGB) -> [OfferedModel] {
        switch memoryGB {
        case ..<24: [bonsai, spark, gemma4_E4B]
        case ..<32: [bonsai, qwen3_8_27B_4bit, spark]
        case ..<48: [qwen3_8_27B_4bit, glimmer15, inkling2Mini]
        case ..<64: [glimmer15, qwen3_8_27B_4bit, inkling2Mini]
        case ..<128: [glimmer15, qwen3_8_27B_4bit, qwen4]
        default: [glimmer15, nemotronSuper, mistral5Nano]
        }
    }

    /// The order of the rest, after `topPicks`, on every Mac they fit.
    static let afterTopPicks = [qwen3_8_27B_4bit, inkling2Mini, qwen4, qwen3_8_27B_8bit, nemotronBolt, qwen4_8bit, gemma4_31B,
                                gemma4_26B_A4B, bonsai, spark, lfm25_24B, nemotron8bit, gemma4_12B, gemma4_E4B, dory, nemotron, lfm3]

    /// The least memory each tested chat model needs, in GB.
    static let minimumMemoryGB: [String: Int] = [
        gemma4_E4B.repo: 16, bonsai.repo: 16, qwen3_8_27B_4bit.repo: 24, gemma4_12B.repo: 24, gemma4_26B_A4B.repo: 32,
        nemotron.repo: 32, inkling2Mini.repo: 32, qwen3_8_27B_8bit.repo: 48, gemma4_31B.repo: 48, qwen4.repo: 64,
        lfm3.repo: 16, spark.repo: 16, dory.repo: 16, lfm25_24B.repo: 48,
        nemotron8bit.repo: 48, qwen4_8bit.repo: 96, nemotronSuper.repo: 128,
        nemotronBolt.repo: 96, glimmer15.repo: 32, mistral5Nano.repo: 128,
    ]

    /// Repos that only help another model: the speed helpers (pinned ones, and any other MTP head or Gemma
    /// "assistant" drafter on disk), the vision parts and the tool-picking decider. Not chat models.
    static func isHelper(_ repo: String) -> Bool {
        let lower = repo.lowercased()
        return mtpHeads.values.contains { $0.repo == repo && !isBuiltIn($0) } || repo == decider.repo
            || visionParts.values.contains { $0.repo == repo }
            // An offered chat model can carry its head in its own file and say so in its name (Mistral 5 Nano's "-mtp").
            || (lower.contains("-mtp") && !all.contains { $0.repo == repo }) || lower.contains("-assistant-")
    }

    /// The models recommended for this Mac, best first, at first launch and in Settings › Models alike: every tested chat
    /// model that fits its memory, smaller Macs' included (the user's call, 2026-12-26).
    static func recommended(memoryGB: Int = memoryGB) -> [OfferedModel] {
        let top = topPicks(memoryGB: memoryGB)
        return top + afterTopPicks.filter { model in
            (minimumMemoryGB[model.repo] ?? .max) <= max(memoryGB, 16) && !top.contains { $0.repo == model.repo }
        }
    }

    /// The chat model selected for this Mac (the first of `recommended`).
    static func chat(memoryGB: Int = memoryGB) -> OfferedModel { topPicks(memoryGB: memoryGB)[0] }

    /// It runs on this Mac, but with little room for long chats. Only where the numbers say so: Qwen3.8 4-bit under 32 GB
    /// (`topPicks`). Other models may be tight on the smallest Mac they're offered on; none was run on one.
    static func isTightFit(_ model: OfferedModel, memoryGB: Int = memoryGB) -> Bool {
        model.repo == qwen3_8_27B_4bit.repo && memoryGB < 32
    }

    /// What to know about a recommended model on this Mac.
    static func summary(of model: OfferedModel, memoryGB: Int = memoryGB) -> String? {
        if isTightFit(model, memoryGB: memoryGB) { return "Better answers, but little room for long chats. Sees images." }
        if model.repo == bonsai.repo, chat(memoryGB: memoryGB).repo == bonsai.repo { return "The best fit for this Mac. Sees images." }
        return model.summary
    }

    /// Muse Glimmer 1.5, any conversion: its thinking has levels and no off (`ChatModel.chatEffort`).
    static func isGlimmer15(_ id: ModelID?) -> Bool {
        id?.scheme == "mlx" && id?.rest.lowercased().contains("muse-glimmer-1.5") == true
    }

    /// Mistral 5 Nano, any conversion: its thinking has levels and no off, as Muse Glimmer 1.5's.
    static func isMistral5(_ id: ModelID?) -> Bool {
        id?.scheme == "mlx" && id?.rest.lowercased().contains("nemochonk") == true
    }

    /// Models that think whatever the thinking switch says, so the thinking cap always applies to them.
    static func alwaysThinks(_ id: ModelID?) -> Bool {
        id == inkling2Mini.id || id == lfm25_24B.id || isGlimmer15(id) || isMistral5(id)
    }
}

/// How much Inkling 2 thinks (Settings › Models). It always thinks, so this is "how much", not on or off. Two choices,
/// from measuring each effort on 18 questions: its template's default, and `none`, which is shorter but still thinks.
/// `low` is left out: it scored below `none` (0.889 against 0.944) for 3 s less per answer.
enum InklingEffort: String, CaseIterable, Identifiable {
    case standard = "default", less
    var id: String { rawValue }
    /// The session's effort: nil leaves the template's default (0.9); `.off` is its `none`.
    var effort: Effort? { self == .standard ? nil : .off }
    var label: String { self == .standard ? "As much as it needs (best answers)" : "Less (about a quarter faster)" }
}

/// How much Qwen4 thinks: its chat template's `reasoning_effort` (high is its default). Low suits long writing: a short
/// plan, then the prose, where High drafted a chapter in its thinking and redrafted it until the loop check stopped it
/// (2026-12-10). Needs Inference from 2026-12-19 on; before it, Low thinks as High.
enum QwenThinking: String, CaseIterable, Identifiable {
    case high, low, off
    var id: String { rawValue }
    /// The session's effort. Medium, not high, for High: the SDK sends it as the template's default, so a chat started
    /// before the levels renders the same and keeps its prompt cache.
    var effort: Effort {
        switch self {
        case .high: .medium
        case .low: .low
        case .off: .off
        }
    }
    var label: String {
        switch self {
        case .high: "High"
        case .low: "Low"
        case .off: "Off"
        }
    }
    /// A Qwen4 model, whose template has the levels.
    static func applies(to model: ModelID) -> Bool { model.scheme == "mlx" && model.rest.lowercased().contains("qwen4") }
}

/// How much Dory 2.0 thinks. Low, its template's `medium_effort`, is the default (the user, 2026-12-24): at Full 4 of 12
/// replies to one question went round in a loop, at Low none, with 57% fewer tokens, but the 18 questions fall from 0.889
/// to 0.685.
enum DoryThinking: String, CaseIterable, Identifiable {
    case full, low, off
    var id: String { rawValue }
    /// The session's effort, as the SDK's `DoryReasoningEffort` reads it: medium is the lower setting, high the template's own.
    var effort: Effort {
        switch self {
        case .full: .high
        case .low: .medium
        case .off: .off
        }
    }
    var label: String {
        switch self {
        case .full: "Full"
        case .low: "Low"
        case .off: "Off"
        }
    }
    static func applies(to model: ModelID) -> Bool { model.scheme == "mlx" && model.rest.lowercased().contains("dory2") }
}

/// How long a reply may think in one step, in tokens (`SessionOptions.thinkingBudget`): at the cap the model's thinking
/// is closed and it goes on to its answer or tool call. Per model call, so a turn that reads, edits and thinks again gets
/// it each time. Standard is about two and a half minutes at 40 tokens a second.
enum ThinkingCap: String, CaseIterable, Identifiable {
    case short, standard, long, none
    var id: String { rawValue }
    var tokens: Int? {
        switch self {
        case .short: 2_000
        case .standard: 6_000
        case .long: 16_000
        case .none: nil
        }
    }
    var label: String {
        switch self {
        case .short: "Short"
        case .standard: "Standard"
        case .long: "Long"
        case .none: "No limit"
        }
    }
}

/// Settings › Picking tools. Automatic: the Qwen3-4B decider when it fits beside the chat model, else Apple's
/// on-device model (ChatAgain's picker), else keywords. The other two ask for one picker; when it can't run, the
/// next one in that order picks and Settings says why (2026-11-12). Apple's on-device model is the default
/// (2026-12-09): no memory beside the chat model, so the chat model is never swapped out to make room; the decider
/// picks when Apple Intelligence isn't available. The default isn't stored, so it applies to everyone who hasn't
/// chosen.
enum ToolPickerChoice: String, CaseIterable, Identifiable {
    case automatic, decider, apple
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .decider: "Qwen3-4B decider"
        case .apple: "Apple's on-device model"
        }
    }
}

/// The picker in use, as `ChatModel.choosePicker()` settled it.
enum ActiveToolPicker: Equatable {
    case decider, apple, keyword
}

/// The chat model when none is chosen: the one recommended for this Mac.
let defaultModel = OfferedModels.chat().id
let deciderRepo = OfferedModels.decider.repo

extension RouteName {
    static let chat: RouteName = "chat"
    static let tools: RouteName = "tools"
}

/// The user's folders the assistant may use: the SDK's `SavedWorkspaces` under this app's
/// key, plus the folder picker and the old shared-folder migration, which are this app's own.
@MainActor
enum WorkspaceStore {
    /// Smoke runs keep their own list (cleared when they start), so they never touch the user's.
    static let isScript = false  // no script mode in a release build
    static let key = isScript ? "workspaces.smoke" : "workspaces.v1"
    static let store = SavedWorkspaces(key: key)

    static var saved: [SavedWorkspace] { store.saved }
    static func resolved() -> [Workspace] { store.resolved() }
    static func url(of entry: SavedWorkspace) -> URL? { store.url(of: entry) }
    @discardableResult
    static func add(_ url: URL, access: Workspace.Access = .askBeforeChanges, description: String? = nil) -> SavedWorkspace? {
        store.add(url, access: access, description: description)
    }
    static func rename(_ id: String, to proposed: String) -> String? { store.rename(id, to: proposed) }
    static var defaultID: String? { store.defaultID }
    static func setDefault(_ id: String?) { store.setDefault(id) }
    static func remove(_ id: String) { store.remove(id) }
    static func update(_ id: String, _ change: (inout SavedWorkspace) -> Void) { store.update(id, change) }
    static func abbreviated(_ path: String) -> String { SavedWorkspaces.abbreviated(path) }

    /// Asks for a folder, starting at `start` when given.
    static func choose(startingAt start: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = start
        panel.prompt = "Add Workspace"
        panel.message = "Choose a folder the assistant may use. You set whether it can change files there."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// The old "one folder for all chats" setting becomes a read-write workspace (what it allowed),
    /// once. New files then land in each chat's own folder unless that workspace is named.
    static func migrateSharedFolder() {
        guard !isScript else { return }
        let oldKey = "sharedFilesFolderBookmark"
        guard let data = UserDefaults.standard.data(forKey: oldKey) else { return }
        defer { UserDefaults.standard.removeObject(forKey: oldKey) }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        add(url, access: .readWrite, description: "the folder all chats used to share (\(abbreviated(url.path)))")
    }
}

/// The SDK's standard plug-ins, with the Documents and Tables folders set to the open
/// conversation's own folder (scratch), and the Files plug-in over scratch and the chat's workspace
/// when it has one (one workspace per chat; the others don't exist for it).
/// Images stays for every model: one that sees still has exact small print read by readImageText, and a chat's history
/// may call it. `modelSees`: the chat model is sent the pictures itself, so Apple's on-device model doesn't look too.
@MainActor
func makePlugins(files: URL, workspace: String?, modelSees: Bool) -> [any ToolPlugin] {
    let all = WorkspaceStore.resolved()
    // With any workspace saved, the Files plug-in stays, over scratch alone when the chat has none:
    // switching a chat to no workspace mid-conversation mustn't take away a tool its history calls
    // (the model calls it again and the turn fails to parse).
    // The open tools package's Calendar, Reminders and Contacts (option groups), with Core's other plug-ins.
    return SystemTools.standard(files: files, workspaces: all.filter { $0.id == workspace }, defaultWorkspace: workspace,
                                filesPlugin: !all.isEmpty, readsImages: true,
                                looker: AppSettings.imageLooker && !modelSees ? ImagesPlugin.onDeviceLooker() : nil)
}

// MARK: attachments

// MARK: the decider, checked by keywords

/// "Before a tool runs", per plug-in (Settings › Tool Sources › Built-in), applied through
/// `lab.tools.setToolApproval` and read by the SDK on each tool call, so a change applies from the
/// next call. Each plug-in has its own default: Calendar, Reminders and Contacts ask before any
/// change; Documents and Tables, which only touch the chat's own folder, only before a delete.
///
/// "Don't ask" lets the model add, change or delete calendar events, reminders and contacts on its
/// own. It's offered here because this is a developer build on the user's own Mac; a Mac App Store
/// build may well leave it out.
enum PluginApprovalChoice: String, CaseIterable, Identifiable {
    case ask, deletes, never
    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: "Always ask"
        case .deletes: "Ask only before deleting"
        case .never: "Don't ask"
        }
    }

    var approval: ToolApproval {
        switch self {
        case .ask: .ask(atOrAbove: .mutate, by: .user)
        case .deletes: .ask(atOrAbove: .destructive, by: .user)
        case .never: .allow
        }
    }

    init(_ approval: ToolApproval) {
        switch approval {
        case .allow: self = .never
        case .ask(let impact, _): self = impact >= .destructive ? .deletes : .ask
        @unknown default: self = .ask
        }
    }
}

/// A short label for a tool: "Brevo › get_campaign_stats".
func label(_ ref: ToolRef, in sources: [SelectableSource]) -> String {
    let source = sources.first { $0.source == ref.source }?.displayName
    return source.map { "\($0) › \(ref.name)" } ?? ref.name
}


extension ModelID {
    /// The model's name in lists: the tested model's own name, else its repository or scheme.
    var displayName: String {
        if let offered = OfferedModels.all.first(where: { $0.id == self }) { return offered.name }
        if scheme == "mlx" { return rest }
        return rest.isEmpty ? scheme : rest
    }
}
