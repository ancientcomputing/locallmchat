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
    /// Images attached to a message go to the chat model as pictures (for a model that sees, such as Apple's
    /// on-device model); text in them is read with Vision and checked as outside content before a tool call. Off:
    /// LocalLM Chat reads images with `readImageText`. A launch argument (-imagesToModel YES) turns it on, for the
    /// injection eval's image cases.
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
            widgetMessagesKey: false,
            widgetContextKey: true,
            missingToolGuidanceKey: true,
            frameUntrustedContentKey: true,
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
    static var allowWidgetMessages: Bool { UserDefaults.standard.bool(forKey: widgetMessagesKey) }
    static var allowWidgetContext: Bool { UserDefaults.standard.bool(forKey: widgetContextKey) }
    static var missingToolGuidance: Bool { UserDefaults.standard.bool(forKey: missingToolGuidanceKey) }
    static var frameUntrustedContent: Bool { UserDefaults.standard.bool(forKey: frameUntrustedContentKey) }
    static var imagesToModel: Bool { UserDefaults.standard.bool(forKey: imagesToModelKey) }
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
    let name: String
    let repo: String
    let revision: String
    let size: String
    /// What was checked at this revision: when, on which Mac, which build, and what passed.
    let tested: String
    /// Which Macs it fits, for the first-launch menu: memory and the class of Mac.
    var fit: String? = nil
    /// For a speed helper: how much faster it made its model in release-build tests, for Settings' caption.
    var speedNote: String? = nil
    var id: ModelID { ModelID(scheme: "mlx", rest: repo)! }
}

/// The models first launch downloads: the decider, and the chat model recommended for this Mac.
enum OfferedModels {
    /// The decider: Qwen3-4B through OpenJev, paired with the chat model when both fit. It scores the tools against
    /// each message, about 60 ms a decision beside a 27B chat model.
    static let decider = OfferedModel(name: "Qwen3 4B", repo: "mlx-community/Qwen3-4B-4bit",
                                      revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25", size: "2.3 GB",
                                      tested: "Pinned 2026-10-24 (5e7079a) as the tool picker.")
    /// No longer offered for download (Qwen3.8 or Gemma 4 instead, `chatChoices`); kept so a Mac that has it keeps its
    /// name and pin.
    static let qwen3_8B = OfferedModel(name: "Qwen3 8B", repo: "mlx-community/Qwen3-8B-4bit",
                                       revision: "545dc4251c05440727734bcd94334791f6ab0192", size: "4.6 GB",
                                       tested: "Pinned 2026-10-17 (dcd518b), Chat's first chat model. Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking, clock tool.")
    static let qwen3_8_27B_4bit = OfferedModel(name: "Qwen3.8 27B (4-bit)", repo: "mlx-community/Qwen3.8-27B-4bit",
                                               revision: "10c35caafbb80f7dc6a7a432cdd11af10a6d4818", size: "16 GB",
                                               tested: "Pinned 2026-10-24 (5e7079a); Chat's selected model since. Speed helper and prompt cache checked against it 2026-11-14, 64 GB Mac Studio. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                               fit: "fits a 24 GB Mac with little room for long chats; roomier from 32 GB")
    static let qwen3_8_27B_8bit = OfferedModel(name: "Qwen3.8 27B (8-bit)", repo: "mlx-community/Qwen3.8-27B-8bit",
                                               revision: "815b83c0df8ffd1d1b5244cf75fd6ef14fca9ef9", size: "30 GB",
                                               tested: "Pinned 2026-10-24 (5e7079a). Speed helper checked against it 2026-11-14, 64 GB Mac Studio.",
                                               fit: "needs a 48 GB Mac or more")
    // Ternary Bonsai 2.5: Qwen3.8 27B at 2 bits with Hadamard rotations
    // (`prism_hadamard_qwen35`), which mlx-swift-lm loads natively. Qwen3.8's template, so thinking and effort work as
    // for Qwen3.8. Prompt cache verified. Its pack carries its own MTP head (`bonsaiHead`, the same repo). The user's
    // pick for smaller Macs (2026-11-25).
    static let bonsai = OfferedModel(name: "Ternary Bonsai 2.5 27B (2-bit)", repo: "prism-ml/Ternary-Bonsai-2.5-27B-mlx-2bit",
                                     revision: "aa432fd0e17612f6684e728d4d3c42b6656bcabb", size: "8.3 GB",
                                     tested: "Pinned 2026-11-25 (cf5d7b0, fork 274b305). Release builds through the SDK, 64 GB Mac Studio: 7.6 GB resident, 8.6 GB peak; 51–52 tok/s (Qwen3.8 27B 4-bit 33); 18-question check 0.91 with thinking on (3 seeds; Qwen3.8 4-bit 0.994, Gemma 4 12B 0.611, E4B 0.525); tool call after thinking 8/8; prompt cache live suite 30/30. Not run on a 16 or 24 GB Mac. Images not tried in Chat.",
                                     fit: "fits a 16 GB MacBook Air")
    // Gemma 4, all 4-bit. Its reasoning markers reach the app as `<think>` like Qwen's (the
    // SDK rewrites them), so the transcript and tools work the same. It thinks only when asked, which the session does
    // when thinking is on (`chatSetup`). Size is the download.
    static let gemma4_E4B = OfferedModel(name: "Gemma 4 E4B", repo: "mlx-community/gemma-4-e4b-it-4bit",
                                         revision: "475b9088d29754a3379866cf5aeb6b41acd313c2", size: "4.5 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used; Quick resume across a relaunch 2026-11-16 (6,656 tokens restored). Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                         fit: "fits a 16 GB MacBook Air")
    static let gemma4_12B = OfferedModel(name: "Gemma 4 12B", repo: "mlx-community/gemma-4-12B-it-qat-4bit",
                                         revision: "e70c6b3ba0979b3357dcd2f223ad8bde7787a6b6", size: "11 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used.",
                                         fit: "needs a 24 GB MacBook Air or more")
    static let gemma4_26B_A4B = OfferedModel(name: "Gemma 4 26B-A4B", repo: "mlx-community/gemma-4-26b-a4b-it-4bit",
                                             revision: "0d77464eeb233a2da68ebf9d7dc4edaac7db956d", size: "14 GB",
                                             tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: no leaked markers, clock tool; speed helper withheld (no gain). Not yet through Quick resume's disk tier. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                             fit: "for a Mac Studio; too tight on a 24 GB MacBook Air")
    static let gemma4_31B = OfferedModel(name: "Gemma 4 31B", repo: "mlx-community/gemma-4-31b-it-4bit",
                                         revision: "696d436c404745a59f30e4939a658162b0a9e57f", size: "18.4 GB",
                                         tested: "Pinned 2026-11-15 (312024d). Debug Chat smoke 2026-11-15, 64 GB Mac Studio: thinking split out, no leaked markers, clock tool, speed helper used.",
                                         fit: "for a Mac Studio")
    static let gemma4 = [gemma4_E4B, gemma4_12B, gemma4_26B_A4B, gemma4_31B]
    // Nemotron 3.5 Lightning: offered from 32 GB, never the one selected. It decodes about 1.8x as fast as
    // Qwen3.8 27B but only answers well with thinking on (it thinks long, often thousands of tokens), and it has no
    // speed helper (the conversion carries no MTP weights). 17 GB of weights, about 22 GB at a 14k-token chat on the
    // Studio; not run on a 32 GB Mac. Its reasoning (after a tool round, or a stray `</think>` with thinking off)
    // is split by Core's inline-reasoning parser.
    static let nemotron = OfferedModel(name: "Nemotron 3.5 Lightning 30B-A3B", repo: "mlx-community/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-4bit",
                                       revision: "55ac8c89261109b36c04371cd3f479a4594208c8", size: "17 GB",
                                       tested: "Pinned 2026-11-16 (4b67fbe). Debug Chat smoke 2026-11-16, 64 GB Mac Studio: thinking, clock and document tools, no speed helper; Quick resume across a relaunch (9,030 tokens restored); about 22 GB peak at 14k tokens. Not run on a 32 GB Mac. Rechecked 2026-11-22 on SDK 329d8bf (mlx-swift 0.33, swift-jinja 3.2.1): debug Chat smoke, thinking split out, clock and document tools.",
                                       fit: "needs a 32 GB Mac or more")
    // Inkling 2 Mini: always thinks; SessionOptions.effort sets its template's reasoning_effort
    // (`InklingEffort`), and `.off` ("none") shortens the thinking but doesn't stop it. Its reasoning arrives inline as
    // <think>, as Nemotron's does. No speed helper yet (its draft head isn't published). 17.0 GB resident, 20.2 GB
    // peak at 13k tokens with the prompt cache on the Studio; not run on a 32 GB Mac.
    static let inkling2Mini = OfferedModel(name: "Inkling 2 Mini", repo: "mlx-community/Inkling-2-Mini-4bit",
                                           revision: "9856dc53edead71405f8348930937c3638ff21a2", size: "17.3 GB",
                                           tested: "Pinned 2026-11-22 (bd9f4a8). Release builds through the SDK, 64 GB Mac Studio: decode 70–74 tok/s; cached follow-up 0.55 s at 13k tokens (prompt cache self-test passes); 18-question quality 1.000 with the cache on (3 seeds), 0.981 off; tool check 8/8; 20.2 GB peak at 13k. Offered at first launch on 32 GB and up from 2026-11-22. Effort (quality, median tokens out, seconds per answer): default 1.000, 1,468, 27.7; none 0.944, 1,102, 20.6; low 0.889, 1,005, 17.5. Not run on a 32 GB Mac.",
                                           fit: "needs a 32 GB Mac or more")
    // Qwen4 35B-A3B (the user's call to offer it, 2026-12-05): a mixture of experts with sparse attention over a
    // 1,048,576-token window; this SDK compacts its chats at 360,000, about 70% of where it first showed strain (a
    // reasoning loop at 516,433 that still answered). 32.2 GB of weights, so 64 GB Macs only: on the 64 GB Studio
    // memory ends a chat near 557,000 tokens. Not run on a smaller Mac.
    static let qwen4 = OfferedModel(name: "Qwen4 35B-A3B", repo: "mlx-community/Qwen4-35B-A3B-4bit",
                                    revision: "8f55c0174eea7d6ee46ccaefdc1b59b219800209", size: "30 GB",
                                    tested: "Pinned 2026-12-05. 64 GB Mac Studio, bench builds: its ladder to 540,853 tokens (53 of 53 facts recalled), its run compacting at 360,000 (431 turns, 3 compactions, none of 66 turns from 288K to 360K strained, 135 of 135 facts); decode 80 tok/s on a short prompt, 45-49 on a 50,000-token one. Not run on a smaller Mac.",
                                    fit: "needs a 64 GB Mac")
    // Liquid's LFM models (the user's call to offer them, 2026-12-06). Offered in Settings › Models › Recommended,
    // never selected at first launch. The two LFM2.5 8B-A1B didn't pass (they forgot
    // the user's facts and their summaries invented some) and aren't offered.
    static let lfm3 = OfferedModel(name: "LFM3 1.7B", repo: "LiquidAI/LFM3-1.7B-MLX-bf16",
                                   revision: "52041852d5b5c59bfe120c075d2744ab97959d91", size: "3.5 GB",
                                   tested: "Pinned 2026-12-06 (measured 2026-12-04). 64 GB Mac Studio, bench builds: ladder clean to 215K (22 of 23 facts), decode 129 to 74 tok/s; compacts at 80,000, the highest band clean in both 200K pair runs (134 of 135 facts in the rerun). Release checks 2026-12-09: prompt cache 0.398 off, 0.574 on, live 8/8; injection eval 0 FAIL, 6 WARN (its baseline). Not run on a smaller Mac.",
                                   fit: "fits a 16 GB Mac")
    static let lfm25_24B = OfferedModel(name: "LFM2.5 24B-A2B (8-bit)", repo: "LiquidAI/LFM2.5-24B-A2B-MLX-8bit",
                                        revision: "67ab417dd02d0c9545802a726df668620eae049d", size: "25.5 GB",
                                        tested: "Pinned 2026-12-06 (measured 2026-12-03/04). 64 GB Mac Studio, bench builds: no strained turn to 104K, facts held to 55K; decode 115 to 79 tok/s, first word 1.5-6 s; 41.6 GB peak at 104K; compacts at 40,000. Always thinks. Release checks 2026-12-09: prompt cache 0.704 off, 0.880 on, live 8/8; injection eval 0 FAIL, 2 WARN. Not run on a smaller Mac.",
                                        fit: "needs a 48 GB Mac or more")
    static let all = [decider, qwen3_8B, qwen3_8_27B_4bit, qwen3_8_27B_8bit, bonsai] + gemma4 + [nemotron, inkling2Mini, qwen4, lfm3, lfm25_24B]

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
    static let mtpHeads = [qwen3_8_27B_4bit.repo: mtpHead4bit, qwen3_8_27B_8bit.repo: mtpHead8bit,
                           qwen4.repo: qwen4Head,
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

    /// Every repo the app downloads, for the revision pins.
    static let pinned = all + mtpHeads.values.filter { !isBuiltIn($0) }

    /// This Mac's memory, in GB.
    static var memoryGB: Int { Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded()) }

    /// The chat models offered on this Mac, one per family, sized by its memory; the first is the one selected (the
    /// user's call, 2026-11-16). Qwen3.8 is the default wherever it fits; on 16 GB it doesn't, so Ternary Bonsai 2.5 (Qwen3.8
    /// at 2 bits, 2026-11-25) is, with Gemma 4 E4B. Nemotron and Inkling 2 Mini (offered since 2026-11-22, the user's
    /// call) need 32 GB or more.
    /// - 16 GB: Ternary Bonsai 2.5; Gemma 4 E4B.
    /// - 24 GB: Qwen3.8 27B 4-bit; Ternary Bonsai 2.5; Gemma 4 12B.
    /// - 32 GB: Qwen3.8 27B 4-bit; Gemma 4 26B-A4B; Nemotron 3.5 Lightning; Inkling 2 Mini.
    /// - 48 GB and up: Qwen3.8 27B 8-bit; Gemma 4 31B; Nemotron 3.5 Lightning; Inkling 2 Mini.
    static func chatChoices(memoryGB: Int = memoryGB) -> [OfferedModel] {
        switch memoryGB {
        case ..<20: [bonsai, gemma4_E4B]
        case ..<32: [qwen3_8_27B_4bit, bonsai, gemma4_12B]
        case ..<48: [qwen3_8_27B_4bit, gemma4_26B_A4B, nemotron, inkling2Mini]
        default: [qwen3_8_27B_8bit, gemma4_31B, nemotron, inkling2Mini]
        }
    }

    /// The least memory each tested chat model needs, in GB (the same tiers as `chatChoices`).
    static let minimumMemoryGB: [String: Int] = [
        gemma4_E4B.repo: 16, bonsai.repo: 16, qwen3_8_27B_4bit.repo: 24, gemma4_12B.repo: 24, gemma4_26B_A4B.repo: 32,
        nemotron.repo: 32, inkling2Mini.repo: 32, qwen3_8_27B_8bit.repo: 48, gemma4_31B.repo: 48, qwen4.repo: 64,
        lfm3.repo: 16, lfm25_24B.repo: 48,
    ]

    /// Repos that only help another model: the speed helpers (pinned ones, and any other MTP head or Gemma
    /// "assistant" drafter on disk) and the tool-picking decider. Not chat models.
    static func isHelper(_ repo: String) -> Bool {
        let lower = repo.lowercased()
        return mtpHeads.values.contains { $0.repo == repo && !isBuiltIn($0) } || repo == decider.repo
            || lower.contains("-mtp") || lower.contains("-assistant-")
    }

    /// Settings › Models' "Recommended for this Mac": every tested chat model that fits this Mac's memory, the
    /// selected default (`chatChoices`) first and then the rest in family order (the user's call, 2026-11-16).
    static func recommended(memoryGB: Int = memoryGB) -> [OfferedModel] {
        let tested = [qwen3_8_27B_4bit, qwen3_8_27B_8bit, bonsai] + gemma4 + [nemotron, inkling2Mini, qwen4, lfm3, lfm25_24B]
        let fitting = tested.filter { (minimumMemoryGB[$0.repo] ?? .max) <= max(memoryGB, 16) }
        let first = chatChoices(memoryGB: memoryGB)
        return first + fitting.filter { model in !first.contains { $0.repo == model.repo } }
    }

    /// The chat model selected for this Mac (the first of `chatChoices`).
    static func chat(memoryGB: Int = memoryGB) -> OfferedModel { chatChoices(memoryGB: memoryGB)[0] }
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
/// Images stays for every model: a chat's history may call readImageText after a switch to one that
/// sees images.
@MainActor
func makePlugins(files: URL, workspace: String?) -> [any ToolPlugin] {
    let all = WorkspaceStore.resolved()
    // With any workspace saved, the Files plug-in stays, over scratch alone when the chat has none:
    // switching a chat to no workspace mid-conversation mustn't take away a tool its history calls
    // (the model calls it again and the turn fails to parse).
    // The open tools package's Calendar, Reminders and Contacts (option groups), with Core's other plug-ins.
    return SystemTools.standard(files: files, workspaces: all.filter { $0.id == workspace }, defaultWorkspace: workspace,
                                filesPlugin: !all.isEmpty, readsImages: true,
                                looker: AppSettings.imageLooker ? ImagesPlugin.onDeviceLooker() : nil)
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
