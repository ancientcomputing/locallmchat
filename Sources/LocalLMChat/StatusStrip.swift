import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

// The status lights under the message box, for everyone (it's part of the fun: the model runs
// green on your Mac): memory, and how much of the chat the last reply could reuse. Each light opens a popover that
// says what it means in plain words, then the numbers. The SDK reports facts (`MLXModelProvider.memoryStatus()`,
// `promptCacheStats`); what counts as green, amber or grey, and the wording, are decided here. Developer mode adds
// token counts.
//
// Wording (2026-12-09): amber only when something is actually held back (memory pressure), never for a normal state
// such as a new chat or a partly reused one; grey isn't "off". The reused chat is "already read", never "remembered":
// "remember" reads as the assistant keeping facts about the user, and Settings' "Remember conversations" is the chat
// history. Quick resume (the prompt cache's disk tier) has no light of its own: it was green whenever the setting
// was on, which says nothing about this chat; the Faster replies popover says when it's on and when a reply was
// picked up from it.

/// Polls the SDK's memory and prompt-cache facts while the strip is on screen, and measures the
/// prompt reuse of each reply from the cache's counters before and after it.
@MainActor
final class StatusMonitor: ObservableObject {
    @Published private(set) var memory: MLXMemoryStatus?
    @Published private(set) var cache = MLXModelProvider.promptCacheStats
    /// The last reply's prompt tokens: restored from the cache, and computed (prefilled); and whether the cache read
    /// part of it back from Quick resume's copy on disk.
    @Published private(set) var lastReply: (restored: Int, computed: Int, fromDisk: Bool)?
    private var beforeReply: MLXPromptCacheStats?

    func poll() async {
        while !Task.isCancelled {
            let status = await MLXModelProvider.memoryStatus()
            if status != memory { memory = status }
            let stats = MLXModelProvider.promptCacheStats
            if stats != cache { cache = stats }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    func replyStarted() {
        beforeReply = MLXModelProvider.promptCacheStats
    }

    func replyEnded() {
        guard let before = beforeReply else { return }
        let after = MLXModelProvider.promptCacheStats
        lastReply = (after.restoredTokens - before.restoredTokens, after.processedTokens - before.processedTokens,
                     after.diskLoads > before.diskLoads)
        cache = after
        beforeReply = nil
    }
}

struct StatusStrip: View {
    @ObservedObject var chat: ChatModel
    @StateObject private var monitor = StatusMonitor()
    @AppStorage(AppSettings.developerKey) private var developer = false

    var body: some View {
        HStack(spacing: 12) {
            if chat.modelID.scheme == "mlx" {
                let memory = memoryState
                StatusLight(title: "Memory", state: memory) {
                    MemoryDetail(state: memory, memory: monitor.memory)
                }
                let reuse = reuseState
                StatusLight(title: "Faster replies", state: reuse) {
                    ReuseDetail(state: reuse, lastReply: monitor.lastReply, cache: monitor.cache,
                                summary: chat.promptCacheSummary, developer: developer)
                }
            }
        }
        .task { await monitor.poll() }
        .onChange(of: chat.status) { old, new in
            if new == .responding { monitor.replyStarted() } else if old == .responding { monitor.replyEnded() }
        }
    }

    /// Green while macOS reports normal pressure and the app holds under 90% of the GPU's share;
    /// amber at warning pressure (the cache lets go of what it holds in memory) or close to the
    /// limit; red at critical (the cache pauses).
    private var memoryState: StatusState {
        guard let memory = monitor.memory else { return StatusState(.unknown, "Checking memory…") }
        switch memory.memoryPressure {
        case .critical: return StatusState(.bad, "Memory is very tight")
        case .warning: return StatusState(.caution, "Memory is getting tight")
        case .normal:
            return memory.usedFraction >= 0.9 ? StatusState(.caution, "Close to this Mac's limit")
                : StatusState(.good, "Running great on this Mac")
        @unknown default: return StatusState(.unknown, "Memory: \(memory.memoryPressure.rawValue)")
        }
    }

    /// Green when the last reply reused any of the conversation from the cache (a partly reused one is normal: the
    /// tools offered changed, or the chat was edited); grey before any reply and when it read the whole chat (a new
    /// chat, or one the cache no longer held), which isn't a fault; amber only while memory pressure pauses it.
    private var reuseState: StatusState {
        if monitor.cache.memoryPressure == .critical { return StatusState(.caution, "Paused while your Mac is short on memory") }
        guard let reply = monitor.lastReply, reply.restored + reply.computed > 0 else {
            return StatusState(.unknown, "Gets faster as you chat")
        }
        if reply.restored > 0 {
            return StatusState(.good, reply.fromDisk ? "Picked up from the saved copy: this reply started sooner"
                                                     : "Already read this chat: replies start sooner")
        }
        return StatusState(.unknown, "Read the whole chat this time; the next reply starts sooner")
    }
}

enum StatusLevel {
    case good, caution, bad, unknown

    var color: Color {
        switch self {
        case .good: .green
        case .caution: .orange
        case .bad: .red
        case .unknown: .gray.opacity(0.5)
        }
    }
}

/// A light's colour and what it means, in a sentence.
struct StatusState {
    let level: StatusLevel
    let headline: String
    init(_ level: StatusLevel, _ headline: String) {
        self.level = level
        self.headline = headline
    }
}

/// A coloured dot and a word; hovering shows the headline, a click the detail.
private struct StatusLight<Detail: View>: View {
    let title: String
    let state: StatusState
    @ViewBuilder let detail: () -> Detail
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 5) {
                Circle().fill(state.level.color).frame(width: 8, height: 8)
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.headline)
        .popover(isPresented: $showing, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(state.level.color).frame(width: 10, height: 10)
                    Text(state.headline).font(.headline)
                }
                detail()
            }
            .font(.callout)
            .padding(14)
            .frame(width: 320, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel("\(title): \(state.headline)")
        .accessibilityHint("Shows details")
    }
}

private func gigabytes(_ bytes: Int64) -> String {
    String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
}

private struct MemoryDetail: View {
    let state: StatusState
    let memory: MLXMemoryStatus?

    var body: some View {
        if let memory {
            Text(explanation(memory.memoryPressure)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Using \(gigabytes(memory.activeBytes + memory.bufferCacheBytes)) of the \(gigabytes(memory.gpuLimitBytes)) of memory this Mac lets the model use (\(Int(memory.usedFraction * 100))%)")
                .fixedSize(horizontal: false, vertical: true)
            Text("Most memory during the last reply: \(gigabytes(memory.peakBytes))").foregroundStyle(.secondary)
            Text("Chats already read, kept in memory: \(gigabytes(memory.promptCacheBytes)) of \(gigabytes(memory.promptCacheBudgetBytes))").foregroundStyle(.secondary)
            if !memory.loadedModels.isEmpty {
                Text("Loaded: \(memory.loadedModels.map(loadedName).joined(separator: ", "))")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// An offered model's own name and its bits ("Mistral 5 Nano 95B-A7B Preview · 4-bit"); any other's repo name.
    private func loadedName(_ repo: String) -> String {
        if let offered = OfferedModels.all.first(where: { $0.repo == repo }) { return offered.id.shortName }
        return repo.split(separator: "/").last.map(String.init) ?? repo
    }

    private func explanation(_ pressure: MLXMemoryPressure) -> String {
        switch pressure {
        case .normal: "The model and the chats it has already read fit comfortably in memory."
        case .warning: "Other apps need memory too, so the app has let go of the chats it kept in memory. Replies still work; the next one may take a little longer to start."
        case .critical: "Your Mac is short of memory. Keeping chats already read is paused until it eases; closing other apps helps."
        @unknown default: "macOS memory pressure: \(pressure.rawValue)."
        }
    }
}

private struct ReuseDetail: View {
    let state: StatusState
    let lastReply: (restored: Int, computed: Int, fromDisk: Bool)?
    let cache: MLXPromptCacheStats
    let summary: String
    let developer: Bool

    var body: some View {
        Text("The app keeps the conversation the model has already read, so a follow-up only reads what's new and the reply starts sooner.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Divider()
        if let reply = lastReply, reply.restored + reply.computed > 0 {
            let total = reply.restored + reply.computed
            Text("Last reply: \(reply.restored * 100 / total)% of the conversation was already read")
            if developer {
                Text("\(reply.restored.formatted()) of \(total.formatted()) prompt tokens restored").foregroundStyle(.secondary)
            }
        }
        if cache.lookups > 0 {
            Text("Since the app opened: \(Int(cache.tokenHitRate * 100))% reused").foregroundStyle(.secondary)
        }
        if developer, cache.evictions > 0 {
            Text("\(cache.evictions) saved prompts dropped to stay within the budget").foregroundStyle(.secondary)
        }
        Text(summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if cache.diskBudgetBytes > 0 {
            Divider()
            Text("Quick resume is on: an encrypted copy is saved on this Mac, so a chat you reopen after a relaunch starts sooner.")
                .fixedSize(horizontal: false, vertical: true)
            if let reply = lastReply, reply.fromDisk {
                Text("The last reply was picked up from that copy.").foregroundStyle(.secondary)
            }
            Text("Using \(String(format: "%.1f", Double(cache.diskBytes) / 1e9)) of \(Double(cache.diskBudgetBytes / 100_000_000) / 10, format: .number) GB of disk space. Clear it in Settings › Privacy.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if developer {
                Text("\(cache.diskEntries) saved · since launch \(cache.diskLoads) read back, \(cache.diskWrites) written").foregroundStyle(.secondary)
            }
        }
    }
}
