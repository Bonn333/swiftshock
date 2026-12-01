<div align="center">

<img src="App/SwiftShock/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="SwiftShock" width="128" height="128" />

# SwiftShock

[![OpenShock](https://img.shields.io/badge/docs-openshock.org-blue.svg)](https://openshock.org)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

</div>

SwiftShock is an iPhone app for [OpenShock](https://openshock.org), written in SwiftUI. You can do everything the OpenShock website lets you do, Live Mode included.

> [!NOTE]
> This is an unofficial client. The OpenShock team didn't make it and hasn't endorsed it. OpenShock is a trademark of its owners.

The code is free software under the [GNU AGPL-3.0](LICENSE), same as OpenShock itself.

## Screenshots

<p align="center">
  <img src="docs/screenshots/onboarding.png" alt="Onboarding" width="200" />
  <img src="docs/screenshots/shockers.png" alt="Shockers with the E-Stop button" width="200" />
  <img src="docs/screenshots/live.png" alt="Live Mode" width="200" />
  <img src="docs/screenshots/shared.png" alt="Shared shockers" width="200" />
</p>
<p align="center">
  <img src="docs/screenshots/hubs.png" alt="Hubs" width="200" />
  <img src="docs/screenshots/logs.png" alt="Shocker logs" width="200" />
  <img src="docs/screenshots/about.png" alt="About" width="200" />
</p>

## Technologies

![Swift](https://img.shields.io/badge/Swift_6.2-F05138?style=for-the-badge&logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-0D96F6?style=for-the-badge&logo=swift&logoColor=white)
![iOS 26](https://img.shields.io/badge/iOS_26-000000?style=for-the-badge&logo=apple&logoColor=white)
![SignalR](https://img.shields.io/badge/SignalR-512BD4?style=for-the-badge&logo=dotnet&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode_26-147EFB?style=for-the-badge&logo=xcode&logoColor=white)

The app uses [Valet](https://github.com/square/Valet), [Pulse](https://github.com/kean/Pulse), [Nuke](https://github.com/kean/Nuke), [SFSafeSymbols](https://github.com/SFSafeSymbols/SFSafeSymbols), [AcknowList](https://github.com/vtourraine/AcknowList), [Factory](https://github.com/hmlongco/Factory) and [SVGPath](https://github.com/nicklockwood/SVGPath). SwiftShockKit, the core package, uses [signalr-client-swift](https://github.com/dotnet/signalr-client-swift), [swift-async-algorithms](https://github.com/apple/swift-async-algorithms), [swift-collections](https://github.com/apple/swift-collections), [swift-log](https://github.com/apple/swift-log), [swift-tagged](https://github.com/pointfreeco/swift-tagged), [swift-clocks](https://github.com/pointfreeco/swift-clocks), [swift-concurrency-extras](https://github.com/pointfreeco/swift-concurrency-extras) and [FlatBuffers](https://github.com/google/flatbuffers).

## Getting Started

You'll need Xcode 26.5 or newer. Clone with `--recurse-submodules`: the submodules hold the FlatBuffers schemas the Kit's code is generated from.

```bash
git clone --recurse-submodules https://github.com/Bonn333/swiftshock.git
cd swiftshock
scripts/generate.sh
open SwiftShock.xcworkspace
```

Pick the `SwiftShock` scheme and run it on a simulator. ⌘U runs the SwiftShockKit tests. If you want to run it on your own iPhone straight from Xcode, choose your team under Signing & Capabilities.

To get an IPA, run `scripts/xcode-ipa.sh`. It builds an unsigned `SwiftShock.ipa` into `dist/` (or the folder in `SWIFTSHOCK_DIST`). SideStore or AltStore signs it on the phone when you install it.

## SwiftShockKit

Everything that isn't UI (the API client, models, SignalR, Live Mode) lives in a local Swift package, `Packages/SwiftShockKit`. It has its own [README](Packages/SwiftShockKit/README.md) and an [API reference](Packages/SwiftShockKit/API.md). The Kit used to be a separate repository, and its history was merged into this one.

## Project Structure

```
App/                     Xcode app target and app icon
Sources/SwiftShockApp/   The SwiftUI app
Packages/SwiftShockKit/  API, models, SignalR and Live Mode (Swift package)
scripts/                 Build scripts
docs/screenshots/        Screenshots used in this README
Support/                 Info.plist template
```
