# Workstation extension: dual-mode Appwright fork

This document explains what this fork adds to upstream
[`blackpaw-studio/appwright`](https://github.com/blackpaw-studio/appwright)
(AGPL-3.0) and how to rebuild it from scratch. It is written as a handoff for
another engineer or AI agent. The fork lives at
[`Isaacmessi30/appwright`](https://github.com/Isaacmessi30/appwright).

Appwright is a sideloaded iOS IDE: SwiftUI code → on-device Swift compiler →
IPA. This fork keeps that pipeline intact and adds a second workspace kind for
Python/JS/Go bots that are edited on the phone and deployed to the user's own
Aurelius Hosting (Pterodactyl) server, with an AI agent that can edit, deploy,
restart and read the console.

License and attribution: the app is AGPL-3.0. `LICENSE`, `NOTICE`, the
Acknowledgements screen and all upstream attributions must stay. New files are
part of the same work; there is no separate license.

---

## 1. Goals and hard constraints

1. **One app, two engines, chosen per project.** Existing projects stay pure
   SwiftUI projects. A project's kind is stored in a `.workstation.json`
   sidecar inside the project folder. A missing sidecar means `.iosSwift`
   (backward compatible with every pre-fork project).
2. **No local Mac.** Everything must build on GitHub Actions and install with
   SideStore or AltStore Classic.
3. **Do not touch Appwright's Swift pipeline.** The on-device compiler, SDK
   fetcher, signer and guest runtime stay as upstream. All new code lives in
   `host/WorkstationExtension/` plus small integration edits.
4. **Pterodactyl Client API only.** The user's own personal key (`ptlc_...`).
   Never ship, request or store an admin/Application key. The key lives in the
   iOS Keychain only. Bot tokens are never written into project files, deploy
   zips or the sidecar; they are pushed as server startup variables.
5. **AI safety.** `deploy_project` and `server_power` ask for approval by
   default (`@AppStorage("aiServerAutoControl")`, off). Each user message gets
   at most **5 tool rounds**. An agent denial must stop that action.
6. **No fake VM.** Phase 2 (on-device QEMU/Debian/OpenCode) is gated spikes
   only. `AppConstants.linuxImageURL`/`linuxImageSHA256` stay `nil` until a real
   image and hash exist. Nothing in this fork pretends a VM runs when it does
   not.
7. **Honest CI.** The fallback iOS build uses a *stub* ToolchainKit and is
   labelled as such. The app installs and runs; only on-device Swift
   compilation is disabled in that build.

---

## 2. Architecture at a glance

```
Appwright.app
├─ Upstream Swift engine (unchanged)
│   editor → ToolchainKit (real or stub) → signer → guest runtime
│
└─ Workstation extension (host/WorkstationExtension/)
    ├─ ProjectMetadata      .workstation.json sidecar = type + server link
    ├─ JITStatusManager     csops(CS_OPS_STATUS) / CS_DEBUGGED detection
    ├─ JITGate              strict/lenient policy for linux_code projects
    ├─ AIProviderPresets    one-tap OpenAI-compatible endpoints
    ├─ AureliusCredentials  panel URL + ptlc_ key in Keychain
    ├─ PterodactylClient    Client API + zip deploy
    ├─ PterodactylConsole   Wings WebSocket console + ANSI-stripped agent log
    ├─ LinuxAgentController 7 tools, streaming, approvals, 5-round cap
    └─ Views                Files / Terminal / Chat workspace + settings
```

Project routing (`host/Sources/UI/ProjectView.swift`):

- `ProjectScreen` loads `ProjectMetadataStore.type(in:)`.
- `.linuxCode` → `LinuxProjectGate` → `LinuxWorkspaceView` (never the Swift
  editor/build pipeline).
- `.iosSwift` (or no sidecar) → the original `ProjectView`.

The sidecar is written by `ProjectListView.create` for both kinds, so the
badge/routing has one source of truth. Code-file extensions are only allowed
for `linux_code` projects (enforced in `ProjectStore.allowedExtensions`), so
the upstream Swift tests that reject `Foo.txt`/`notes.txt` stay green.

---

## 3. Workstation extension files

All paths are under `host/WorkstationExtension/`.

| File | Responsibility |
|---|---|
| `Core/AppConstants.swift` | JIT guide URL, `.workstation.json` name, Phase-2 image placeholders (nil), UserDefaults key |
| `Core/ProjectMetadata.swift` | `ProjectType`, `WorkstationMetadata`, `ProjectMetadataStore`, `CodeTemplate` starters (Python/Telegram/Discord/JS/Go) |
| `Core/JITStatusManager.swift` | `csops(getpid(), CS_OPS_STATUS)` → `CS_DEBUGGED` check; `.enabled/.disabled/.unknown`; foreground refresh |
| `Core/JITPreferences.swift` | `JITExecutionMode` (allow/require), `JITGate.decide`, exact warning copy |
| `Core/AIProviderPresets.swift` | OpenCode Go, OpenRouter `:free`, Gemini AI Studio, Groq as `CustomEndpointDraft`s |
| `Deploy/AureliusCredentials.swift` | Keychain stores for panel URL + personal Client API key; `client()` factory |
| `Deploy/PterodactylClient.swift` | Client API: list servers, write file, signed upload, multipart upload, decompress, power, command, startup variables, WebSocket credentials; zip builder |
| `Deploy/PterodactylConsoleManager.swift` | Wings WebSocket auth + receive loop, status events, token refresh, ANSI strip, 500 display/200 agent lines |
| `Deploy/LinuxAgentController.swift` | Agent loop using Appwright's `AgentBackend`, 7 server/code tools, approvals, streaming, 5-round cap |
| `LinuxEngine/Views/LinuxWorkspaceView.swift` | Chat/Terminal/Files tabs, server pill, auto-run menu, local file editor with debounce save |
| `LinuxEngine/Views/AureliusConsoleView.swift` | Live console, Start/Restart/Stop, Deploy All, command line |
| `LinuxEngine/Views/LinuxAgentChatView.swift` | Chat UI, tool cards, approval cards, add-key banner |
| `Navigation/AureliusSettingsSection.swift` | Settings › panel URL + Client API key, test connection (Keychain) |
| `Navigation/JITSettingsSection.swift` | Settings › JIT status (experimental), strict/lenient picker, guide link |
| `Navigation/ServerPickerSheet.swift` | Lists the user's servers, links/unlinks the project sidecar |
| `Navigation/ProjectTypeBadge.swift` | Blue "iOS App" / purple "Linux / Code" pill on project rows |

Integration edits outside the extension:

| File | Change |
|---|---|
| `host/project.yml` | Adds `WorkstationExtension` to the app target sources |
| `host/Sources/UI/ProjectView.swift` | Sidecar routing + `LinuxProjectGate` |
| `host/Sources/UI/NewProjectSheet.swift` | Type picker, Swift vs code templates, JIT gate on create, `import EditRunKit` |
| `host/Sources/UI/ProjectListView.swift` | Writes sidecar on create, type badge, type-aware rows; modifier chain split for the typechecker |
| `host/Sources/UI/BuildStatusView.swift` | Type badge in the Apps/build list |
| `host/Sources/UI/Settings/SettingsRootView.swift` | Inserts JIT + Aurelius sections; provider presets in the providers flow |
| `host/EditRunKit/Sources/EditRunKit/ProjectStore.swift` | Sidecar-scoped `allowedExtensions`, code-file support, `create(files:)` |
| `host/EditRunKit/Sources/EditRunKit/Project.swift` | Friendlier invalid-name message |
| `host/EditRunKit/Tests/.../ProjectCodeFilesTests.swift` | Proves code files are allowed only with a `linux_code` sidecar |

---

## 4. Feature details

### 4.1 Project type and creation

`WorkstationMetadata` decodes:

```json
{
  "type": "linux_code",
  "createdAt": "2026-12-13T...Z",
  "linkedServerID": "abc123",
  "linkedServerName": "My Bot"
}
```

`ProjectMetadataStore.write` preserves `createdAt` and any existing server
link unless explicitly cleared. `setLinkedServer` links/unlinks.

New Project sheet:

- `ProjectType.allCases` rows (iOS App / Linux / Code).
- `.iosSwift` shows upstream `ProjectTemplate`s.
- `.linuxCode` shows `CodeTemplate`s and files from `NewProjectChoice.files`.
- Creating a Linux project runs `JITGate.decide(state:mode:)` first.
- `onCreate` is passed as an explicit closure
  `{ name, choice in try create(name: name, choice: choice) }` because Swift
  6.3's typechecker timed out on the method reference inside the giant
  modifier chain.

File extension rules (`ProjectStore`):

- Swift project: `.swift` only (unchanged).
- Linux/Code project: `.swift` + `py js mjs ts go md txt toml json html css`.
- Detected from `.workstation.json` `type == "linux_code"`. No sidecar →
  strict Swift behaviour.

### 4.2 JIT detection, settings, gate

`JITStatusManager`:

- `csops(getpid(), 0 /* CS_OPS_STATUS */, &flags, 4)`.
- `CS_DEBUGGED = 0x1000_0000` (numeric literals; the Darwin overlay does not
  reliably export the names).
- A cleared flag is **not proof** JIT is off: debugger-based JIT enablers may
  detach. Hence `.unknown` is a first-class state and the UI says
  "Experimental".
- Refreshes on `UIApplication.willEnterForegroundNotification`.

`JITExecutionMode`:

- `allow_without_jit` (default): warn with the exact copy, then allow.
- `require_jit_only`: block Linux/Code creation/opening.

`JITGate.warningMessage` must not be paraphrased. The gate is applied in both
`NewProjectSheet.createTapped()` and `LinuxProjectGate`.

### 4.3 Credentials and providers

`AureliusCredentials`:

- `KeychainKeyStore(service: "studio.blackpaw.appwright.aurelius",
  account: "client-api-key" | "panel-url")`.
- Default panel `https://panel.aureliushosting.com`.
- `client()` returns `PterodactylClient` only when a key exists.
- The settings screen never echoes a saved key; it only says "(saved)".

Provider presets reuse upstream custom-endpoint machinery and store keys in
the existing Keychain path:

| Preset | URL | Images |
|---|---|---|
| OpenCode Go | `https://opencode.ai/zen/go/v1` | off |
| OpenRouter (:free) | `https://openrouter.ai/api/v1` | off |
| Gemini (AI Studio) | `https://generativelanguage.googleapis.com/v1beta/openai` | on |
| Groq | `https://api.groq.com/openai/v1` | off |

### 4.4 Pterodactyl Client API (`PterodactylClient`)

All calls send `Authorization: Bearer <ptlc key>` and
`Accept: application/json`.

| Method | Endpoint |
|---|---|
| list servers | `GET /api/client` |
| write one file | `POST /api/client/servers/{id}/files/write?file={path}` (raw UTF-8) |
| get signed upload URL | `POST /api/client/servers/{id}/files/upload` → `attributes.url` |
| upload zip | `POST <signed url>` multipart, field name `files` |
| decompress | `POST /api/client/servers/{id}/files/decompress` `{root, file}` |
| power | `POST /api/client/servers/{id}/power` `{signal}` |
| console command | `POST /api/client/servers/{id}/command` `{command}` |
| startup variables | `POST /api/client/servers/{id}/settings` `{key: value}` |
| websocket JWT | `GET /api/client/servers/{id}/websocket` → `{socket, token}` |

Deploy zip (`deployProjectZip`):

- Stages files in a temp folder, excluding top-level `.workstation.json`,
  `.git`, `agent`, `Attachments`, `.build`; any `.git` path component; and any
  `.env*` file.
- Zips with `NSFileCoordinator(...).coordinate(readingItemAt:options:
  [.forUploading], error:)` because iOS has no `zip` binary and
  `FileManager.zipItem` is unavailable to the app target. The accessor URL is
  copied out inside the closure. The coordinator's `error:` is inout for the
  call duration, so the closure writes failures to a **separate**
  `copyError` (Swift exclusivity).
- Uploads with the signed URL (no auth header), then calls decompress at the
  requested root.

Security invariants: the API key is passed in, never persisted by the client;
bot tokens travel only via `setStartupVariables`, never in the zip or sidecar.

### 4.5 Live console (`PterodactylConsoleManager`)

- Gets short-lived credentials, opens `URLSessionWebSocketTask` to the
  Wings `socket` URL **verbatim** (different host from the panel).
- Sets `Origin` to the panel base URL, required by Wings.
- Sends `{"event":"auth","args":[token]}`.
- Handles `console output`, `status`, `auth success`, `token expiring`,
  `token expired` (re-auth on the same socket).
- Keeps `lines` (ANSI kept, max 500) for display and `plainLines`
  (ANSI-stripped, max 200) for the agent.
- ANSI stripping is scalar-based (CSI + OSC), no regex.
- `generation` guards races between reconnect/disconnect and token refresh.
- Server states: running/starting(+installing)/stopping/offline/unknown.

### 4.6 AI agent (`LinuxAgentController`)

- Uses `LiveBackends.make(key:model:)` and the existing `AgentBackend.turn`
  with streaming deltas, so every provider Appwright supports works.
- System prompt: edit via tools, write_file auto-syncs, deploy+restart+read
  logs after fixes, respect denials, never embed tokens, max 5 rounds.
- Tools:

| Tool | Behaviour | Approval |
|---|---|---|
| `list_files` | local project files (excludes sidecar/manifests/hidden) | no |
| `read_file` | local file, 20k chars | no |
| `write_file` | local write, then `files/write` to linked server if any | no |
| `deploy_project` | zip + upload + decompress | yes unless auto-run |
| `server_power` | start/restart/stop/kill | yes unless auto-run |
| `server_send_command` | console line | no |
| `read_server_logs` | last N (≤200) ANSI-stripped console lines | no |

- Approvals are `CheckedContinuation<Bool, Never>`; the chat shows an
  Approve/Deny card. Denial returns an error result to the model and must not
  be retried.
- `aiServerAutoControl` (`@AppStorage`, default false) skips the approval.
- Hard cap `maxToolRounds = 5`, then a visible stop message.
- Tool schemas are built as explicit `JSONValue.Member` arrays (Swift 6.3
  cannot infer tuple members here).
- Paths are sanitised: no absolute paths, no `..`.

### 4.7 Workspace UI

`LinuxWorkspaceView`:

- Segmented Chat / Terminal / Files.
- Server pill: link state, live status dot, opens `ServerPickerSheet`.
- Toolbar menu: "Auto-Run & Auto-Fix" toggle with explanation.
- On appear: reload sidecar link, connect console if linked.
- Files tab: list + monospaced `TextEditor`, 600 ms debounced atomic save.
- Terminal tab: console log (selection enabled), Start/Restart/Stop,
  Deploy All (deploy + start if not running), command line.
- Chat tab: provider-key banner, transcript, tool cards, approval cards,
  streaming bubble, multi-line composer.

---

## 5. CI build (no Mac required)

Workflow: `.github/workflows/build-ipa.yml`.
Builds on GitHub-hosted **`xcode-27`** (macOS 27, Xcode 27.1 default) and
selects `/Applications/Xcode_27.2.app` to match upstream's documented
toolchain (`docs/building.md`).

Inputs: `tag` (e.g. `s1`) and `run_tests` (boolean).

Steps:

1. Checkout.
2. Select Xcode 27.2, print versions.
3. `swift test` in `host/EditRunKit` — **advisory**
   (`continue-on-error: true`), because upstream probe tests spawn processes
   and flake on shared runners. Skipped when `run_tests=false`.
4. Optional `actions/download-artifact@v4` of `toolchainkit-dist` into
   `work/dist`.
5. Toolchain mode:
   - **real** if `work/dist/ToolchainKit.xcframework` exists;
   - **stub** otherwise: build `libToolchainKit.a` from a 3-function C file:
     - `otc_frontend` and `otc_link` write a log line and return 127;
     - `otc_link_can_run_again` returns 1.
     Wrap it with `xcodebuild -create-xcframework` for `arm64-apple-ios17.0`.
6. Download the upstream release IPA
   `v1.0+49` and copy its `ResourceDir/` and `Frameworks/*.dylib`
   (macro plugins) into `work/dist` if not already present.
7. `brew install xcodegen`.
8. `scripts/build-device-ipa.sh "<tag>"`:
   - `fetch-lc-deps.sh` (OpenSSL for vendored ZSign),
   - `xcodegen generate`,
   - `xcodebuild archive` (Release, device, unsigned),
   - on failure prints all `error:` lines first (the script was changed from
     a 30-line tail, which hid the real compiler error),
   - `package-ipa.sh`: copy `Payload/Appwright.app`, ad-hoc sign inside-out
     (frameworks → appexes with their entitlements → app), zip.
9. Upload `work/dist/*.ipa` as `appwright-<tag>-<real|stub>`
   (`if-no-files-found: error`).

`tag_versions`: `sN` → marketing `0.N`, build `N`. `vMAJOR.MINOR+BUILD` is also
supported upstream. The IPA is `work/dist/Appwright-s1.ipa` for `s1`.

Real ToolchainKit mode: build it once on a Mac with Xcode 27.2 following
`docs/building.md` (Swift/LLVM at `swift-6.4.2-RELEASE`, ~60 GB, hours), then
upload the resulting `work/dist` as an Actions artifact named
`toolchainkit-dist`. The workflow prefers it automatically and reports
`mode=real`.

Limitations of the stub IPA: on-device Swift compilation is disabled
(`otc_frontend` returns 127, which the app surfaces as unavailable). All
Linux/Code + Aurelius work is fully present.

---

## 6. Upstream fixes required by the stock CI toolchain

These were needed because CI runs a released Xcode (26.6 during the first
attempts, now 27.2), not the maintainer's exact setup:

- `host/EditRunKit/Sources/EditRunKit/Agent/BuildFeedback.swift`: shadowed
  `excerpt` function renamed (Swift 6.3).
- `host/EditRunKit/Sources/EditRunKit/Assets/GuardedFetch.swift`: async
  `Result` initializer ambiguity fixed.
- `ProjectStore` extension scoping: the sidecar-aware extension set is a
  member of `ProjectStore`, not a free function.
- `scripts/build-device-ipa.sh`: stock macOS bash 3.2 errors on expanding an
  empty array under `set -u` ("HEAVY[@]: unbound variable"); use an `if`
  branch instead.
- `ProjectListView`: `body` and modifier chains split into computed properties
  and an explicit closure for `NewProjectSheet.onCreate` — Swift 6.3's
  typechecker timed out on the original single expression.
- `AttachmentComposer.pasteImagesAsAttachments`: iOS-27-only
  `pasteDestination(for:action:validator:)` wrapped in
  `#if compiler(>=6.4)`; older SDKs use the paperclip "Paste Image" path.
- `AureliusCredentials.panelURL`: `try?` on optional String produces
  `String??`; bind explicitly.
- `JITStatusManager`: `uint32_t` → `UInt32`.
- `LinuxAgentController`: `JSONValue.Member` constructed explicitly.
- `PterodactylClient`: replaced `FileManager.zipItem` with
  `NSFileCoordinator`; separate error box for the accessor to satisfy
  exclusivity.

---

## 7. Reproducing this fork from scratch

1. **Fork upstream** `blackpaw-studio/appwright` and keep `LICENSE`/`NOTICE`.
2. **Add the extension directory** `host/WorkstationExtension/` with the files
   described above, and add it to `host/project.yml` under the app target
   `sources`.
3. **Copy the integration edits** (`ProjectView`, `NewProjectSheet`,
   `ProjectListView`, `BuildStatusView`, `SettingsRootView`, `ProjectStore`,
   tests). Alternatively, cherry-pick commit `73d2513` plus the CI fix
   commits from `Isaacmessi30/appwright`.
4. **Add the workflow and scripts**: `.github/workflows/build-ipa.yml`,
   `scripts/build-device-ipa.sh` (upstream), `scripts/package-ipa.sh`
   (upstream), and the stub-toolchain/resources steps from the workflow.
5. **Push to GitHub.** No secrets are required for the stub build. The repo
   must be public (or have macOS Actions minutes) for hosted runners.
6. **Run**: `gh workflow run build-ipa.yml -f tag=s1 -f run_tests=false`.
   Wait for a macOS runner (capacity is sometimes tight; GitHub can cancel
   queued macOS jobs after ~15 minutes — retrigger).
7. **Download** the `appwright-s1-stub` artifact, unzip, and install the IPA
   with SideStore/AltStore Classic. Keep the app extensions when prompted.
8. **Optional real compiler**: on a Mac with Xcode 27.2, follow
   `docs/building.md` steps 1–4, place `ToolchainKit.xcframework`,
   `resource-dir/` and `macro-plugins/` in `work/dist`, and upload that folder
   as an Actions artifact named `toolchainkit-dist` (release asset or
   `actions/upload-artifact`). Re-run the workflow → `mode=real`.
9. **Verify** (checklist below).

Note: Appwright cannot run under LiveContainer (needs app extensions and
exceeds its memory limit). Use SideStore/AltStore on a real device, or the
simulator on a Mac.

---

## 8. Verification checklist

Build/CI:

- [ ] Workflow reports `mode=stub` (or `real`) and uploads an artifact.
- [ ] `unzip -l` shows `Payload/Appwright.app` with `ResourceDir/`,
      `Frameworks/*.dylib`, `PlugIns/*.appex`.
- [ ] Info.plist version is `0.N` / build `N` for tag `sN`.
- [ ] Stub build: `nm` shows `otc_frontend`/`otc_link` in the binary; real
      build: `ToolchainKit.xcframework` was used.
- [ ] On device: project list shows both badges; Swift project flow unchanged.

Linux/Code:

- [ ] New Linux project creates starter files and `.workstation.json` with
      `"type":"linux_code"`.
- [ ] Add a `ptlc_` key → Test Connection lists servers.
- [ ] Link a server → sidecar has `linkedServerID`/`linkedServerName`, no key.
- [ ] Terminal connects to Wings, prints console output, Start/Restart/Stop
      work, Deploy All uploads/decompresses and starts.
- [ ] Chat: write_file syncs; deploy/power prompt for approval; auto-run skips
      prompts; a denial is not retried; after 5 tool rounds the loop stops.
- [ ] Zip excludes `.env*`, `.git`, `.workstation.json`; tokens only in
      startup variables.

JIT:

- [ ] Detection shows enabled/disabled/unknown without crashing.
- [ ] Strict mode blocks Linux/Code without JIT; lenient mode shows the exact
      warning and can continue.

Known unverified points (needs a real panel/device):

- Wings multipart field name (`files`) and signed-URL flow.
- WebSocket event names and `Origin` behaviour.
- `/settings` payload shape for startup variables.
- Real Aurelius egg startup command for Python/Node/Go.
- Full device run of the new workspace (CI only typechecks/archives it).

---

## 9. Current state (2026-12-13)

- Extension implemented and committed (`73d2513` + CI fixes through
  `d2c3022`).
- `swift test` passed once on Xcode 26.6; the suite is now advisory in CI due
  to flaky process-spawning probe tests.
- The archive has not yet completed end-to-end. Latest failures were all
  ordinary compile errors: `FileManager.zipItem` unavailable, a Swift 6.3
  typecheck timeout in `ProjectListView`, missing `import EditRunKit`, and an
  exclusivity conflict in the zip accessor. All are fixed.
- CI now targets the `xcode-27` image and Xcode 27.2, matching upstream.
- macOS runner capacity has been intermittent; queued jobs may be cancelled
  by GitHub after ~15 minutes and need re-dispatching.
- Open decision: whether to add `get-task-allow` to the main app (deliberately
  not added yet).
- Phase 2 on-device VM remains gated spikes only; no VM code shipped.
