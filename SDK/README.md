# SDK source

The open-source parts of the LocalLM SDK that LocalLM Chat builds from source, copied at SDK release
3.1.1-GA (Apache 2.0):

- `Components/`: LocalLMLabSDKComponents, SwiftUI views for chat apps.
- `MCPAppsHost/`: LocalLMLabSDKMCPAppsHost, MCP Apps shown in a chat.
- `Tools/`: LocalLMLabSDKTools, the Mac's own apps as tools (Calendar, Reminders, Contacts, Weather, Clock, Location).

Core and Inference come prebuilt from the SDK release (Package.swift). Change these folders only together with a
new SDK release.
