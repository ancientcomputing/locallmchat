# Make your own version

A version you give to other people needs its own name, icon, bundle ID and data folder. With the same ones, it shares
chats, settings and saved sign-ins with LocalLM Chat on the same Mac.

The Apache License 2.0 lets you change and distribute the app. It doesn't give you the right to use the LocalLM Chat name
as your product's name. See "Licenses" below for what has to go with your version.

## 1. Ask for these

- The app's name, such as `Sketch Chat`
- A bundle ID the developer controls, such as `com.example.sketchchat`
- An icon, as a square SVG
- Where help and source links should go

## 2. Change the identity

Do all of these. The first five keep the two apps' data apart.

| What | Where |
|---|---|
| Bundle ID | `packaging/Info.plist` (`CFBundleIdentifier`) and `project.yml` (`PRODUCT_BUNDLE_IDENTIFIER`, and `bundleIdPrefix`) |
| Data folder | `ChatModel.dataDirectory`: the `"LocalLMChat"` folder name |
| Sign-in address | `packaging/Info.plist` (`CFBundleURLName`, `CFBundleURLSchemes`) and `MCPOAuthFlow.redirectURI` in `App.swift`. All use the bundle ID, and the scheme must match exactly, or signing in to servers never comes back |
| MCP widget cache | `ChatModel.widgetCache`: pass a `directory:` in your own caches folder. The SDK's default is one folder shared by every app built on it, except in a sandboxed build |
| Settings and saved sign-ins | Nothing to do: they follow the bundle ID |
| Name in the system | `packaging/Info.plist`: `CFBundleDisplayName`, `CFBundleName`, and the permission sentences |
| Name of the built app and DMG | `APP_NAME` in both `packaging/build-and-sign.sh` and `scripts/release-macos.sh` |
| Name on screen, and the name given to MCP servers | See step 3 |
| Copyright | `packaging/Info.plist` (`NSHumanReadableCopyright`) and `NOTICE` |
| Links | `userGuideURL` in `App.swift`, and `About.swift`, including its "independent project by" line |
| Icon | Replace `packaging/Resources/app-icon.svg`, then run `python3 packaging/generate_app_icon.py`. Look at the PNGs: the script can paint the area outside a rounded shape white |

Leave the code's own names alone: the `LocalLMChat` target, folder and executable, and the `LocalLMChatSDK` product. The
build scripts depend on them. The one place users may notice is Activity Monitor and crash reports, where the app still
appears as `LocalLMChat`.

**Still shared, in builds without the App Sandbox** (the DMG is one): downloaded models, which is useful, and the default
working folders of local MCP servers, in `~/Library/Caches/LocalLMLab/mcp`. Tell the developer about the second.

### Licenses

Keep `LICENSE` and `NOTICE`, and add your own copyright to `NOTICE` above the original. The Apache License also asks you to
give people a copy of the license and the notices with the app, and to say in the files you changed that you changed them.

The build doesn't put either file in the app. To include them, add this to `packaging/build-and-sign.sh`, after the line
that copies `Info.plist` and so before signing:

```bash
cp "$APP_ROOT/LICENSE" "$APP_ROOT/NOTICE" "$APP_DIR/Contents/Resources/"
```

`NOTICE` points to the SDK's own notice file for the open-source parts inside its libraries. Include
[that file](https://github.com/ancientcomputing/locallm/blob/v3.2.0-GA/NOTICE) as well. This is a summary, not legal advice.

## 3. Change the name on screen

```bash
grep -rn "LocalLM Chat" Sources
```

Change the text users see: windows, menus, Settings, the welcome screen, the model test. Comments can stay.

Some of that text makes claims that may no longer be true. "Tested with LocalLM Chat" describes tests of the original app,
so keep that name there, or reword it.

Then update `README.md`, `AGENTS.md` and the skill, which all call the app LocalLM Chat. `web/` is LocalLM Chat's own
website and guide: write your own or remove it, and take out the README's screenshot and guide link with it.

## 4. Check it

1. Run `xcodegen generate`.
2. Build it, and look at what's left:

   ```bash
   grep -rnE 'lab\.locallm|LocalLM[ -]Chat|"LocalLMChat"|thisbrain\.ai|MCPAppWidgetCache\(\)' Sources packaging scripts project.yml
   ```

   What should remain: comments, `BIN_NAME` in the build script, and any text or credit you kept on purpose.
3. Open the app beside LocalLM Chat. It should show the welcome screen and none of LocalLM Chat's chats or settings.
   Models already downloaded may show up; that's fine.
4. Its folder should be new: `~/Library/Application Support/<your folder>`. A sandboxed build keeps it inside
   `~/Library/Containers/<your bundle ID>/Data`.
5. If your users will sign in to MCP servers, try one sign-in.

## 5. Distribute it

`scripts/release-macos.sh` makes a signed, notarized DMG with the developer's own Apple Developer ID. The README's "A
signed, notarized DMG" has the settings. Notarizing uploads the app to Apple, so ask before running it.
