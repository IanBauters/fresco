# Fresco — notes for the next developer

Read this before you change anything. Ian Bauters (Filmwright) owns the project.

## Working with Ian

- Explain the plan first. Change nothing until he says "build".
- No Xcode. `build.sh` uses `swiftc` from the Command Line Tools. Shaders are compiled at runtime from `Resources/Shaders.metal` (the CLT has no `metal` compiler; CI checks the shader with Xcode's).
- He is not an admin on his MacBook. Apps go in /Applications.
- British English in UI and docs. No mention of Claude in release notes or the apps.
- Update `docs/MANUAL.md` with every build, in ASD-STE100 Simplified Technical English.
- When something is not possible as asked, say the limitation first, then the workaround.

## The show

One pre-rendered video as one seamless image on a church ceiling (29 × 17 m), 10 projectors, one Mac per projector. First test: 4 projectors in a 2 × 2 grid.

- Control: MacBook Pro M1 running **Fresco**.
- Nodes: 10 × iMac 21.5-inch 2019 (6-core i5 3 GHz, Radeon Pro 560X 4 GB, 16 GB, 256 GB SSD), clean-installed macOS Sequoia 15.8, running **Fresco Node**.
- Offline wired network (UniFi gateway + 16-port switch recommended; works without a router too).
- Out of scope: audio, content design, projectors, Mac preparation.

## Decisions already taken (with Ian)

- Native Mac app only for control (no web page): nothing else on the network can send commands.
- Each node gets its own file, rendered on the MacBook (crop only, at most 3840 px). Warp, blend and colour stay live on the node.
- Play locks the nodes. They stay locked after the end-to-black until Ian unlocks them from the MacBook.
- One video per show, no cue list. Loop is a test option only.
- Repo: private `IanBauters/fresco`. CI builds on `macos-15-intel` (arm64 runners had no capacity). Artifacts: `Fresco.zip`, `Fresco-Node.zip`.

## Architecture

| Part | File |
|---|---|
| Protocol, show model types | `Sources/Shared/Protocol.swift` |
| Length-prefixed frames over TCP (4 MiB max) | `Sources/Shared/Framing.swift` |
| UDP clock (node pings 10/s, median offset of fastest 25 %) | `Sources/Shared/Clock.swift` |
| Catmull-Rom warp mesh, CPU blend maths, crop planning | `Sources/Shared/Geometry.swift` |
| Node media folder, name checks, manifest | `Sources/Shared/Media.swift` |
| File transfer (separate connection, 4 × 1 MiB window, SHA-256) | `Sources/Shared/Transfer.swift` |
| Decoder with 6-frame queue, frame choice by shared time | `Sources/Shared/VideoDecoder.swift` |
| One-pass crop renderer (decode once, GPU crop, N hardware encoders) | `Sources/Shared/CropRenderer.swift` |
| Node: render thread with CAMetalDisplayLink | `Sources/Node/Renderer.swift`, `Resources/Shaders.metal` |
| Node: windows, playback, status, lock | `Sources/Node/NodeController.swift`, `StatusWindow.swift`, `InputLock.swift` |
| Node: Bonjour, ownership, control, receiving files | `Sources/Node/NodeNetwork.swift` |
| Node: LaunchAgent (start at login, restart after crash) | `Sources/Node/AutoStart.swift` |
| Conductor: network engine (sends only what changed; lock before program) | `Sources/Conductor/Engine.swift` |
| Conductor: show state, prepare, play, lock | `Sources/Conductor/ShowModel.swift` |
| Design maths: vault height field, arc-length canvas mapping, projector model, lux, planner, auto-placement, scan import | `Sources/Shared/Design.swift` |
| Conductor: design actions (sculpt, scan, template, apply warp) | `Sources/Conductor/DesignActions.swift` |
| Conductor: Design tab (SceneKit view, inspector) | `DesignScene.swift`, `DesignView.swift` |
| Conductor: SwiftUI views | `FrescoApp.swift`, `NodeListView.swift`, `SetupView.swift`, `WarpEditor.swift`, `ShowView.swift` |
| Self-tests | `Tests/main.swift` (`./build.sh test`) |

Uniform layout of the shader is documented at the top of `Shaders.metal`. The blend in the shader and `BlendMath.weight` must stay identical.

## Safety rules in the code (keep them)

- Projector black by default; status and warnings only on the built-in screen; blank cursor on the projector.
- Ownership token: a node obeys only its owner; take-over needs confirmation and is refused while locked. Transfers only from the connected owner, never while locked.
- While locked the node ignores patterns, overlays, media deletion and transfers; only program (black/video) and unlock are accepted. Quit is refused.
- After launch, Fresco does not send program or lock until the operator acts (`inControl`), so a restart of Fresco never stops or unlocks a running show. It adopts the nodes' lock state.
- Node IDs come from the hardware UUID (safe with cloned disks).

## Status (0.3.0)

0.3.0 adds side aisles with arcades (arch openings, piers; light that hits a pier or the wall above the arches is blocked in the analysis and warned), a keep-free zone (projector in zone, light through the zone below its height), crossed placement (projector at the opposite side, lens centred in a free arch opening, Aim.fit for zoom, orientation A/B), an Aim tool (click the ceiling), warnings for shallow angle and pixel-size spread, a dark control bar and lighter colour outside the area. Sint-Elisabethkerk Kortrijk: smooth barrel vault without ribs, round arcades with side aisles both sides, chandelier near the choir, big side windows. Measurements still to take on site.

### 0.2.0

0.2.0 adds the Design tab (3D vault, push/pull, scan import, virtual projectors with Epson EB-L260F preset, coverage and lux, starting warp, content template), frame blending and refresh-phase display (no genlock possible on Macs; see manual 8.1). Ian keeps 10 projectors on a part of the ceiling, not all 29 × 17 m. First site: Sint-Elisabethkerk, Kortrijk (no plans available; measure on site). The SceneKit texture orientation is not verified on a Mac: there is a Flip preview toggle.

Compiles for Apple silicon and Intel; 99 self-tests pass on an Intel Mac (clock, transfer, HEVC render, decode, crop orientation, blend, mesh). **Not yet tested on real hardware with projectors.** First real test: 2 nodes + MacBook, then 4 in 2 × 2.

## Ideas for later (not agreed)

- Two projectors per node (iMac HDMI + Thunderbolt) — offered, not chosen.
- Masks (paint or draw areas that stay black: windows, lamps).
- Finer warp grid than 17 × 17 if the vault needs it.
- Black-level compensation in the overlaps.
- DMG packaging.
