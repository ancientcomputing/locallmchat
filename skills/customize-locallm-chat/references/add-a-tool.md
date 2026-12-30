# Add a built-in tool

A tool is a Swift type the model can call. A plug-in groups related tools: it's what users see and switch on and off in
Settings › Tool Sources › Built-in.

If the service already has an MCP server, the user can add that in Settings, with no code.

## 1. Write the tool and its plug-in

Make one new file in `Sources/LocalLMChat/`. This one compiles as it is:

```swift
import Foundation
import FoundationModels
import LocalLMLabSDKCore

/// The contrast between two colors, as WCAG defines it.
struct ColorContrastTool: ImpactRatedTool {
    let name = "getColorContrast"
    let description = "Returns the WCAG contrast ratio between two colors, and whether it passes for normal text."
    var impact: ToolImpact { .read }

    @Generable
    struct Arguments {
        @Guide(description: "The text color as six hex digits, such as 1A2B3C")
        var text: String
        @Guide(description: "The background color as six hex digits, such as FFFFFF")
        var background: String
    }

    func call(arguments: Arguments) async throws -> String {
        guard let text = Self.luminance(arguments.text), let background = Self.luminance(arguments.background) else {
            return "Couldn't read those colors. Give each as six hex digits, such as 1A2B3C."
        }
        let ratio = (max(text, background) + 0.05) / (min(text, background) + 0.05)
        let shown = ratio.formatted(.number.precision(.fractionLength(2)))
        return "Contrast \(shown) to 1. Normal text needs 4.5 to 1: \(ratio >= 4.5 ? "passes" : "fails")."
    }

    private static func luminance(_ hex: String) -> Double? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        let channels = [16, 8, 0].map { shift -> Double in
            let channel = Double((value >> shift) & 0xFF) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }
}

struct ColorPlugin: ToolPlugin {
    static let pluginID: PluginID = "com.example.color"
    let id = ColorPlugin.pluginID
    let displayName = "Color"
    let card = CapabilityCard(
        summary: "Checks the contrast between two colors.",
        keywords: ["color", "contrast", "hex", "accessibility", "WCAG"], namedByRequests: true)
    func makeTools() -> [any Tool] { [ColorContrastTool()] }
}
```

- Choose the plug-in's ID once, under a domain the developer controls. Saved settings use it, so changing it later resets
  them.
- When something goes wrong that the model can fix, return a sentence saying what to do, as above.
- **If the tool keeps a file of its own,** put it in the app's data folder, so test runs keep out of the real one. Give the
  plug-in a `let folder: URL` and pass `ChatModel.dataDirectory` when you register it. If it adds to a file, open it for
  appending rather than rewriting it.

## 2. Register it in two places

Both are in `Sources/LocalLMChat/ToolSetup.swift`:

1. `makePlugins(files:workspace:modelSees:)`: add the plug-in to what it returns.

   ```swift
   return SystemTools.standard(…) + [ColorPlugin()]
   ```

2. `AppSettings.allPluginIDs`: add its ID.

   ```swift
   static let allPluginIDs = ChatPlugins.standardIDs + [ColorPlugin.pluginID]
   ```

**Miss the second and the tool is off, with no error,** because that list is what turns plug-ins on by default. Settings
still shows it switched on, so looking there doesn't catch this. Only calling the tool does.

The switch in Settings and the audit trail then work by themselves, and so does the "Before a tool runs" menu, which shows
only for a plug-in with a tool that isn't `.read`.

## 3. Rate it honestly

The rating decides whether the user is asked first.

| The tool… | Do this | With the default approval |
|---|---|---|
| Only reads | `.read` | Runs without asking |
| Adds or changes something | `.mutate` | Asks |
| Deletes, or can't be undone | `.destructive` | Asks |
| Sends anything off the Mac | At least `.mutate`, and also conform to `OutboundTool` with `sendsDataOut` returning `true` | Asks, and warns when it carries text the assistant read |

- A tool with no rating counts as `.mutate`.
- Don't lower a rating to avoid the question. Leave `defaultApproval` alone unless the developer asks to change it.
- `OutboundTool` matters: without it, "Ask before sending out text it has read" doesn't cover your tool.
- If the tool returns text from a file, a web page or another app, add `var returnsUntrustedContent: Bool { true }` to the
  plug-in. The model is then told to treat it as data, not instructions.

## 4. Help the model find it

Each message gets only a few tools (five by default), chosen from the plug-in's `card` and the tool's `name` and
`description`. Write them in the words people use. If the tool never gets called, look here first.

## 5. Permissions

A tool that needs a macOS permission, such as the microphone, needs a usage sentence in `packaging/Info.plist` and the
entitlement in **both** files: `packaging/LocalLMChat.entitlements` (the sandboxed build) and
`packaging/LocalLMChat-dmg.entitlements` (the DMG).

The plain `packaging/build-and-sign.sh` build runs in the App Sandbox, where a tool can't read files the user hasn't
chosen. The debug build, the Xcode build and the DMG don't. If the tool touches files outside the app's data folder or
starts a program, try it in the sandboxed build too. Calling web services works in all of them.

## 6. Update the guide

In `web/guide.html`, add the plug-in to the table of built-in tools, and any file it keeps to "Where your files are kept".
Add the new source file to the README's code map.

## 7. Check it

1. Run `xcodegen generate`, since you added a file.
2. Build the debug app and open it with an empty data folder:

   ```bash
   open --env LOCALLMCHAT_DATA_DIR="$(mktemp -d)" "dist/LocalLM Chat.app"
   ```

3. Ask for something only this tool can answer. Check the step shown in the chat, and that the answer uses its result. If
   the tool is never called, check `allPluginIDs` first, then the wording of its card.
4. If it changes or sends something, check that the app asks first, and that saying no leaves everything as it was.
