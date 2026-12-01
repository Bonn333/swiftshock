<div align="center">

# SwiftShockKit

[![OpenShock](https://img.shields.io/badge/docs-openshock.org-blue.svg)](https://openshock.org)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](../../LICENSE)

</div>

SwiftShockKit is the non-UI half of [SwiftShock](https://github.com/Bonn333/swiftshock). It's a Swift package that talks to [OpenShock](https://openshock.org): the REST API, the SignalR hubs and the Live Control Gateway, plus setting up new hubs. It runs on iOS 26 and macOS 26.

> [!NOTE]
> This is an unofficial library. The OpenShock team didn't make it and hasn't endorsed it.

It's part of SwiftShock and shares its license, the [GNU AGPL-3.0](../../LICENSE).

## Features

- `APIClient` covers sign-in, sessions and API tokens, your own and shared shockers, control, pausing, logs, hubs, shares and account settings.
- `UserHubClient` gets hub status, device updates and control logs over SignalR, and sends control commands and emergency stops. If the connection drops, it reconnects on its own.
- `LiveGatewayClient` runs Live Mode at the hub's frame rate. It reports latency and rejection messages, and stops the shocker the moment you let go.
- `LocalHubClient` sets up a hub over the hub's own Wi-Fi (firmware 1.5.x or newer) and links it to your account. Wi-Fi passwords and pair codes never end up in the logs, and it can't send shocker commands.
- `PublicShareHubClient` controls shockers through a public share link, either as a guest or signed in.
- `ControlService` handles Stop all. It keeps a cached shocker list so it still knows what to stop when the phone is offline.
- Network logs go to Pulse with cookies, tokens, passwords and other secrets stripped out.
- IDs are typed, decoding copes with enum values it doesn't know and with missing fields, and errors come with English messages you can show in the UI.

## Technologies

![Swift](https://img.shields.io/badge/Swift_6.2-F05138?style=for-the-badge&logo=swift&logoColor=white)
![SignalR](https://img.shields.io/badge/SignalR-512BD4?style=for-the-badge&logo=dotnet&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode_26-147EFB?style=for-the-badge&logo=xcode&logoColor=white)

Dependencies: [signalr-client-swift](https://github.com/dotnet/signalr-client-swift), [swift-async-algorithms](https://github.com/apple/swift-async-algorithms), [swift-collections](https://github.com/apple/swift-collections), [swift-log](https://github.com/apple/swift-log), [swift-tagged](https://github.com/pointfreeco/swift-tagged), [swift-clocks](https://github.com/pointfreeco/swift-clocks), [swift-concurrency-extras](https://github.com/pointfreeco/swift-concurrency-extras) and [FlatBuffers](https://github.com/google/flatbuffers). FlatBuffers is pinned to the `flatc` version that generated the code. The tests also use [swift-custom-dump](https://github.com/pointfreeco/swift-custom-dump).

The hub protocol code is generated from [OpenShock/flatbuffers-schemas](https://github.com/OpenShock/flatbuffers-schemas) (AGPL-3.0). The schemas are checked out as the `Schemas` and `SchemasG1` submodules.

## Getting Started

The package sits inside the SwiftShock repository. The app pulls it in with `.package(path: "Packages/SwiftShockKit")`.

```swift
import SwiftShockKit

let api = APIClient(
    configuration: APIConfiguration(appVersion: "1.0"),   // baseURL defaults to https://api.openshock.app
    sessionStore: InMemorySessionStore()                  // the app uses a Keychain-backed SessionStore
)

_ = try await api.login(usernameOrEmail: "me@example.com", password: password, turnstileResponse: "")
let hubs = try await api.ownHubs()

// Shock the first shocker at 40% for 1 s.
if let shocker = hubs.first?.shockers.first {
    try await api.control([ControlCommand(shocker: shocker.id, type: .shock, intensity: 40, durationMs: 1000)])
}
```

The rest of the API, including the safety rules for Live Mode, is in [`API.md`](API.md).

## Available Commands

- `swift test` in this folder runs the tests. In Xcode, ⌘U in the app workspace does the same.
- `scripts/test.sh` runs the tests too, but only prints warnings, errors and the summary.
- `scripts/generate-flatbuffers.sh` regenerates the FlatBuffers code from `Schemas` and `SchemasG1`. You need `flatc` 25.12.19 for it. Commit whatever it generates.

## Project Structure

```
Sources/SwiftShockKit/      The library: API, Control, Live, Local, Models, Realtime, Support
Sources/SwiftShockLocalG1/  Generated FlatBuffers code for firmware 1.5.x (do not edit)
Sources/SwiftShockLocalG2/  Generated FlatBuffers code for firmware 1.6 and newer (do not edit)
Tests/SwiftShockKitTests/   Tests and recorded JSON responses
Schemas/, SchemasG1/        FlatBuffers schemas (submodules)
scripts/                    Test and code generation scripts
```
