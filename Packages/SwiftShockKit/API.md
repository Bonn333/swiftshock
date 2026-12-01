# SwiftShockKit API reference

`import SwiftShockKit` (it re-exports `Tagged`). Everything is `Sendable`. See the [README](README.md) for an overview.

## Identifiers

`HubID`, `ShockerID`, `UserID`, `LogEntryID`, `SessionID`, `APITokenID`, `ShareInviteID` and `PublicShareID` are `Tagged<…, UUID>`, so a `HubID` cannot be passed as a `ShockerID`. `id.wireString` is the lowercase GUID and `init?(wireString:)` parses one. `guestUserID` is the all-zero GUID.

## Models

| Type | Source | Notes |
|---|---|---|
| `BackendInfo` | `GET /1` | `turnstileSiteKey`, `isTurnstileEnabled` (nil/empty = off), `oAuthProviders`, `frontendUrl`, `isMailEnabled` |
| `User` | `GET /1/users/self` | `id, name, email, image: URL?, roles: [Role], rank, hasPassword` |
| `LoginResponse` | `POST /2/account/login` | `.user` → `User` |
| `Hub` | `GET /1/shockers/own` | `id, name, createdOn, shockers: [Shocker]` |
| `Shocker` | | `id, name, rfId, model: ShockerModel, isPaused, createdOn` |
| `SharedOwner` → `SharedHub` → `SharedShocker` | `GET /1/shockers/shared` | `SharedShocker`: `isPaused, permissions, limits` |
| `ShockerPermissions` | | `vibrate, sound, shock, live`; `allows(ControlType)` (Stop = any); `.owner` = all |
| `ShockerLimits` | | `intensity?`, `duration?` (ms), `nil` = unlimited; `maxIntensity`, `maxDurationMs` |
| `ControlType` | | `.stop .shock .vibrate .sound (.unknown)`; `ControlType.actions` = `[.sound, .vibrate, .shock]` (button order) |
| `ControlCommand` | | `shocker, type, intensity 0…100, durationMs 300…65535, exclusive`; `.stop(id)`; `clamped(to: limits)` |
| `ControlLimits` | | `intensity` 0…100, `durationMs` 300…65535, `stopDurationMs` |
| `ShockerModel` | | `.caiXianlin .petTrainer .petrainer998DR .wellturnT330`; `ShockerModel.known`, `displayName` |
| `Role`, `DeviceUpdateKind` | | tolerant enums |
| `PauseReason` | user and public shares | OptionSet `.shocker .userShare .publicShare`, `displayText` |
| `LogEntry`, `PagedResult<T>`, `LogQuery` | `GET /1/shockers/logs` | `LogEntry.controlledBy: ControlLogSender` (`displayName`, `isGuest`) |
| `DeviceStatus` | SignalR | `hub, isOnline, firmwareVersion` |
| `DeviceUpdate` | SignalR | `hub, kind` → reload own shockers |
| `ControlLogEvent` / `ControlLog` | SignalR `Log` | `sender`, `senderConnectionID`, `logs[] (shocker, shockerName, type, intensity, duration, executedAt)`; use for button glow |
| `LiveGatewayInfo` | `GET /2/devices/{id}/lcg` | `host, port, pathPrefix, country`; `liveURL(hub:tps:)` |

## Errors

`OpenShockError` is `Equatable` and a `LocalizedError` with English text you can show in the UI: `sessionLost` (the store is already cleared, so show the login; `isSessionLost`), `notSignedIn`, `invalidCredentials`, `turnstileInvalid` (reset the widget), `accountNotActivated`, `accountDeactivated`, `accountOAuthOnly`, `missingSessionCookie`, `rateLimited(retryAfter:)`, `shockerNotFound(UUID?)`, `shockerPaused(UUID?)`, `noPermission(UUID?)`, `tokenPaused`, `hubNotFound`, `hubOffline`, `validation`, `server(status:problem:)`, `decoding`, `network`, `invalidResponse`, `cancelled`, `realtimeNotConnected`, `sessionRequired`, plus the account errors below. `ProblemDetails` is the raw server problem.

Helpers: `TolerantEnum` (string or int, safe with unknown values), `OpenShockDate.parse(_:)` / `format(_:)`, `JSONDecoder.openShock()`, `JSONEncoder.openShock()`, `LegacyEnvelope<T>`, `JSONValue`.

## Session

`Credential` is `.session(token)` or `.apiToken(token)`. Its `description` is redacted and `headers` gives the auth headers. `SessionStore` has `load() async -> Credential?`, `save(_:) async throws` and `clear() async throws`. The app stores it in the Keychain with Valet; `InMemorySessionStore` is for tests and previews.

## APIClient

```swift
let api = APIClient(configuration: APIConfiguration(baseURL: .../*default api.openshock.app*/, appVersion: "1.0"),
                    sessionStore: keychainStore)
for await _ in api.sessionLost { /* store already cleared: show login */ }   // single consumer
```

| Method | Endpoint | Notes |
|---|---|---|
| `backendInfo()` | `GET /1` | works signed out; sends the stored credential if any |
| `currentUser()` | `GET /1/users/self` | 401 `Authentication.*` → `sessionLost` |
| `login(usernameOrEmail:password:turnstileResponse:)` | `POST /2/account/login` | saves `.session` from `Set-Cookie`; empty Turnstile token → sends `"disabled"` (instances with Turnstile off) |
| `adoptSession(_:)` / `adoptAPIToken(_:)` | – | web-login cookie / pasted API token |
| `logout()` | `POST /1/account/logout` | sessions only, best effort; always clears the store |
| `ownHubs()` | `GET /1/shockers/own` | `[Hub]` |
| `sharedOwners()` | `GET /1/shockers/shared` | `[SharedOwner]` |
| `control(_:customName:)` | `POST /2/shockers/control` | whole batch fails on first bad shocker |
| `stopAll(_:customName:)` | same, one request per shocker | returns failures `[ShockerID: OpenShockError]` |
| `setPaused(_:shocker:)` | `POST /1/shockers/{id}/pause` | owner only |
| `logs(_ query: LogQuery)` | `GET /1/shockers/logs` | `PagedResult<LogEntry>` |
| `liveGateway(for:)` | `GET /2/devices/{id}/lcg` | `.hubOffline` when offline |

Every request sends `User-Agent: OpenShock-iOS/<appVersion>` and `OpenShockSession` or `OpenShockToken`, with no cookie jar. The swift-log output never includes headers or bodies.

## Hub, shocker and share endpoints

| Method | Endpoint | Returns / notes |
|---|---|---|
| `hubs()` | `GET /1/devices` | `[HubInfo]` (id, name, createdOn) |
| `hub(_:)` | `GET /1/devices/{id}` | `HubDetails` incl. secret `token?` (don't log/show unasked) |
| `createHub(name:)` | `POST /2/devices` | `HubID`; `.server(409, Device.TooManyHubs)` |
| `renameHub(_:name:)` / `deleteHub(_:)` | `PATCH` / `DELETE /1/devices/{id}` | |
| `pairCode(for:)` | `GET /1/devices/{id}/pair` | 6-digit `String`, valid 15 min |
| `regenerateHubToken(_:)` | `PUT /1/devices/{id}` | new token `String` (hub must re-pair) |
| `shocker(_:)` | `GET /1/shockers/{id}` | `ShockerDetails` (`shocker`, `hub`) |
| `createShocker(_ draft:)` / `editShocker(_:_:)` / `deleteShocker(_:)` | `POST` / `PATCH` / `DELETE /1/shockers…` | `ShockerDraft(name:rfId:hub:model:)`; create → `ShockerID`; `Device.TooManyShockers` |
| `shockerLogs(_:offset:limit:)` | `GET /1/shockers/{id}/logs` | `[LogEntry]` newest first, limit ≤ 500 |
| `userShares()` | `GET /2/shares/user` | `UserSharesOverview` (`outgoing`/`incoming`: `[UserShareGroup]` → `[UserShare]` with `paused: PauseReason`) |
| `incomingInvites()` / `outgoingInvites()` | `GET /2/shares/user/invites/…` | `[ShareInvite]` (`owner`, `sharedWith?`, `shockers`) |
| `acceptInvite(_:)` / `denyInvite(_:)` / `cancelInvite(_:)` | `POST` / `DELETE …/incoming/{id}`, `DELETE …/outgoing/{id}` | accept → `UserShareGroup?` |
| `publicShares()` | `GET /1/shares/links` | `[PublicShareSummary]` (unexpired) |
| `createPublicShare(name:expiresOn:)` / `deletePublicShare(_:)` | `POST` / `DELETE /1/shares/links…` | create → `PublicShareID` |
| `publicShare(_:)` | `GET /1/public/shares/links/{id}` | `PublicShare` → `devices: [PublicShareDevice]` → `[PublicShareShocker]` (`paused`, `isPaused`); works signed out |

`UserSummary` is id, name and image. On the web a public share link is `{frontendUrl}/s/{id}`.

## Account and security endpoints

These need a login session; an API token is not enough.

| Method | Endpoint | Returns / notes |
|---|---|---|
| `sessions()` / `currentSession()` | `GET /1/sessions`, `/1/sessions/self` | `[LoginSession]` (`ip`, `userAgent`, `created`, `expires`, `lastUsed`, `asnOrg`, `city`, `countryCode`, `isVpn`, `isFromThisApp`) |
| `revokeSession(_:)` | `DELETE /1/sessions/{id}` | revoking the current one → next request `sessionLost` |
| `apiTokens()` / `apiToken(_:)` | `GET /2/tokens[/{id}]` | `[APIToken]` (`permissions: [TokenPermission]`, `shockerControl: TokenControlSettings`, `isExpired`) |
| `currentAPIToken()` | `GET /2/tokens/self` | token mode only |
| `createAPIToken(_ draft:)` | `POST /2/tokens` | `CreatedAPIToken` (`token`, `secret` shown ONCE; `description` redacted) |
| `editAPIToken(_:_:)` / `setAPITokenPaused(_:paused:)` / `deleteAPIToken(_:)` | `PATCH /2/tokens/{id}`, `PATCH …/paused`, `DELETE /1/tokens/{id}` | |
| `checkUsername(_:)` | `POST /1/account/username/check` | `UsernameAvailability` `.available/.taken/.invalid(reason)/.unknown` (debounce while typing) |
| `changeUsername(_:)` | `POST /1/account/username` | `.usernameTaken`, `.usernameInvalid(reason)` (reason = server `usernameError.message`), `.usernameRecentlyChanged` (7 days) |
| `changeEmail(to:currentPassword:)` | `POST /1/account/email-change` | `.wrongPassword`, `.emailInUse`, `.emailUnchanged`, `.tooManyEmailChanges`, `.accountOAuthOnly` |
| `changePassword(current:new:)` | `POST /1/account/password` | `.wrongPassword`, `.passwordNotSet`, `.validation` |
| `oauthConnections()` / `unlinkOAuth(provider:)` | `GET` / `DELETE /1/account/connections[/{provider}]` | `[OAuthConnection]` (`providerKey`, `externalId`, `displayName`, `linkedAt`) |

Build tokens with `APITokenDraft(name:permissions:shockerControl:validUntil:preservedPermissionNames:)`; the Kit fixes the limits (min ≤ max, hard ranges) before sending. `TokenControlSettings.permissive` is the default, `TokenPermission.known` and `displayName` feed the editor, and `TokenLimitMode` is `.clamp` or `.lerp`. To edit a token, start from `APITokenDraft(editing: token)`: it sends `token.unknownPermissionNames` (permissions newer than this client) back, so saving never drops them.

Account error texts are the server's problem titles word for word, such as "The old password is invalid", like on the website. `ProblemDetails.usernameError` holds the reason a username was rejected. Network logs drop password bodies and the new token's secret.

## PublicShareHubClient

```swift
let hub = PublicShareHubClient(share: shareID, configuration: config)        // actor
try await hub.connect(guestName: "Charlie", credential: nil)                   // guest: name required
try await hub.connect(guestName: nil, credential: sessionCredential)           // signed in (session only; API tokens act as guests)
for await s in hub.connectionStates { }   // .disconnected/.connecting/.connected/.reconnecting
await hub.identity                         // .guest / .authenticated (from Welcome)
try await hub.control([ControlCommand(...)])   // integer types on the wire; clamp to share limits first
await hub.disconnect()
```

It connects to `wss://<api>/1/hubs/share/link/{id}?name=…`. The server drops expired, paused or forbidden commands without an error, so check the `PublicShare` permissions, limits and pause state in the app. After `.disconnected`, call `connect` again.

## Network logging

`URLSessionTransport(observer:)` calls `NetworkObserver.record(_:)` with a `NetworkLogRecord` after every REST exchange. The Kit redacts the record first: auth and cookie headers, the bodies of login, signup, password, email and OAuth signup requests, and JSON keys such as `password`, `turnstileResponse`, `token` and `secret` in any body become `<redacted>`. It drops the hub-token regeneration response. SignalR and Live sockets are not logged.

```swift
struct PulseNetworkObserver: NetworkObserver {
    func record(_ r: NetworkLogRecord) {
        LoggerStore.shared.storeRequest(r.request, response: r.response, error: r.error,
                                        data: r.responseBody, metrics: r.metrics)
    }
}
let api = APIClient(configuration: config, sessionStore: store,
                    transport: URLSessionTransport(observer: PulseNetworkObserver()))
```

`NetworkRedactor` is public if the app needs the same rules elsewhere.

## ControlService

```swift
let service = ControlService(api: api, cacheDirectory: dir)
try service.store(own: hubs, shared: owners)        // whenever the app has fresh lists → JSON cache
let result = try await service.stopAll()
result.summary    // "Stopped all 2 shockers. 1 paused."
```

`stopAll()` loads a fresh shocker list (the cached one when offline), skips paused shockers and sends one Stop per shocker. It returns a `StopAllResult` with `stopped`, `skippedPaused`, `failed`, `usedCachedList` and an English `summary`. Session problems come back as `.notSignedIn` or `.sessionLost`. The cache uses `ControlTarget` and `ShockerSnapshot`; call `clearCache()` on sign-out. `cachedSnapshot()`, `save(_:)` and `refreshSnapshot()` are also public.

## UserHubClient

```swift
let hub = UserHubClient(configuration: config)          // actor, wss://<api>/1/hubs/user
await hub.connect(credential: credential)              // returns at once; reconnects forever
for await s in hub.connectionStates { }   // .disconnected/.connecting/.connected/.reconnecting
for await list in hub.deviceStatuses { }  // [DeviceStatus]: full list after each (re)connect, then changes
for await u in hub.deviceUpdates { }      // DeviceUpdate → reload ownHubs()
for await e in hub.controlLogs { }        // ControlLogEvent → glow buttons for log.duration ms
try await hub.control(commands, customName: nil)   // ControlV2; throws .realtimeNotConnected
try await hub.emergencyStop(hub: hubID)            // owner + session only (.sessionRequired)
try await hub.captivePortal(hub: hubID, enabled: true)   // re-open the setup portal; owner + session only
await hub.disconnect()                               // logout / background
```

Each stream has one consumer. `hub.connectionID` matches `ControlLogEvent.senderConnectionID` for your own commands. The server ignores failed `control` calls silently (one paused shocker drops the whole batch), so use `APIClient.stopAll` to stop. Reconnect delays match the website: 0, 1, 2, 5, 10, 10, 15, 30 and 60 s, then every 60 s.

The hub remembers `captivePortal(hub:enabled: true)` and keeps its setup Wi-Fi open until you send `enabled: false`, so turn it off at the end of setup. The server ignores this call for API tokens, so the Kit throws `.sessionRequired` first.

## LocalHubClient

This runs while the phone is on the hub's own open Wi-Fi, `OpenShock-XX:XX:XX:XX:XX:XX`. The hub is at `4.3.2.1` (`LocalHubClient.defaultHost`) with no internet and no authentication, so fetch the pair code with `api.pairCode(for:)` before the user switches networks.

```swift
let local = LocalHubClient()                         // actor; host defaults to 4.3.2.1
let ready = try await local.connect()                // LocalHubReady; detects the generation, waits for the greeting
await local.generation                               // .g1 / .g2 / .g3 while connected
for await e in local.events { }                      // LocalHubEvent, single consumer (includes .ready)
try await local.startWiFiScan()                      // results: .wifiScanStatus, .wifiNetworks
try await local.stopWiFiScan()
try await local.joinWiFiNetwork(ssid: "Home", password: pw)   // save + connect; nil/"" = open network
try await local.connectWiFiNetwork(ssid: "Home")     // a network the hub already knows
try await local.forgetWiFiNetwork(ssid: "Home")
try await local.linkAccount(pairCode: code)          // needs the hub online (after .wifiGotIP)
try await local.closePortal()                        // AP closes once the hub reaches the server
await local.disconnect()                             // no .disconnected event for this
```

| Generation | Firmware | Commands | Events WebSocket |
|---|---|---|---|
| `.g1` | ≤ 1.5.x | FlatBuffers `LocalToHubMessage` on the WebSocket (schema `SchemasG1` @ `aaceae1`, as in firmware 1.5.2) | `ws://4.3.2.1:81/ws` |
| `.g2` | 1.6.x (from 1.6.0-rc.1) | HTTP `/api/*` (form body / query); events use schema `Schemas` @ `94ee44a`, as in firmware 1.6.0 | `ws://4.3.2.1:81/ws` |
| `.g3` | newer (develop) | HTTP `/api/*` | `ws://4.3.2.1/ws` |

`connect()` asks `GET /api/board` on port 80 (`.g3`) and then 81 (`.g2`); anything other than JSON means 1.5.x. It succeeds once the hub's `ReadyMessage` arrives (5 s per attempt). Every socket uses the `flatbuffers` subprotocol.

`LocalHubError` has English messages:
- `.notReachable`: nothing answers, because the phone is not on the hub's Wi-Fi or Local Network access was denied.
- `.unsupportedFirmware`: no greeting.
- `.notConnected`, `.invalidResponse(status:)`, and `.timedOut` (15 s for HTTP, 30 s for linking).
- `.rejected(LocalHubRejection)`: the firmware's own code, e.g. `catch LocalHubError.rejected(.invalidCode)`. Link codes include `.invalidCode`, `.invalidCodeLength`, `.noInternetConnection`, `.rateLimited`, `.requestFailed`, `.requestTimedOut` and `.serverError`; Wi-Fi codes are `.missingSsid`, `.invalidSsid`, `.passwordTooShort` and `.passwordTooLong`. Unknown codes keep their `rawValue`.

Before sending, the Kit checks that the SSID is 1 to 31 bytes (32 on `.g3`), the password is empty or 8 to 63 bytes, and the pair code is exactly 6 ASCII digits.

Models:
- `LocalHubReady`: `connectedNetwork`, `isAccountLinked` (a token is stored, maybe not verified yet) and `config: LocalHubConfig?`.
- `LocalHubConfig` is read only: `rfTxPin`, `eStopEnabled`, `eStopPin`, `captivePortalAlwaysEnabled`, `backendDomain`, `hostname` and `savedNetworks`. It never contains Wi-Fi passwords, the backend token or the LAN API key.
- `LocalWiFiNetwork`: `ssid` (empty for hidden networks), `bssid` (also `id`), `channel`, `rssi`, `security` and `isSaved`.
- `LocalHubEvent`: `.ready`, `.error(String)`, `.wifiScanStatus`, `.wifiNetworks`, `.wifiGotIP`, `.wifiLostIP`, `.accountLinkStatus(Bool)` (newer firmware) and `.disconnected`.
- `LocalWiFiNetworkList.apply(_:_:)` keeps the network list the way the hub's own page does. `sorted` puts the strongest signal first; call `removeAll()` on `.ready`.

Firmware 1.5.x only joins networks from its last scan and reports problems only as `.error` events. It closes the portal by itself once online, so `closePortal()` does nothing there, and it answers `linkAccount` on the WebSocket instead of over HTTP.

Requests go through a `URLSessionTransport` without an observer and log only the method, path and status. The Kit never logs or stores Wi-Fi passwords or pair codes. The portal is cleartext HTTP on an open network, the same as the hub's own setup page. Local shocker commands, the RF pin, E-Stop and OTA settings are left out on purpose. The app needs `NSLocalNetworkUsageDescription` and `NSAppTransportSecurity › NSAllowsLocalNetworking` in its Info.plist.

## LiveGatewayClient

```swift
let info = try await api.liveGateway(for: hubID)               // .hubOffline if offline
let live = LiveGatewayClient(hub: hubID, gateway: info, credential: credential, configuration: config)
try await live.connect()                                        // waits for the gateway greeting (10 s timeout)
for await e in live.events { }  // .state(LiveConnectionState) .tps(Int) .latency(ownMs:deviceMs:) .rejected(LiveRejection)
await live.hold(shockerID, intensity: 55, type: .vibrate, maxIntensity: limits.maxIntensity)  // drag / move
await live.release(shockerID)   // finger up: sends intensity 0 immediately (always, even if not held)
await live.stopAll()            // background / global STOP: zero frames for all held
await live.disconnect()         // stopAll + close
```

One client serves one hub. It sends a frame every `1000/tps` ms (100 ms at 10 TPS), only for held shockers: `Frame` for one, `BulkFrame` for several. It answers `Ping` with `Pong`, and `live.latencyMs` or the `.latency` event gives a latency label. `deviceMs` is always 0 because the gateway does not measure hub latency yet.

`LiveRejection.message` is a short English text for a toast (`shockerPaused`, `shockerExclusive(until:)`, `tokenPaused` and so on). The gateway answers every frame and does not say which shocker it means, so the client reports the same rejection once until the held shockers or the type change. A missing Live permission arrives as `missingPermission`; the gateway never sends `missingLivePermission`.

The client does not reconnect. On `.hubDisconnected` or `.closed(reason:)`, drop it. When `DeviceStatus` shows the hub online again, call `liveGateway(for:)` again (the hub may have moved to another gateway) and create a new client.

> [!WARNING]
> Call `stopAll()` or `disconnect()` as soon as `scenePhase` leaves `.active`. Even after the last frame the hub can keep going for about 0.5 to 0.75 s: the gateway keeps a shocker active for 250 ms and hub commands last 500 ms.
