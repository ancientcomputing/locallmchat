# Add a model

The models are in `Sources/LocalLMChat/ToolSetup.swift`, in `OfferedModels`. Each is pinned to one Hugging Face revision,
so an upstream change can't alter what users run.

## 1. Try it before adding it

Ask the developer to add it in the app: **Settings › Models › Other available**, then **Chat › Test Selected Model…**.
This downloads the whole model, often many gigabytes, so ask before starting it yourself. If the model doesn't load or
fails the tool checks, stop and report that.

If the developer would rather not download it now, you can still add it: say in `tested` that it wasn't tested, and put it
last in `afterTopPicks`.

It must be an MLX build. A repo with only PyTorch `.safetensors` or GGUF files won't load.

## 2. Get the facts from Hugging Face

```bash
curl -s "https://huggingface.co/api/models/OWNER/NAME" | jq '{sha, license: .cardData.license, gated}'
```

```bash
curl -s "https://huggingface.co/api/models/OWNER/NAME/tree/main?recursive=true" | jq '[.[].size] | add / 1e9'
```

- `sha` is the revision to pin. Use all 40 characters.
- The second command gives the download size in GB.
- Tell the developer the license. Some models limit commercial use. If `gated` isn't `false`, users can't simply
  download it.

## 3. Add the entry

Put it beside the others in `OfferedModels`:

```swift
static let myModel = OfferedModel(name: "Example 12B (4-bit)", repo: "OWNER/NAME",
                                  revision: "<the 40-character sha>", size: "7.1 GB",
                                  tested: "Pinned 2026-12-30. Not tested yet.",
                                  summary: "One or two plain sentences: what it's good at, and whether it sees images.")
```

- `tested` is a record. Write only what was run, when, and on which Mac.
- `summary` is what users read when they choose. Don't rank it against other models without results.
- Leave `images` out until someone has checked pictures with it. The app then says so.

Then list it in three places in the same file. Miss one and it fails without an error:

| Add it to | What happens if you don't |
|---|---|
| `all` | It isn't pinned, and shows its repo name |
| `minimumMemoryGB` | It's never recommended, on any Mac |
| `afterTopPicks` | It's never recommended, unless it's in `topPicks` |

**Order:** users see `afterTopPicks` as "best first". Put a model where test results support it, or last if there are none.

**Memory:** the weights aren't the whole cost, because a chat needs room to grow, and macOS keeps part of the memory for
itself. Look at the entries closest in size: models of 16–17 GB are listed at 24 or 32 GB, and 30 GB ones at 48 or 64.
Unless it has been run on a Mac with the smaller amount, use the larger, and tell the developer it's an estimate.

`topPicks` decides the three models shown first and which one is selected at first launch. Change it only when the
developer asks.

## 4. Check the special cases

- **Does it always think?** Add it to `alwaysThinks`, or the limit on thinking won't apply while Thinking is off.
- **Repo name contains `-mtp` or `-assistant-`?** `isHelper` treats those as speed helpers, not chat models. One in `all`
  is let through for `-mtp`, but not for `-assistant-`.
- **Long chats:** a model the SDK hasn't measured is summarized at 32,000 tokens. Leave that alone without tests of long
  chats.
- **Speed helpers** (`mtpHeads`) must match the exact model and bits. Don't reuse another model's.

## 5. Update the lists people read

Add a row to the table in `README.md` ("Models") and in `web/guide.html` ("What's recommended").

The app and both pages say that every recommended model was tested. If this one wasn't, that's no longer true, so tell the
developer and reword it. `grep -rniE "tested with" README.md web Sources/LocalLMChat/SettingsView.swift` finds the places.

## 6. Check it

Build the debug app. `LOCALLMCHAT_MAC_GB` shows another Mac's list, so check one size below the model's minimum, where it
shouldn't appear, and one at it:

```bash
open --env LOCALLMCHAT_MAC_GB=32 --env LOCALLMCHAT_DATA_DIR="$(mktemp -d)" "dist/LocalLM Chat.app"
```

Look in Settings › Models › Recommended for this Mac.

## Moving a model to a newer revision

Change `revision` and `tested` together, and `size` if it changed. Users download the model again, so say that. Run
Chat › Test Selected Model… on the new revision first.
