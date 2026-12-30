# LocalLM Chat

A chat app for the Mac that runs language models on the Mac itself, built on the
[LocalLM SDK](https://thisbrain.ai/locallm/sdk.html)
([3.2.0-GA on GitHub](https://github.com/ancientcomputing/locallm/tree/3.2.0-GA)). Tools are **picked per message** and
**connected only when needed**: the Mac's own apps (Calendar, Reminders, Contacts, Location, Weather, Clock), your
documents and folders, web pages, and any MCP servers you add.

<p align="center"><img src="web/images/main-window.png" width="600" alt="LocalLM Chat answering a question about an attached PDF with Qwen3.8 27B, running on the Mac"></p>

**[Download](https://github.com/ancientcomputing/locallmchat/releases/latest)**: a signed, notarized DMG. It needs an Apple
silicon Mac with macOS 27 and at least 16 GB of memory.

**[User Guide](https://thisbrain.ai/locallmchat/guide.html)**: how to use the app, from the first launch on (also Help ›
LocalLM Chat Help in the app). Its source is `web/guide.html`.

**[Chat Development Kit (ChatDK)](https://thisbrain.ai/locallm/chatdk.html)**: the part of the SDK this app's chats are built
on. Read it alongside the source to see how long chats, quick follow-ups and stuck replies are handled, or
[build a chat app of your own in six steps](https://thisbrain.ai/locallm/chatdk-guide.html).

Models run through MLX, sized by the Mac's memory: Qwen3.8 (and Ternary Bonsai 2.5, its 2-bit build), Muse Glimmer 1.5,
Inkling 2 Mini, Gemma 4, Nemotron 3.5, Spark X2.6, Dory 2.0, Liquid's LFM3 and LFM2.5 and, on Macs with more memory,
Qwen4 35B-A3B and Mistral 5 Nano.

## What it does

- **Conversations:** many chats in a sidebar, with search, rename, delete and Clear All; streaming Markdown, Stop,
  Copy, Retry, and edit-and-resend the last message. A reply that stopped partway offers **Continue**, which picks up
  where it left off. Retry asks first when the reply already changed files.
- **Continue with Another Model:** each chat keeps its model; this starts a new chat on a different one, from a summary
  of the chat so far.
- **Long chats:** when a chat gets long, its earlier messages are replaced by a summary, at the size each model was
  tested for (from 36,000 tokens for Gemma 4 E4B to 860,000 for Muse Glimmer 1.5) or sooner if the Mac's memory needs it.
  For models that go to 100,000 tokens or more, Settings › Models › Long chats can make that earlier: 75%, 50% or 25%.
  After that the model can search the earlier messages, and what it read in them, for details the summary left out. The
  search stays on the Mac; Settings › General › Let the model search long chats turns it off.
- **Thinking:** a control under the message box sets whether the model thinks before it answers: on or off for most
  models; High, Low or Off for Qwen4; Full, Low or Off for Dory 2.0; fully or less for Inkling 2 Mini, Muse Glimmer 1.5
  and Mistral 5 Nano, which always think. Settings › Models › How long it may think caps each step. A reply that goes
  round in circles is stopped.
- **Files:**
  - **This chat's folder:** attachments, saved web pages and files the assistant creates. It's deleted with the
    chat.
  - **Workspaces:** your own folders (code, notes), added in Settings › General › Workspaces, from the toolbar's
    folder menu, or from a card when a message names a folder ("my notes are in ~/Notes"). Each is read-only, ask before
    changes (the default), or read and write. The assistant can list, search and read files there and, as you allow,
    create, edit, copy and delete them; deleted files go to the Trash. Even with read and write, once the assistant has
    read something in the chat it asks before deleting a file you didn't mention. Secrets such as `.env` files, keys and
    `.git` are never read.
- **Attachments:** PDF, Word (.docx), RTF, HTML, Markdown, text and code, CSV, TSV, JSON and images. A file's type picks
  the tool that reads it, with no model involved.
- **Images:** a chat model that sees images looks at them itself, on the Mac: Qwen3.8, Qwen4, Gemma 4, Ternary Bonsai 2.5,
  Muse Glimmer 1.5, Inkling 2 Mini and Mistral 5 Nano, and Nemotron 3.5 Super with a separate download (Settings ›
  Models). For the others, the text in an image is read with the Mac's text recognition, and Apple's on-device model can
  describe what's in it (Settings › Tool Sources › Built-in, under Images).
- **Custom instructions** (Settings › General): your own words for every new chat.
- **Web pages:** a link in a message is read and saved as Markdown in the chat's folder; follow-up questions read
  the rest of it. Private addresses, and links the model made up that carry data, are refused.
- **Tools per message:** Apple's on-device model picks the tools each message needs, or a small model (Qwen3 4B)
  when Apple Intelligence isn't available, or keywords. With Developer mode on (Settings › General), a chip on each
  reply says what was offered and why.
- **Cards when it needs you:** which tool you meant, signing in to a server, reviewing a server whose tools changed,
  adding a workspace or a server you mentioned. When a message needs Calendar, Reminders, Contacts or Location, a card
  says so and macOS then asks you; that answer stands.
  A pasted API key is taken out of the message before the model sees it.
- **MCP servers** (Settings › Tool Sources): every tool of every added server can be picked for a message. A
  server is contacted only when the model calls one of its tools, and closed after 3 minutes idle. MCP App widgets
  show in the chat. Web search works through a hosted search MCP server you add.
- **Speed:** a prompt cache (follow-ups don't re-read the chat); replies that repeat pasted text, such as proofreading
  or editing, written several words at a time (Qwen3.8, and Gemma 4 E4B, 26B and 31B); an optional speed helper for
  Qwen3.8, Qwen4, Gemma 4 (E4B, 12B and 31B), Muse Glimmer 1.5 and Ternary Bonsai 2.5 (Settings › Models); and a live
  Speedometer (View › Speedometer).
- **Quick resume** (Settings › Privacy, off by default): an encrypted on-disk copy of the prompt cache, so a chat
  reopened after a relaunch doesn't re-read everything.

## Models

The first launch downloads the chat model, pinned to a reviewed revision; Apple's on-device model picks the tools.
When Apple Intelligence isn't available, the tool picker (Qwen3 4B, about 2.3 GB) is downloaded first.

Every model below was tested with LocalLM Chat. First launch and Settings › Models › Recommended for this Mac offer the
same list, best first: every one that fits the Mac's memory, smaller Macs' included. First launch shows the top three,
with the first selected, and a button for the rest. Settings is where you pick a different model at any time.

✓ means the model fits a Mac with that much memory. The table goes by the memory needed, not in the app's order.

| Model | Download | 16 GB | 24 GB | 32–36 GB | 48 GB | 64 GB | 96 GB | 128+ GB |
|---|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| Ternary Bonsai 2.5 27B 2-bit | 8.3 GB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Spark X2.6 4B 8-bit | 4.4 GB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Gemma 4 E4B | 4.5 GB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Nemotron-Labs Dory 2.0 4B 8-bit | 4.8 GB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| LFM3 1.7B | 3.5 GB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Qwen3.8 27B 4-bit | 16 GB |   | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Gemma 4 12B | 11 GB |   | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Muse Glimmer 1.5 30B | 17.4 GB |   |   | ✓ | ✓ | ✓ | ✓ | ✓ |
| Inkling 2 Mini | 17.3 GB |   |   | ✓ | ✓ | ✓ | ✓ | ✓ |
| Gemma 4 26B-A4B | 14 GB |   |   | ✓ | ✓ | ✓ | ✓ | ✓ |
| Nemotron 3.5 Lightning 30B-A3B 4-bit | 17 GB |   |   | ✓ | ✓ | ✓ | ✓ | ✓ |
| Qwen3.8 27B 8-bit | 30 GB |   |   |   | ✓ | ✓ | ✓ | ✓ |
| Gemma 4 31B | 18.4 GB |   |   |   | ✓ | ✓ | ✓ | ✓ |
| LFM2.5 24B-A2B 8-bit | 25.5 GB |   |   |   | ✓ | ✓ | ✓ | ✓ |
| Nemotron 3.5 Lightning 30B-A3B 8-bit | 33.6 GB |   |   |   | ✓ | ✓ | ✓ | ✓ |
| Qwen4 35B-A3B 4-bit | 30 GB |   |   |   |   | ✓ | ✓ | ✓ |
| Nemotron 3.5 Bolt 74B-A9B 4-bit | 43.3 GB |   |   |   |   |   | ✓ | ✓ |
| Qwen4 35B-A3B 8-bit | 59.9 GB |   |   |   |   |   | ✓ | ✓ |
| Nemotron 3.5 Super 120B-A12B 4-bit | 69.5 GB |   |   |   |   |   |   | ✓ |
| Mistral 5 Nano 95B-A7B Preview 4-bit | 58.5 GB |   |   |   |   |   |   | ✓ |

Selected at first launch: Ternary Bonsai 2.5 on 16 and 24 GB, Qwen3.8 27B 4-bit on 32 and 36 GB, and Muse Glimmer 1.5 from
48 GB. On 24 GB, Qwen3.8 27B 4-bit is a tight fit, with little room for long chats.

The LFM models are under Liquid AI's LFM Open License (see each model's page on Hugging Face). Settings › Models can
also add any other MLX model from Hugging Face; Chat › Test Selected Model… checks how well one works here.

## Build and run

Needs an Apple silicon Mac with macOS 27 and Xcode 27 (Swift 6.4).

The LocalLM SDK comes in two parts (`Package.swift`): its Core and Inference libraries are prebuilt, downloaded
from the SDK's GitHub release on the first build and checked against their checksums; its open-source parts
(Components, MCPAppsHost and Tools) are in `SDK/` and compile with the app.

**In Xcode:** open `LocalLMChat.xcodeproj` and Run. That's a development build (ad hoc signed, no App Sandbox).
The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`xcodegen generate`); edit `project.yml`, not the project.

**From the command line:**

```bash
packaging/build-and-sign.sh
```

```bash
open "dist/LocalLM Chat.app"
```

That's a sandboxed release build, ad hoc signed unless you set `APP_IDENTITY`. For development, an unsandboxed
debug build that can use models you already have in the Hugging Face cache:

```bash
SANDBOX=0 CONFIG=debug packaging/build-and-sign.sh
```

```bash
open --env LOCALLMCHAT_MODEL_CACHE="$HOME/.cache/huggingface/hub" "dist/LocalLM Chat.app"
```

The development hooks (`LOCALLMCHAT_…`, such as `LOCALLMCHAT_MODEL_CACHE` and `LOCALLMCHAT_DATA_DIR`) are compiled
only into debug builds, and the build script refuses a release binary that still contains them. Quit the app before
rebuilding: the script replaces `dist/LocalLM Chat.app`. Every build starts from scratch, downloading the SDK's
binaries again, so an SDK release re-published under the same version is picked up rather than refused.

### A signed, notarized DMG

For your own distribution: the app signed with your Developer ID, with the hardened runtime and without the App
Sandbox (so Settings can offer "Allow external programs"), notarized and stapled, in a signed, notarized
drag-to-Applications DMG with its checksum.

```bash
VERSION=1.0.0 APP_IDENTITY="Developer ID Application: …" KEYCHAIN_PROFILE=my-notary scripts/release-macos.sh
```

| Setting | |
|---|---|
| `VERSION` | required; stamped into the app's Info.plist |
| `APP_IDENTITY` | required: your Developer ID Application identity, by name or SHA-1 (`security find-identity -v -p codesigning`) |
| `KEYCHAIN_PROFILE` | required to notarize: a notarytool keychain profile, created once with `xcrun notarytool store-credentials my-notary` |
| `TEAM_ID` | passed to notarytool when set |
| `NOTARIZE_APP`, `NOTARIZE_DMG` | `1`; with both `0`, nothing is sent to Apple, and Gatekeeper refuses the result |

Settings you use every time can go in `release.local.env` next to `Package.swift`, one `NAME=value` per line;
git ignores it. Results are in `dist/`: the app, `LocalLM-Chat-<version>-arm64.dmg`, and its `.sha256`.

## Change it with a coding agent

`AGENTS.md` has the rules for working in this repo, and the `customize-locallm-chat` skill has the steps for adding a model,
adding a tool, and making your own version with its own name. Claude Code and Codex find the skill when you start them in a
clone; for other agents, point them to `skills/customize-locallm-chat/SKILL.md`.

## Security and the audit trail

LocalLM Chat is a reference for how an app wires the SDK's authority model:

- **One gate for every call.** `ChatModel` builds one `ConfirmingToolAuthorizer` and passes it to every session.
  Calls from the model, from an MCP App widget and from the app itself all go through it. A session built with no
  authorizer fails closed.
- **Local servers always ask.** A program on this Mac is confirmed on every call and every start
  (`LocalServers.swift`).
- **Sending out text it read asks.** A call to an MCP server, or to a command with network access, that carries 40 or more
  characters copied from a file, page or tool result asks even on a trusted server or under "Always allow". Shorter or
  reworded text gets past it. Settings › Privacy turns it off.
- **Deleting a file you didn't mention asks.** Once the assistant has read something in the chat, deleting a workspace
  file you never named asks, even in a read-write workspace. Files it made in that chat don't ask. Edits and new files in
  a read-write workspace don't ask either; use "ask before changes" for folders that matter.
- **Trust and drift are the user's.** Server trust, "Always allow" per tool and the drift policy are set from
  Settings, never from anything a server says; a server whose tools change is held until you review it.
- **Widgets are content.** A widget's calls go through the same gate.
- **Changes run one at a time.** When a model asks for several tool calls at once, those that change something wait
  their turn, so two edits to one file can't overwrite each other. Reads still run side by side.
- **Everything is on the record.** `AuditLog.swift` writes the SDK's security audit stream (`lab.audit`) as JSON
  lines to `~/Library/Application Support/LocalLMChat/Audit/security-audit.jsonl`: each tool call, the decision and
  who made it, every change to trust and approvals, servers added and removed, drift found and reviewed.

## Code map

Each chat is run by the SDK's `ChatController` and drawn with its chat views, both part of
[ChatDK](https://thisbrain.ai/locallm/chatdk.html). This app adds the models it offers, its settings, its tool rules and its
windows.

| Path | What's in it |
|---|---|
| `Sources/LocalLMChat/App.swift` | The app, its menus and shortcuts |
| `Sources/LocalLMChat/RootView.swift` | The window, onboarding, the toolbar, and the confirmation and elicitation sheets |
| `Sources/LocalLMChat/ConversationView.swift` | The transcript and composer with this app's slots |
| `Sources/LocalLMChat/ChatModel.swift` | Settings, servers, workspaces and commands; each open chat's `ChatController` |
| `Sources/LocalLMChat/ToolSetup.swift` | The offered models and their pinned revisions, saved settings, plug-ins per chat, the tool policy |
| `Sources/LocalLMChat/SettingsView.swift` | General, Models, Tool Sources, Privacy |
| `Sources/LocalLMChat/StatusStrip.swift`, `SpeedPanel.swift` | The status lights under the message box, and the Speedometer |
| `Sources/LocalLMChat/ModelTest*.swift` | Chat › Test Selected Model… |
| `Sources/LocalLMChat/AuditLog.swift` | The security audit trail |
| `Sources/LocalLMChat/LocalServers.swift` | Local (stdio) MCP servers |
| `SDK/` | The SDK's open-source parts, at the SDK release `Package.swift` names |
| `packaging/`, `scripts/` | The build, signing and release scripts |

## License

Apache License 2.0 (`LICENSE`). See `NOTICE` for the third-party components in the SDK's binaries.
