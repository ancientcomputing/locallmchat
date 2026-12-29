import AppKit
import LocalLMLabSDKCore

// Local (stdio) MCP servers run programs on this Mac, so the user is asked before each start and before
// each call to their tools. They run until the app quits (ChatModel stops them then): a running one costs no
// context, since a turn gets only the tools picked for it.

/// The servers that are local, kept current from the server list, for `LocalServerAskingAuthorizer`
/// (which runs off the main actor).
final class LocalServerIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<MCPServerID> = []

    func set(_ ids: Set<MCPServerID>) { lock.withLock { self.ids = ids } }
    func contains(_ id: MCPServerID) -> Bool { lock.withLock { ids.contains(id) } }
}

/// Every call to a local server's tools asks the user, read-only tools and trusted servers included:
/// the call goes on with an always-ask approval in place of the server's own.
struct LocalServerAskingAuthorizer: ToolCallAuthorizer {
    let base: any ToolCallAuthorizer
    let local: LocalServerIDs

    func authorize(_ call: PendingToolCall) async -> ToolCallDecision { await verdict(for: call).decision }

    /// Forwarded with who decided, so the audit trail says "the user" rather than "a custom authorizer".
    func verdict(for call: PendingToolCall) async -> ToolCallVerdict {
        guard case .mcp(let id, _) = call.origin, local.contains(id) else { return await base.verdict(for: call) }
        return await base.verdict(for: PendingToolCall(
            toolName: call.toolName, arguments: call.arguments, argumentsDescription: call.argumentsDescription,
            origin: call.origin, impact: call.impact, initiator: call.initiator,
            serverApproval: .ask(atOrAbove: .read, by: .user),
            impactReason: call.impactReason, requiresUser: call.requiresUser, warnings: call.warnings))
    }
}

enum LocalServerStartPrompt {
    /// Asks before a local server starts. Adding one doesn't ask: the user just clicked Add.
    @MainActor static func ask(_ start: MCPLocalServerStart) async -> Bool {
        if start.reason == .adding { return true }
        let alert = NSAlert()
        alert.messageText = start.reason == .afterCrash ? "Start \(start.displayName) again?" : "Start \(start.displayName)?"
        let names = start.launch.environmentNames
        let runs = "It runs `\(start.launch.displayLine)` on this Mac"
            + (names.isEmpty ? "." : ", with \(names.joined(separator: ", ")) set.")
        alert.informativeText = switch start.reason {
        case .afterCrash:
            "\(start.displayName) stopped unexpectedly\(start.recentCrashes > 1 ? " (\(start.recentCrashes) times lately)" : ""). \(runs)"
        default: runs
        }
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Don't Start")
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return alert.runModal() == .alertFirstButtonReturn }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// The confirmation's note for a call to a local server: no "Always allow" or "Trust", since every
    /// call asks.
    @MainActor static func callNote(server name: String, launch: MCPStdioLaunch) -> String {
        "\(name) is a program on this Mac (`\(launch.displayLine)`), so every call to it asks."
    }
}
