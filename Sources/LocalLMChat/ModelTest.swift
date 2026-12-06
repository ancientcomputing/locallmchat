import Foundation
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import LocalLMLabSDKInference

/// "Test Selected Model" (Chat menu, Settings › Models): a short check that the chosen model can answer and use
/// tools in this app, for someone trying a new model. Each check sends one message in a throwaway chat that is
/// deleted afterwards, and a watchdog stops a reply that hangs, loops or never ends, which a normal chat
/// waits on for ever. The result is a one-off report; nothing is saved.
///
/// Found by hand before this existed (2026-11-24): Ternary Bonsai 2 27B spun for minutes on "What's on my
/// calendar tomorrow?"; Gemma 4 E4B (bf16) failed every message with "This tokenizer does not have a chat
/// template."
@MainActor
final class ModelTest: ObservableObject {
    enum Check: String, CaseIterable, Identifiable {
        case basic, clock, weather, calendar
        var id: String { rawValue }

        var title: String {
            switch self {
            case .basic: "Basic reply"
            case .clock: "System clock"
            case .weather: "Weather in Tokyo"
            case .calendar: "Calendar"
            }
        }

        var prompt: String {
            switch self {
            case .basic: "Say hello in one short sentence."
            case .clock: "What time is it right now?"
            case .weather: "What's the weather in Tokyo right now?"
            case .calendar: "What's on my calendar tomorrow?"
            }
        }

        /// The tool the check expects the model to call.
        var tool: String? {
            switch self {
            case .basic: nil
            case .clock: "getCurrentTime"
            case .weather: "getWeather"
            case .calendar: "getUpcomingEvents"
            }
        }

        var note: String? {
            switch self {
            case .weather: "Needs the internet: the weather tool asks Open-Meteo."
            case .calendar: "Reads your calendar; macOS may ask for access."
            default: nil
            }
        }
    }

    enum Outcome: Equatable {
        case passed
        case failed(String)
        /// The watchdog stopped the reply.
        case stuck(String)
        case skipped(String)
        /// The model called the tool rightly, but the service behind it didn't answer (Open-Meteo's outages,
        /// 2026-11-24): not the model's fault, and not counted against it.
        case serviceDown(String)

        var label: String {
            switch self {
            case .passed: "Passed"
            case .failed: "Failed"
            case .stuck: "Stuck"
            case .skipped: "Skipped"
            case .serviceDown: "Service down"
            }
        }

        var detail: String? {
            switch self {
            case .passed: nil
            case .failed(let why), .stuck(let why), .skipped(let why), .serviceDown(let why): why
            }
        }
    }

    struct Result: Identifiable {
        let check: Check
        var outcome: Outcome
        var seconds: Double = 0
        var firstOutputSeconds: Double?
        var toolCalls: [String] = []
        var reply = ""
        /// Save Diagnostics: what the check offered and called, the turn's timings, cards and errors.
        var trace: [String] = []
        /// The end of the model's output when the watchdog stopped it (reasoning, then answer).
        var stoppedOutput: String?
        var memory: String?
        var id: Check { check }
    }

    struct Report: Identifiable {
        let id = UUID()
        let model: String
        let date: Date
        var results: [Result]
        var passed: Bool {
            results.allSatisfy { result in
                switch result.outcome {
                case .passed, .skipped, .serviceDown: true
                case .failed, .stuck: false
                }
            }
        }
    }

    /// The watchdog's limits. The first check's first output also waits for the model to load.
    struct Limits {
        var firstOutputLoading: Double = 240
        var firstOutput: Double = 120
        /// No new text, reasoning or tool call for this long.
        var stall: Double = 60
        var turn: Double = 300
        var answerCharacters = 8_000
        var reasoningCharacters = 24_000
        var toolCalls = 5
        /// How long a permission card waits for the person to answer it.
        var permission: Double = 120
    }

    @Published private(set) var isRunning = false
    @Published private(set) var current: Check?
    @Published private(set) var progress = ""
    @Published private(set) var results: [Result] = []
    /// The model `results` and `report` are for (`ModelID.description`); nil before any run.
    @Published private(set) var testedModel: String?
    @Published var report: Report?
    var limits = Limits()

    private var cancelled = false
    /// Called with each progress line (script mode logs them).
    var onProgress: ((String) -> Void)?

    func cancel() { cancelled = true }

    /// A clean slate for the sheet: no results, report or progress from an earlier run. Not while one runs.
    func reset() {
        guard !isRunning else { return }
        results = []
        report = nil
        testedModel = nil
        current = nil
        progress = ""
    }

    /// Runs `checks` on `model` (each in a throwaway chat on that model), then reopens the chat that was open.
    func run(on chat: ChatModel, checks: [Check], model target: ModelID? = nil) async {
        let target = target ?? chat.modelID
        guard !isRunning else { return }
        guard chat.status == .ready else {
            chat.errorMessage = chat.status == .needsModel ? "Download a model first." : "Wait for this reply, or stop it, to test the model."
            return
        }
        isRunning = true
        cancelled = false
        ModelTestDiagnostics.capturing = true
        results = []
        guard chat.isUsable(target) else {
            chat.errorMessage = "\(target.displayName) isn't on this Mac."
            isRunning = false
            ModelTestDiagnostics.capturing = false
            return
        }
        let model = target.description
        testedModel = model
        let previous = chat.currentID
        defer {
            ModelTestDiagnostics.capturing = false
            isRunning = false
            current = nil
            progress = ""
        }
        var loaded = false
        for check in checks {
            if cancelled {
                results.append(Result(check: check, outcome: .skipped("Test cancelled.")))
                continue
            }
            // Nothing else can work if the model can't answer at all.
            if check != .basic, let basic = results.first(where: { $0.check == .basic }), basic.outcome != .passed {
                results.append(Result(check: check, outcome: .skipped("The model couldn't give a basic reply.")))
                continue
            }
            current = check
            var result = await runCheck(check, on: chat, model: target, loading: !loaded)
            loaded = true
            if case .stuck = result.outcome, !(await stopReply(chat)) {
                result.outcome = .stuck((result.outcome.detail ?? "") + " The reply couldn't be stopped; quit and reopen LocalLM Chat.")
                results.append(result)
                for rest in checks.drop(while: { $0 != check }).dropFirst() {
                    results.append(Result(check: rest, outcome: .skipped("The model was still running.")))
                }
                break
            }
            results.append(result)
        }
        if let previous, chat.library.meta(previous) != nil, chat.status != .responding { chat.open(previous) }
        // Reported per check; nothing left over for the window's alert.
        chat.errorMessage = nil
        report = Report(model: model, date: Date(), results: results)
    }

    // MARK: one check

    private func runCheck(_ check: Check, on chat: ChatModel, model: ModelID, loading: Bool) async -> Result {
        var result = Result(check: check, outcome: .passed)
        chat.newConversation(model: model)
        guard let id = chat.currentID else { return Result(check: check, outcome: .failed("Couldn't open a new chat.")) }
        chat.library.update(id, touch: false) { $0.title = "Model test: \(check.title)"; $0.titleIsCustom = true }
        // Each check's chat goes, whatever happened.
        defer { if chat.status != .responding { chat.delete(id) } }
        chat.errorMessage = nil
        let cardsBefore = Set(chat.cards.map(\.id))
        let start = Date()
        say("\(check.title): sending “\(check.prompt)”")
        chat.send(check.prompt, attachments: [])

        if let stuck = await watch(chat, check: check, start: start, loading: loading, result: &result) {
            result.outcome = .stuck(stuck)
            result.seconds = Date().timeIntervalSince(start)
            collect(chat, into: &result)
            return result
        }
        // A permission card (Calendar): the person answers it in the chat; the turn runs again when allowed.
        if let card = chat.cards.first(where: { !cardsBefore.contains($0.id) && !$0.resolved && { if case .permission = $0.kind { true } else { false } }($0) }) {
            say("\(check.title): waiting for you to allow access in the chat…")
            let asked = Date()
            while !cancelled, Date().timeIntervalSince(asked) < limits.permission,
                  chat.cards.first(where: { $0.id == card.id })?.resolved == false, chat.status != .responding {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if chat.status != .responding, chat.cards.first(where: { $0.id == card.id })?.resolved != true {
                result.outcome = .skipped("Access wasn't allowed, so the tool couldn't run.")
                result.seconds = Date().timeIntervalSince(start)
                return result
            }
            let restart = Date()
            if let stuck = await watch(chat, check: check, start: restart, loading: false, result: &result) {
                result.outcome = .stuck(stuck)
                result.seconds = Date().timeIntervalSince(start)
                collect(chat, into: &result)
                return result
            }
        }
        result.seconds = Date().timeIntervalSince(start)
        collect(chat, into: &result)
        result.outcome = judge(check, chat: chat, cardsBefore: cardsBefore, result: result)
        return result
    }

    /// Waits for the reply to end. Returns why it was stopped, or nil when it ended on its own.
    private func watch(_ chat: ChatModel, check: Check, start: Date, loading: Bool, result: inout Result) async -> String? {
        // The send starts the turn; give it a moment to show as responding.
        for _ in 0..<20 where chat.status != .responding { try? await Task.sleep(for: .milliseconds(25)) }
        let entriesBefore = chat.session?.hostTranscript.entries.count ?? 0
        var lastSize = -1
        var lastChange = start
        var lastLoopCheck = start
        let firstLimit = loading ? limits.firstOutputLoading : limits.firstOutput
        while chat.status == .responding {
            if cancelled { return "Test cancelled." }
            let now = Date()
            let transcript = chat.session?.hostTranscript
            let live = transcript?.replyInProgress
            // The model's own entries (reasoning, tool calls, answer); the message just sent isn't output.
            let entries = (transcript?.entries ?? []).dropFirst(entriesBefore).filter { if case .user = $0.content { false } else { true } }
            let calls = entries.filter { if case .toolCall = $0.content { true } else { false } }.count
            let answer = live?.text ?? ""
            let reasoning = live?.reasoning ?? ""
            let size = answer.count + reasoning.count + entries.count * 1_000
            if size != lastSize {
                if lastSize >= 0 || size > 0 {
                    if result.firstOutputSeconds == nil, size > 0 { result.firstOutputSeconds = now.timeIntervalSince(start) }
                    lastChange = now
                }
                lastSize = size
            }
            let elapsed = now.timeIntervalSince(start)
            var reason: String?
            if result.firstOutputSeconds == nil, elapsed > firstLimit {
                reason = "No output after \(Int(firstLimit)) seconds\(loading ? " (including loading the model)" : "")."
            } else if result.firstOutputSeconds != nil, now.timeIntervalSince(lastChange) > limits.stall {
                reason = "Stopped producing output for \(Int(limits.stall)) seconds."
            } else if elapsed > limits.turn {
                reason = "Didn't finish within \(Int(limits.turn / 60)) minutes."
            } else if calls > limits.toolCalls {
                reason = "Called tools \(calls) times without answering."
            } else if answer.count > limits.answerCharacters {
                reason = "Kept writing (\(answer.count) characters) without finishing a short answer."
            } else if reasoning.count > limits.reasoningCharacters {
                reason = "Kept thinking (\(reasoning.count) characters) without answering."
            } else if now.timeIntervalSince(lastLoopCheck) > 2 {
                lastLoopCheck = now
                // The SDK's loop check: the same text back to back, or the same phrases recycled ("But wait…" thinking).
                for text in [answer, reasoning] where text.count > 200 {
                    if let loop = GenerationLoop.find(in: text) {
                        reason = "Repeats itself: \(loop)"
                        break
                    }
                }
            }
            if let reason {
                // Kept before Stop: a stopped reply's text may not survive it.
                var tail: [String] = []
                if !reasoning.isEmpty { tail.append("[reasoning, \(reasoning.count) characters, last 2,000]\n" + String(reasoning.suffix(2_000))) }
                if !answer.isEmpty { tail.append("[answer, \(answer.count) characters, last 2,000]\n" + String(answer.suffix(2_000))) }
                result.stoppedOutput = tail.isEmpty ? "(nothing: no reasoning or answer text had arrived; \(entries.count) tool or other entries)" : tail.joined(separator: "\n")
                return reason
            }
            let phase = result.firstOutputSeconds == nil
                ? (loading ? "loading the model / waiting for the first word" : "waiting for the first word")
                : (calls > 0 && answer.isEmpty ? "calling tools (\(calls))" : (live?.isReasoning == true ? "thinking (\(reasoning.count) chars)" : "writing (\(answer.count) chars)"))
            setProgress("\(check.title): \(phase) · \(Int(elapsed)) s")
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }

    /// Stop, as the Stop button does, then the generator itself (as quitting does). False if it won't stop.
    private func stopReply(_ chat: ChatModel) async -> Bool {
        guard chat.status == .responding else { return true }
        say("Stopping the reply…")
        chat.stop()
        for _ in 0..<100 where chat.status == .responding { try? await Task.sleep(for: .milliseconds(100)) }
        if chat.status == .responding {
            await MLXModelProvider.stopGenerating()
            for _ in 0..<100 where chat.status == .responding { try? await Task.sleep(for: .milliseconds(100)) }
        }
        // The stopped chat is deleted only once the turn has ended.
        if chat.status != .responding, let id = chat.currentID, chat.library.meta(id)?.title.hasPrefix("Model test:") == true { chat.delete(id) }
        return chat.status != .responding
    }

    // MARK: judging

    private func collect(_ chat: ChatModel, into result: inout Result) {
        let memory = ModelTestDiagnostics.footprint()
        result.memory = "\(memory.now) MB footprint, \(memory.peak) MB peak"
        // The Calendar check's events stay out of the diagnostics.
        let personal = result.check == .calendar
        let entries = chat.session?.hostTranscript.entries ?? []
        if let error = chat.errorMessage { result.trace.append("Error shown: \(error)") }
        guard let turn = entries.last?.turn else { result.trace.append("No turn in the transcript."); return }
        result.toolCalls = []
        result.reply = ""
        if let id = chat.currentID, let info = chat.library.meta(id)?.turns[turn] {
            result.trace.append("Tool picker: \(info.matcher), \(Int(info.milliseconds)) ms; offered \(info.offered.isEmpty ? "nothing" : info.offered.joined(separator: ", "))")
            if !info.unavailable.isEmpty { result.trace.append("Unavailable: \(info.unavailable.joined(separator: ", "))") }
            if let requested = info.requested, !requested.isEmpty { result.trace.append("Model asked for tools: \(requested.joined(separator: "; "))") }
            if let first = info.firstTokenMilliseconds { result.trace.append("First token: \(Int(first)) ms") }
            if let total = info.totalMilliseconds { result.trace.append("Whole turn: \(Int(total)) ms") }
            if let room = info.room { result.trace.append("Ran out of room: \(room)") }
        }
        for entry in entries where entry.turn == turn {
            switch entry.content {
            case .toolCall(let record):
                result.toolCalls.append("\(record.tool.name) → \(Self.describe(record.state))")
                let took = record.finishedAt.map { String(format: " in %.1f s", $0.timeIntervalSince(record.startedAt)) } ?? ""
                result.trace.append("Tool call: \(record.tool.name) \(record.argumentsDescription.prefix(400)) → \(Self.describe(record.state))\(took)")
                if let output = record.output {
                    result.trace.append(personal ? "  result: (\(output.count) characters, left out: calendar)" : "  result: \(output.prefix(600).replacingOccurrences(of: "\n", with: " ⏎ "))")
                }
            case .assistant(let text):
                result.reply += text
            case .reasoning(let text):
                result.trace.append(personal ? "Reasoning: \(text.count) characters (left out: calendar)" : "Reasoning (\(text.count) characters, last 1,500):\n" + ModelTestDiagnostics.fence(String(text.suffix(1_500))))
            default: break
            }
        }
        if result.reply.isEmpty, let live = chat.session?.hostTranscript.replyInProgress?.text { result.reply = live }
        if !result.reply.isEmpty {
            result.trace.append(personal ? "Answer: \(result.reply.count) characters (left out: calendar)" : "Answer (\(result.reply.count) characters):\n" + ModelTestDiagnostics.fence(String(result.reply.prefix(3_000))))
        }
        for card in chat.cards where entries.contains(where: { $0.turn == turn }) {
            switch card.kind {
            case .warning(let text): result.trace.append("Warning card:\n" + ModelTestDiagnostics.fence(text))
            case .emptyReply(let empty): result.trace.append("Empty-reply card: \(empty.note) (tool calls \(empty.toolCalls))")
            case .permission(_, let name, let missing): result.trace.append("Permission card: \(name) \(missing.map(\.rawValue))")
            case .notice(let text): result.trace.append("Notice card: \(text)")
            default: break
            }
        }
        if personal { result.stoppedOutput = result.stoppedOutput.map { "(\($0.count) characters, left out: calendar)" } }
    }

    private func judge(_ check: Check, chat: ChatModel, cardsBefore: Set<UUID>, result: Result) -> Outcome {
        // An error the app would have shown in an alert ("This tokenizer does not have a chat template."): reported here instead.
        if let error = chat.errorMessage {
            chat.errorMessage = nil
            return .failed("Error: \(error)")
        }
        let entries = chat.session?.hostTranscript.entries ?? []
        let turn = entries.last?.turn
        let records: [ToolCallRecord] = entries.compactMap { entry in
            guard entry.turn == turn, case .toolCall(let record) = entry.content else { return nil }
            return record
        }
        for card in chat.cards where !cardsBefore.contains(card.id) {
            switch card.kind {
            case .warning(let text): return .failed("The app couldn't read the model's output: \(text.prefix(200))")
            case .emptyReply(let empty): return .failed("Empty reply (\(empty.note)).")
            default: break
            }
        }
        let leaked = ["<|channel>", "<channel|>", "<think>", "</think>", "<|im_start|>", "<|im_end|>", "<tool_call>", "<|eot_id|>"]
            .filter { result.reply.contains($0) }
        if !leaked.isEmpty { return .failed("Control text leaked into the answer: \(leaked.joined(separator: " "))") }
        if let tool = check.tool {
            let calls = records.filter { $0.tool.name == tool }
            // Chat's instructions carry the current date and time, so a model may rightly answer the time from them.
            if check == .clock, calls.isEmpty, Self.statesCurrentHour(result.reply) { return .passed }
            if calls.isEmpty {
                let wasOffered = chat.currentID.flatMap { id in turn.flatMap { chat.library.meta(id)?.turns[$0] } }?.offered.contains { $0.hasSuffix(tool) }
                if wasOffered == false {
                    return .failed("The tool picker didn't offer \(tool) for this message (check Settings › Tool Sources), so the model couldn't use it.")
                }
                let other = records.map(\.tool.name)
                return .failed(other.isEmpty ? "Answered without calling \(tool)." : "Called \(other.joined(separator: ", ")) instead of \(tool).")
            }
            // A call worked when it finished with a result that isn't an error ("Error: …" is how a tool reports one).
            let worked = calls.contains { $0.state == .finished && !Self.isErrorResult($0.output) }
            if !worked {
                let problems = calls.map { call in call.state == .finished ? (call.output ?? "no result") : Self.describe(call.state) }
                if problems.contains(where: Self.isOutage) {
                    return .serviceDown("The model called \(tool) correctly, but the service behind it didn't answer: "
                                        + "\(problems.first(where: Self.isOutage)!.prefix(200)). Not counted against the model; try again later.")
                }
                return .failed("\(tool) didn't succeed: \(problems.joined(separator: "; ").prefix(300)).")
            }
        }
        let reply = result.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if reply.isEmpty { return .failed("No answer after \(check.tool.map { "calling \($0)" } ?? "the message").") }
        if check == .clock, !reply.contains(where: \.isNumber) { return .failed("The answer doesn't give a time.") }
        return .passed
    }

    // MARK: helpers

    /// A tool's result that reports an error rather than an answer.
    static func isErrorResult(_ output: String?) -> Bool {
        output?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("Error:") ?? false
    }

    /// An error that says a service didn't answer (timed out, couldn't be reached, a server error), not that the call
    /// was wrong.
    static func isOutage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["didn't respond", "did not respond", "couldn't reach", "could not reach", "timed out", "time out",
                "http 5", "network connection", "not connected to the internet", "service unavailable"]
            .contains { lower.contains($0) }
    }

    /// Whether `text` gives the current hour (or the one either side) as a time, in 12- or 24-hour form ("6:41", "18:41").
    static func statesCurrentHour(_ text: String, now: Date = Date()) -> Bool {
        let hour = Calendar.current.component(.hour, from: now)
        var hours = Set<Int>()
        for offset in [-1, 0, 1] {
            let h = (hour + offset + 24) % 24
            hours.insert(h)
            hours.insert(h % 12 == 0 ? 12 : h % 12)
        }
        let times = text.matches(of: /\b(\d{1,2}):\d{2}\b/).compactMap { Int($0.output.1) }
        return times.contains { hours.contains($0) }
    }

    private static func describe(_ state: ToolCallRecord.State) -> String {
        switch state {
        case .finished: "finished"
        case .running: "still running"
        case .awaitingApproval: "waiting for approval"
        case .failed(let reason): "failed: \(reason)"
        case .denied(let reason): "denied: \(reason)"
        @unknown default: "\(state)"
        }
    }

    /// A unit of text the end of `text` repeats back to back (`GenerationLoop.repeatingUnit`, in the SDK now).
    nonisolated static func repeatingUnit(_ text: String) -> String? { GenerationLoop.repeatingUnit(text) }

    private func say(_ line: String) {
        progress = line
        onProgress?(line)
    }

    private var lastLogged = Date.distantPast
    private func setProgress(_ line: String) {
        progress = line
        // Script mode's log gets one heartbeat every 10 seconds, not every half second.
        if Date().timeIntervalSince(lastLogged) >= 10 { lastLogged = Date(); onProgress?(line) }
    }
}
