import AppKit
import LocalLMLabSDKComponents
import LocalLMLabSDKCore
import SwiftUI

/// The add-command card (this app's `.custom` card in the shared transcript, ConversationView.swift)
/// and Settings form (docs/31 §5): name, command line (`{param}` makes an
/// argument, `{param?}` an optional one), folder, what it does, network. Submitting is the approval.
struct AddCommandForm: View {
    @ObservedObject var chat: ChatModel
    var card: ChatCard?
    @State private var commandLine: String
    @State private var name: String
    @State private var description = ""
    @State private var folder: URL?
    @State private var impact: ToolImpact = .read
    @State private var network = false
    @State private var error: String?
    @AppStorage(AppSettings.externalProgramsKey) private var programsOn = false

    init(chat: ChatModel, card: ChatCard? = nil, commandLine: String = "", name: String = "") {
        self.chat = chat
        self.card = card
        _commandLine = State(initialValue: commandLine)
        _name = State(initialValue: name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Form {
                TextField("Name", text: $name, prompt: Text("run_tests"))
                TextField("Command", text: $commandLine, prompt: Text("swift test --filter {filter?}"))
                    .font(.system(.body, design: .monospaced))
                TextField("What it does", text: $description, prompt: Text("Runs the project's unit tests."))
                LabeledContent("Folder") {
                    HStack {
                        Text(folder?.path ?? "Not chosen").lineLimit(1).truncationMode(.middle).foregroundStyle(folder == nil ? .secondary : .primary)
                        Button("Choose…") { chooseFolder() }
                    }
                }
                Picker("It", selection: $impact) {
                    Text("Only reads").tag(ToolImpact.read)
                    Text("Changes files").tag(ToolImpact.mutate)
                    Text("Can delete things").tag(ToolImpact.destructive)
                }
                Toggle("Allow network", isOn: $network)
            }
            .formStyle(.columns)
            Text(programsOn
                 ? "It runs in a sandbox: it writes only in its folder, can't read the rest of your home folder, and has no network unless allowed. One that changes or deletes things asks before each run. If its script changes, it stops until you review it."
                 : "Turn on External programs in Settings › Privacy to add commands.")
                .font(.caption).foregroundStyle(programsOn ? Color.secondary : Color.orange)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Add") {
                    guard let folder else { error = "Choose the folder it runs in."; return }
                    error = chat.addCommand(commandLine: commandLine, name: name, description: description.isEmpty ? name : description,
                                            folder: folder, impact: impact, network: network, card: card)
                    if error == nil, card == nil { commandLine = ""; name = ""; description = "" }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!programsOn || commandLine.isEmpty || name.isEmpty)
                if let card { Button("Cancel") { chat.dismiss(card) } }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder the command runs in. It may write only there."
        if panel.runModal() == .OK { folder = panel.url }
    }
}
