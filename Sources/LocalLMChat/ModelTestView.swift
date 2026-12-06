import AppKit
import UniformTypeIdentifiers
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import SwiftUI

/// The "Test Selected Model" sheet: choose the checks, watch them run, read the report (ModelTest).
struct ModelTestView: View {
    @ObservedObject var chat: ChatModel
    @ObservedObject var test: ModelTest
    @AppStorage("modelTestCalendar") private var includeCalendar = false
    @Environment(\.dismiss) private var dismiss

    private var modelName: String {
        OfferedModels.all.first { $0.id == chat.modelTestTarget }?.name ?? chat.modelTestTarget.rest
    }

    /// Results and a report show only under the model they were run on.
    private var isForThisModel: Bool { test.testedModel == nil || test.testedModel == chat.modelTestTarget.description }

    private var shownReport: ModelTest.Report? { isForThisModel ? test.report : nil }

    private var checks: [ModelTest.Check] {
        [.basic, .clock, .weather] + (includeCalendar ? [.calendar] : [])
    }

    /// A permission card the running check is waiting on: answered here, since the sheet covers the chat.
    private var pendingPermission: ChatCard? {
        guard test.isRunning else { return nil }
        return chat.cards.last { card in
            if case .permission = card.kind { !card.resolved } else { false }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Test \(modelName)").font(.title2.bold())
            Text("Sends a few short messages, each in a new chat that's deleted afterwards, to see whether this model answers and uses tools in LocalLM Chat. A reply that hangs, repeats itself or never ends is stopped and reported.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let report = shownReport, !test.isRunning {
                reportView(report)
            } else {
                checklist
            }

            HStack {
                if test.isRunning {
                    ProgressView().controlSize(.small)
                    Text(test.progress).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if test.isRunning {
                    Button("Cancel") { test.cancel() }
                } else {
                    if let report = shownReport {
                        Button("Copy Report") { copy(report) }
                        Button("Save Diagnostics…") { saveDiagnostics(report) }
                            .help("A text file with what we need to see why a model fails: this Mac, the model's files, settings, and each check's tools, timings and output. Your calendar's events are left out. Nothing is sent; you choose whether to share it.")
                        Button("Test Again") { test.reset(); start() }
                    }
                    Button(shownReport == nil ? "Cancel" : "Done") { test.reset(); dismiss() }
                        .keyboardShortcut(shownReport == nil ? .cancelAction : .defaultAction)
                    if shownReport == nil {
                        Button("Start Test") { start() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(chat.status != .ready)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(test.isRunning)
        // Each opening starts clean; a run still going (the sheet closed some other way) is shown as it is.
        .onAppear { test.reset() }
        // Another model chosen (Settings) while the sheet is open: its results aren't this one's.
        .onChange(of: chat.modelTestTarget) { _, _ in test.reset() }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ModelTest.Check.allCases) { check in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    statusIcon(for: check)
                    VStack(alignment: .leading, spacing: 2) {
                        if check == .calendar {
                            Toggle(isOn: $includeCalendar) { Text(check.title) }
                                .disabled(test.isRunning)
                        } else {
                            Text(check.title)
                        }
                        Text("“\(check.prompt)”" + (check.note.map { " · \($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let card = pendingPermission {
                GroupBox {
                    HStack {
                        Text("The model asked to use something macOS protects (such as your calendar). Allow it to continue, or the check is skipped.")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Allow") { Task { await chat.allow(card) } }
                    }
                }
            }
            if chat.status == .responding && !test.isRunning {
                Text("A reply is running in the open chat. Wait for it, or stop it, to start the test.")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for check: ModelTest.Check) -> some View {
        if isForThisModel, let result = test.results.first(where: { $0.check == check }) {
            icon(result.outcome)
        } else if test.current == check {
            ProgressView().controlSize(.mini).frame(width: 16)
        } else if check == .calendar && !includeCalendar {
            Image(systemName: "minus.circle").foregroundStyle(.tertiary).frame(width: 16)
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary).frame(width: 16)
        }
    }

    private func icon(_ outcome: ModelTest.Outcome) -> some View {
        let (name, color): (String, Color) = switch outcome {
        case .passed: ("checkmark.circle.fill", .green)
        case .failed: ("xmark.circle.fill", .red)
        case .stuck: ("exclamationmark.octagon.fill", .orange)
        case .skipped: ("minus.circle", .secondary)
        case .serviceDown: ("wifi.exclamationmark", .yellow)
        }
        return Image(systemName: name).foregroundStyle(color).frame(width: 16)
    }

    private func reportView(_ report: ModelTest.Report) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let serviceDown = report.results.contains { if case .serviceDown = $0.outcome { true } else { false } }
            Label(!report.passed ? "\(modelName) has problems in LocalLM Chat."
                  : serviceDown ? "\(modelName) passed, but a service a tool needs didn't answer." : "\(modelName) passed every check.",
                  systemImage: report.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(report.passed ? .green : .orange)
                .font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(report.results, id: \.check) { result in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            icon(result.outcome)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(result.check.title).bold()
                                    Text(result.outcome.label).foregroundStyle(.secondary)
                                    Spacer()
                                    if result.seconds > 0 { Text(timing(result)).font(.caption).foregroundStyle(.secondary) }
                                }
                                if let detail = result.outcome.detail { Text(detail).font(.callout) }
                                if !result.toolCalls.isEmpty {
                                    Text("Tools: " + result.toolCalls.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                }
                                if !result.reply.isEmpty {
                                    Text("“\(result.reply.prefix(240))\(result.reply.count > 240 ? "…" : "")”")
                                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 360)
        }
    }

    private func timing(_ result: ModelTest.Result) -> String {
        let total = "\(Int(result.seconds.rounded())) s"
        return result.firstOutputSeconds.map { "first output \(String(format: "%.1f", $0)) s · \(total)" } ?? total
    }

    private func start() {
        Task { await test.run(on: chat, checks: checks, model: chat.modelTestTarget) }
    }

    private func copy(_ report: ModelTest.Report) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.text(report, model: modelName), forType: .string)
    }

    private func saveDiagnostics(_ report: ModelTest.Report) {
        let panel = NSSavePanel()
        let safe = modelName.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "Model test \(safe) \(report.date.formatted(.iso8601.year().month().day())).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ModelTestDiagnostics.text(report, chat: chat, modelName: modelName).write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            chat.errorMessage = "Couldn't save the diagnostics: \(error.localizedDescription)"
        }
    }

    static func text(_ report: ModelTest.Report, model: String) -> String {
        var lines = ["LocalLM Chat model test: \(model) (\(report.model))", report.date.formatted(), ""]
        for result in report.results {
            lines.append("\(result.outcome.label.uppercased()) \(result.check.title)\(result.seconds > 0 ? " (\(Int(result.seconds.rounded())) s)" : "")")
            if let detail = result.outcome.detail { lines.append("  \(detail)") }
            if !result.toolCalls.isEmpty { lines.append("  tools: \(result.toolCalls.joined(separator: ", "))") }
            if !result.reply.isEmpty { lines.append("  reply: \(result.reply.prefix(400).replacingOccurrences(of: "\n", with: " "))") }
        }
        return lines.joined(separator: "\n")
    }
}
