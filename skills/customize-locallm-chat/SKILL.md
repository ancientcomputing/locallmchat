---
name: customize-locallm-chat
description: Change or fork LocalLM Chat, the open-source Mac chat app built on the LocalLM SDK. Use when working in the locallmchat repo to add or pin a model, add a built-in tool, or rename and rebrand the app for your own version. Not for adding a chat to a different app.
---

# Customize LocalLM Chat

Read the repo's `AGENTS.md` first: its rules apply to every job here.

## Pick the job

| The developer wants to… | Read |
|---|---|
| Offer another model, or move a model to a newer revision | [references/add-a-model.md](references/add-a-model.md) |
| Give the assistant a new tool, written in Swift | [references/add-a-tool.md](references/add-a-tool.md) |
| Make their own version, with its own name, icon and data | [references/rebrand.md](references/rebrand.md) |

## Check whether code is needed

Some requests are already a setting. Say so before writing anything:

- **Use a model that isn't in the list:** Settings › Models › Other available takes any MLX model's Hugging Face name.
- **Connect a service that has an MCP server:** Settings › Tool Sources.
- **Change how the assistant answers:** Settings › General › Custom instructions.
- **Turn a built-in tool off, or change when it asks:** Settings › Tool Sources › Built-in.

Code is for changing what everyone who uses the app gets.

## Putting a chat in another app

If the goal is a chat panel inside a different app, such as a design tool, this isn't the skill for it. Point the
developer to the [ChatDK Chat example](https://github.com/ancientcomputing/locallm/tree/3.2.0-GA/examples/chatdk-chat) and
the SDK's [locallm-swift-app skill](https://github.com/ancientcomputing/locallm/tree/3.2.0-GA/skills/locallm-swift-app).
[add-a-tool.md](references/add-a-tool.md) still shows how an app gives the assistant tools of its own.

## Before you finish

1. The app builds: `swift build --arch arm64`, then the debug app (`AGENTS.md`, "Build and check").
2. If you added, renamed or removed a source file, `xcodegen generate` has run and the changed `.xcodeproj` is included.
3. Say what you ran and what you saw. List what still needs a person: anything on screen you couldn't check, a model you
   didn't download, a permission prompt.
