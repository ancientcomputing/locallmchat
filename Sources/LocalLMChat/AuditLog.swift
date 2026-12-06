import Foundation
import LocalLMLabSDKCore

// The app's security audit trail ("the audit stream").
//
// Everything the SDK reports on `lab.audit` is written here as it happens: each tool call as it reaches the
// gate (who asked — the model, a widget, this app — and what it was rated and why), the decision and who made
// it (a standing approval, the user, a policy, or the fail-closed default), how the call ended; every change to a
// server's trust, approvals and exclusions; servers added and removed; drift found, accepted or rejected; each
// widget shown and whether it changed since the user saw it. The SDK guarantees nothing security-relevant
// happens without an entry, so the app's only job is to subscribe once and write every entry — never filter.
//
// Format: one JSON object per line (`sequence`, `at` in ISO 8601, `event`), in
// ~/Library/Application Support/LocalLMChat/Audit/security-audit.jsonl. Nothing is edited in place; at
// `rotateAt` bytes the file becomes security-audit.previous.jsonl and a new one starts. A business app with a
// compliance requirement would send the same entries to its own store, the same way.
@MainActor
final class AuditLog {
    private let audit: SecurityAudit
    private let writer: Writer
    private var task: Task<Void, Never>?

    init(audit: SecurityAudit, directory: URL, rotateAt: Int = 20_000_000) {
        self.audit = audit
        self.writer = Writer(directory: directory, rotateAt: rotateAt)
    }

    /// Where the trail is (Settings › Privacy › Show Audit Log).
    var fileURL: URL { writer.fileURL }

    /// Subscribes: every entry from now on is written, in order, off the main actor.
    func start() {
        guard task == nil else { return }
        let stream = audit.events()
        let writer = writer
        task = Task.detached(priority: .utility) {
            for await entry in stream { await writer.append(entry) }
        }
    }

    /// Appends entries one JSON line each, creating the folder and rotating the file.
    actor Writer {
        nonisolated let fileURL: URL
        private let previousURL: URL
        private let rotateAt: Int
        private var handle: FileHandle?
        private let encoder: JSONEncoder = {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return encoder
        }()

        init(directory: URL, rotateAt: Int) {
            fileURL = directory.appendingPathComponent("security-audit.jsonl")
            previousURL = directory.appendingPathComponent("security-audit.previous.jsonl")
            self.rotateAt = rotateAt
        }

        func append(_ entry: SecurityAuditEntry) {
            guard var line = try? encoder.encode(entry) else { return }
            line.append(0x0A)
            do {
                try rotateIfNeeded()
                if handle == nil { handle = try open() }
                try handle?.write(contentsOf: line)
            } catch {
                // A full disk or a removed folder: try again from scratch on the next entry.
                handle = nil
            }
        }

        private func open() throws -> FileHandle {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            try handle.seekToEnd()
            return handle
        }

        private func rotateIfNeeded() throws {
            guard let size = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int, size >= rotateAt else { return }
            try handle?.close()
            handle = nil
            if FileManager.default.fileExists(atPath: previousURL.path) { try FileManager.default.removeItem(at: previousURL) }
            try FileManager.default.moveItem(at: fileURL, to: previousURL)
        }
    }
}
