import AppKit

/// "About LocalLM Chat", like LocalLM Lab's: the standard panel (icon, name, version and Info.plist's
/// NSHumanReadableCopyright) with credits that link to the SDK, the source and thisbrain.ai.
@MainActor
enum AboutPanel {
    static func show() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let credits = NSMutableAttributedString()
        func add(_ text: String, link url: String? = nil) {
            let part = NSMutableAttributedString(string: text, attributes: attributes)
            if let url { part.addAttribute(.link, value: url, range: NSRange(location: 0, length: part.length)) }
            credits.append(part)
        }
        add("A private assistant that runs on this Mac.\n")
        add("Built with the ")
        add("LocalLM Lab SDK", link: "https://github.com/ancientcomputing/locallm/releases/tag/v3.1.1-GA")
        add(".\n")
        add("Open source: ")
        add("github.com/ancientcomputing/locallmchat", link: "https://github.com/ancientcomputing/locallmchat")
        add("\nAn independent project by ")
        add("thisbrain.ai", link: "https://thisbrain.ai")

        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
}
