# AGENTS.md

Notes for coding agents working in this repository. People are welcome to read them too.

SwiftShock is an unofficial iOS client for [OpenShock](https://openshock.org), written in SwiftUI for iOS 26 and later. Everything in the repo is in English: code, UI text, comments, docs and commit messages.

## Where things are

```
SwiftShock.xcworkspace   Open this one. It holds the app project and both packages.
App/                     Thin Xcode app target: entry point, app icon, Version.xcconfig
Sources/SwiftShockApp/   The app itself, built as the SwiftShockApp library (Package.swift at the root)
Packages/SwiftShockKit/  Everything without UI: REST API, models, SignalR, Live Mode, hub setup
scripts/                 generate.sh, xcode-ipa.sh, test-kit.sh, gen-licenses.py
Support/                 Info.plist template and entitlements
docs/screenshots/        Images used in README.md
```

Inside `Sources/SwiftShockApp/` the folders follow the screens (`Shockers/`, `Hubs/`, `Logs/`, `Settings/`, `Auth/` and so on). Shared views are in `Components/`, colors in `Design/Theme.swift`, app state in `Model/AppModel.swift` and `Model/LiveStore.swift`, and the Factory dependency container in `Platform/Dependencies.swift`.

The Kit has its own [README](Packages/SwiftShockKit/README.md) and an [API reference](Packages/SwiftShockKit/API.md). Read the relevant part of `API.md` before you change Kit code, and update it when you change the Kit's public API.

## Building and testing

Open `SwiftShock.xcworkspace` and use the `SwiftShock` scheme. Don't open the repo folder or `Package.swift` on their own: you get the bare package without the app target.

The scheme's build pre-action runs `scripts/generate.sh`, which writes `Sources/SwiftShockApp/Generated/` (build info, third-party licenses) and `Support/Info.plist`. These files are git-ignored. If something complains that they're missing, run the script by hand.

From a shell:

```bash
# Build the app for the simulator
xcodebuild -workspace SwiftShock.xcworkspace -scheme SwiftShock \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

# Kit tests (Swift Testing, about a second)
cd Packages/SwiftShockKit && swift test

# Unsigned release IPA into dist/ (or $SWIFTSHOCK_DIST)
scripts/xcode-ipa.sh release
```

Only the Kit has tests. When you fix a Kit bug, add a test that reproduces it first; recorded API responses live in `Tests/SwiftShockKitTests/Fixtures`. The app has no tests, so check UI changes in a SwiftUI preview or in the simulator. Say what still needs checking on a real device.

## Dependencies

All dependencies are source-only Swift packages with licenses that work with the AGPL. The toolchain is Xcode 26.5 with Swift 6.3, so a package version that needs a newer `swift-tools-version` won't resolve. That's why Nuke stays on 13.x: Nuke 14 needs tools version 6.4.

There are three `Package.resolved` files: the root one, `SwiftShock.xcworkspace/xcshareddata/swiftpm/Package.resolved` and the Kit's. Xcode builds with the workspace copy. Resolve with the Swift that ships with Xcode, keep the root and workspace files on the same pins, and commit them together.

## Generated code

`Sources/SwiftShockLocalG1` and `Sources/SwiftShockLocalG2` in the Kit are generated from the FlatBuffers schemas in the `Schemas` and `SchemasG1` submodules. Don't edit them by hand. Regenerate them with `Packages/SwiftShockKit/scripts/generate-flatbuffers.sh` (needs `flatc` 25.12.19) and commit the output. The FlatBuffers runtime is pinned to that exact version on purpose. `SchemasG1` is pinned to the commit that firmware 1.5.x uses; leave it there.

## Rules

- The app is called SwiftShock. Never present it as OpenShock, which is a trademark of its owners. The login screen, onboarding and About say that it's unofficial (`UnofficialNotice` in `About/AboutView.swift`); keep that. Names that describe the service itself, like `OpenShockError`, the HTTP headers and the API URLs, stay as they are.
- Don't sign in to a real OpenShock account and don't send commands to real devices while you work. Launching the app in the simulator is fine. Never put tokens, passwords, session cookies or pair codes in code, fixtures, logs or commits. The Kit strips secrets from its network logs; don't weaken that.
- Control limits: intensity 0 to 100, duration 300 to 65535 ms. One bad shocker makes the server reject a whole batch, so STOP goes out per shocker. Live Mode has to stop as soon as the app leaves the foreground (see the warning in `API.md`).
- `LocalHubClient` only sets up hubs. It doesn't send shocker commands, and it shouldn't.
- Siri, App Intents and App Shortcuts were removed on purpose. Don't add them back.
- The IPA is unsigned. Don't change signing or team settings.
- Keep changes small and in the style of the code around them. Don't refactor or reformat code you weren't asked to touch.

## Git

- Commit with explicit paths (`git commit -- <paths>`). Never commit generated files, `CLAUDE.local.md` or `.claude/`.
- Don't push, open pull requests, push tags or start GitHub workflows unless you're asked to.
