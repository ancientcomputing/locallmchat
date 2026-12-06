import Darwin
import Foundation
import LocalLMLabSDKCore

/// "Save Diagnostics…" on the model test's report: one text file a person can attach when a model fails, with
/// what we need to see why (the Mac, the model's files, the settings, and per check the tools offered and called,
/// timings, memory, and the model's last output when the watchdog stopped it). Nothing is sent anywhere: the
/// person saves the file and chooses whether to share it. The Calendar check's events (tool results, reply,
/// reasoning) are left out.
enum ModelTestDiagnostics {
    /// While a model test runs, the parser's refusal and the model's raw text go in the warning card (as in
    /// developer mode), so the report can carry them. The test's prompts are ours; nothing personal is in them.
    nonisolated(unsafe) static var capturing = false

    @MainActor
    static func text(_ report: ModelTest.Report, chat: ChatModel, modelName: String) -> String {
        var lines: [String] = []
        lines.append("LocalLM Chat model test diagnostics")
        lines.append("Model: \(modelName) (\(report.model))")
        lines.append("Run: \(report.date.formatted(.iso8601))")
        lines.append("Verdict: \(report.passed ? "passed" : "problems")")
        lines.append("")
        lines.append("## This Mac")
        let bundle = Bundle.main.infoDictionary
        lines.append("App: \(bundle?["CFBundleShortVersionString"] as? String ?? "?") (\(bundle?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("SDK: \(LocalLMLabSDKVersion.current)")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Mac: \(sysctl("hw.model") ?? "?"), \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB memory, \(ProcessInfo.processInfo.activeProcessorCount) cores")
        lines.append("Memory now: \(footprint().now) MB footprint, \(footprint().peak) MB peak this launch")
        lines.append("")
        lines.append("## Settings")
        lines.append("Thinking: \(AppSettings.thinking) · speed helper: \(AppSettings.mtp) · prompt lookup: \(AppSettings.promptLookup)")
        lines.append("Tool picker: \(AppSettings.toolPicker.rawValue) (active: \(chat.pickerStatus)) · tools per message: \(AppSettings.maxTools)")
        lines.append("Quick resume: \(AppSettings.diskCache) · developer mode: \(AppSettings.developer)")
        lines.append("")
        lines.append("## Model files")
        lines.append(contentsOf: modelFiles(ModelID(report.model) ?? chat.modelID))
        lines.append("")
        for result in report.results {
            lines.append("## \(result.check.title): \(result.outcome.label.uppercased())")
            lines.append("Prompt: \(result.check.prompt)")
            if let detail = result.outcome.detail { lines.append("Why: \(detail)") }
            if result.seconds > 0 {
                lines.append("Time: \(String(format: "%.1f", result.seconds)) s; first output \(result.firstOutputSeconds.map { String(format: "%.1f s", $0) } ?? "none")")
            }
            if let memory = result.memory { lines.append("Memory after: \(memory)") }
            lines.append(contentsOf: result.trace)
            if let tail = result.stoppedOutput {
                lines.append("Last output when stopped (end of it, as the model wrote it):")
                lines.append(fence(tail))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func fence(_ text: String) -> String { "```\n\(text)\n```" }

    // MARK: the model's files

    /// Where the model's weights are: the SDK's order (HF_HUB_CACHE, HF_HOME/hub, ~/.cache/huggingface/hub, or
    /// Library/Caches inside the sandbox), with development builds' override first.
    static func modelFolder(_ repo: String) -> URL? {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        var roots: [URL] = []
        #if DEBUG
        if let override = env["LOCALLMCHAT_MODEL_CACHE"] { roots.append(URL(fileURLWithPath: override)) }
        #endif
        if let hub = env["HF_HUB_CACHE"] { roots.append(URL(fileURLWithPath: hub)) }
        if let hf = env["HF_HOME"] { roots.append(URL(fileURLWithPath: hf).appendingPathComponent("hub")) }
        roots.append(home.appendingPathComponent(".cache/huggingface/hub"))
        roots.append(home.appendingPathComponent("Library/Caches/huggingface/hub"))
        let name = "models--" + repo.replacingOccurrences(of: "/", with: "--")
        return roots.map { $0.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func modelFiles(_ model: ModelID) -> [String] {
        guard model.scheme == "mlx" else { return ["Not an MLX model (\(model.scheme)); no files to read."] }
        guard let folder = modelFolder(model.rest) else { return ["Model folder not found for \(model.rest)."] }
        let snapshots = folder.appendingPathComponent("snapshots")
        let revisions = (try? FileManager.default.contentsOfDirectory(atPath: snapshots.path))?.filter { !$0.hasPrefix(".") }.sorted() ?? []
        var lines = ["Revisions on disk: \(revisions.isEmpty ? "none" : revisions.joined(separator: ", "))"]
        guard let revision = revisions.last else { return lines }
        let snapshot = snapshots.appendingPathComponent(revision)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: snapshot.path))?.sorted() ?? []
        lines.append("Files: \(files.joined(separator: ", "))")
        func json(_ name: String) -> [String: Any]? {
            guard let data = try? Data(contentsOf: snapshot.appendingPathComponent(name)) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        if let config = json("config.json") {
            let text = config["text_config"] as? [String: Any]
            func value(_ key: String) -> Any? { config[key] ?? text?[key] }
            var facts: [String] = []
            for key in ["model_type", "architectures", "num_hidden_layers", "hidden_size", "vocab_size", "max_position_embeddings", "tie_word_embeddings"] {
                if let v = value(key) { facts.append("\(key)=\(compact(v))") }
            }
            if let quantization = config["quantization"] ?? config["quantization_config"] { facts.append("quantization=\(compact(quantization))") }
            if let eos = value("eos_token_id") { facts.append("eos_token_id=\(compact(eos))") }
            lines.append("config.json: \(facts.joined(separator: " · "))")
        } else {
            lines.append("config.json: missing or unreadable")
        }
        let tokenizerConfig = json("tokenizer_config.json")
        var templates: [String] = []
        if tokenizerConfig?["chat_template"] != nil { templates.append("tokenizer_config.json") }
        for name in ["chat_template.jinja", "chat_template.json"] where files.contains(name) { templates.append(name) }
        lines.append("Chat template: \(templates.isEmpty ? "NONE FOUND (the app can't format messages for this model)" : templates.joined(separator: ", "))")
        if let tokenizerConfig {
            let facts = ["tokenizer_class", "eos_token", "bos_token", "pad_token"].compactMap { key in tokenizerConfig[key].map { "\(key)=\(compact($0))" } }
            lines.append("tokenizer_config.json: \(facts.joined(separator: " · "))")
        }
        return lines
    }

    private static func compact(_ value: Any) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) {
            return text.count > 200 ? String(text.prefix(200)) + "…" : text
        }
        return "\(value)"
    }

    // MARK: this Mac

    static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// The app's memory footprint (what Activity Monitor shows), now and its peak, in MB.
    static func footprint() -> (now: Int, peak: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Int(info.phys_footprint / 1_048_576), Int(info.ledger_phys_footprint_peak / 1_048_576))
    }
}
