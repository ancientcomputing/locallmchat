import LocalLMLabSDKCore
import LocalLMLabSDKInference
import SwiftUI

// The status lights under the message box, for everyone (it's part of the fun: the model runs
// green on your Mac): memory, how much of the chat the last reply could reuse, and Quick resume
// (the prompt cache's disk tier) when it's on. Each light opens a popover that says what it means in plain words, then the
// numbers. The SDK reports facts (`MLXModelProvider.memoryStatus()`, `promptCacheStats`); what
// counts as green, amber or grey, and the wording, are decided here. Developer mode adds token
// counts.

/// Polls the SDK's memory and prompt-cache facts while the strip is on screen, and measures the
/// prompt reuse of each reply from the cache's counters before and after it.
@MainActor
final class StatusMonitor: ObservableObject {
    @Published private(set) var memory: MLXMemoryStatus?
    @Published private(set) var cache = MLXModelProvider.promptCacheStats
    /// The last reply's prompt tokens: restored from the cache, and computed (prefilled).
    @Published private(set) var lastReply: (restored: Int, computed: Int)?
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
        lastReply = (after.restoredTokens - before.restoredTokens, after.processedTokens - before.processedTokens)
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
                if monitor.cache.diskBudgetBytes > 0 {
                    let disk = diskState
                    StatusLight(title: "Quick resume", state: disk) { DiskDetail(state: disk, cache: monitor.cache, developer: developer) }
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

    /// Green when the last reply reused at least 80% of the conversation from the cache, amber
    /// when some of it, grey when none (a new conversation), before any reply, or while paused.
    private var reuseState: StatusState {
        if monitor.cache.memoryPressure == .critical { return StatusState(.unknown, "Paused while memory is tight") }
        guard let reply = monitor.lastReply, reply.restored + reply.computed > 0 else {
            return StatusState(.unknown, "Send a message to see this")
        }
        let fraction = Double(reply.restored) / Double(reply.restored + reply.computed)
        if fraction >= 0.8 { return StatusState(.good, "Remembering this chat: replies start faster") }
        if fraction > 0 { return StatusState(.caution, "Remembered part of this chat") }
        return StatusState(.unknown, "A new chat: nothing to remember yet")
    }

    /// Green normally; amber while critical memory pressure pauses it.
    private var diskState: StatusState {
        monitor.cache.memoryPressure == .critical ? StatusState(.caution, "Paused while your Mac is short on memory.")
            : StatusState(.good, "On: your chats pick up instantly, even after you reopen the app.")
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
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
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
            Text("Remembered chats in memory: \(gigabytes(memory.promptCacheBytes)) of \(gigabytes(memory.promptCacheBudgetBytes))").foregroundStyle(.secondary)
            if !memory.loadedModels.isEmpty {
                Text("Loaded: \(memory.loadedModels.map { $0.split(separator: "/").last.map(String.init) ?? $0 }.joined(separator: ", "))")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func explanation(_ pressure: MLXMemoryPressure) -> String {
        switch pressure {
        case .normal: "The model and the chats it remembers fit comfortably in memory."
        case .warning: "Other apps need memory too, so the app has let go of the chats it kept in memory. Replies still work; the next one may take a little longer to start."
        case .critical: "Your Mac is short of memory. Remembering chats is paused until it eases; closing other apps helps."
        @unknown default: "macOS memory pressure: \(pressure.rawValue)."
        }
    }
}

private struct ReuseDetail: View {
    let state: StatusState
    let lastReply: (restored: Int, computed: Int)?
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
    }
}

private struct DiskDetail: View {
    let state: StatusState
    let cache: MLXPromptCacheStats
    let developer: Bool

    var body: some View {
        Divider()
        Text("Using \(String(format: "%.1f", Double(cache.diskBytes) / 1e9)) of \(Double(cache.diskBudgetBytes / 100_000_000) / 10, format: .number) GB of disk space on this Mac, encrypted. Clear it in Settings › Privacy.")
            .fixedSize(horizontal: false, vertical: true)
        if developer {
            Text("\(cache.diskEntries) saved · since launch \(cache.diskLoads) read back, \(cache.diskWrites) written").foregroundStyle(.secondary)
        }
    }
}
