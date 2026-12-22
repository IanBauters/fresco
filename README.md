# Fresco

Fresco shows one video as one seamless image across many projectors, one Mac per projector, all controlled from one MacBook. It was made for a 29 × 17 m church ceiling with 10 projectors.

- **Fresco** (MacBook): finds the nodes, aligns each projection (grid warp, automatic edge blend, colour), renders one file per node from the show video, sends and checks the files, then plays, locks and unlocks.
- **Fresco Node** (one per projector Mac): full-screen output on the projector, plays its file on a shared clock, shows its number on its own screen, locks keyboard and mouse during the show.

The operator manual is in [docs/MANUAL.md](docs/MANUAL.md), written in ASD-STE100 Simplified Technical English.

## Build

Only the Command Line Tools are needed (`xcode-select --install`), no Xcode.

```
./build.sh          # builds build/Fresco.app and build/Fresco Node.app (universal: Apple silicon + Intel)
./build.sh test     # also builds and runs the self-tests
```

Every push builds both apps and runs the self-tests on GitHub (Actions). The built apps are attached to each run as `Fresco.zip` and `Fresco-Node.zip`.

## How it works

- **Shared clock.** Every node syncs its clock with the MacBook over UDP, 10 times a second, using only the fastest round trips. On a wired network the error is well under 1 ms.
- **Timeline, not "press play together".** Play sets a start time on the MacBook's clock, 3 s ahead. At every refresh, each node shows the frame that belongs to the moment that refresh reaches the projector. A late frame is skipped, never shown late, so nodes cannot drift. A node that restarts during the show continues at the correct frame.
- **One file per node.** Prepare decodes the show video once on the MacBook, crops it on the GPU for every node in parallel, and encodes each crop with the hardware encoder (HEVC, or H.264 if HEVC is not available). Warp, blend and colour stay live on the node, so alignment can change after Prepare.
- **Files on their own connection.** Files go over a separate TCP connection with flow control (4 × 1 MiB in flight). The node writes to a temporary file, checks size and SHA-256, and only then keeps it.
- **Automatic edge blend.** Each node knows every region. At each pixel its weight is its distance to its own inner edge divided by the sum for all regions there. Edges on the canvas border never fade. Blend gamma and curve are global.
- **Design before the site.** A 3D model of the vault (shape, push/pull, or an imported scan) with side aisles, arcades and a keep-free zone for audience and orchestra. Virtual projectors show coverage and brightness. Fresco places them under the tiles or crossed from the sides (lens in the arch openings), warns about blocked light and shadows, and sends a starting warp to each node.
- **Frame blending.** Macs have no genlock. Each node can mix the two nearest frames at each refresh, and Fresco shows how far the refresh moments of the nodes are apart.
- **Grid warp.** 2 × 2 to 17 × 17 control points per projector, with a Catmull-Rom surface through them.

## Safety

- Projectors are black unless a pattern or the show is running. A node that is not in the show stays black.
- The node's status, number and warnings show on the iMac's own screen, never on the projector. The cursor never shows on the projector.
- Each node obeys only the MacBook that owns it (a random show token, stored in the show file). Another MacBook can take over a node only after confirmation, and never while it is locked.
- File names are checked (no paths). The node keeps 4 GB of disk free. Messages larger than 4 MiB close the connection.
- Play checks that every node is connected, synced and armed with the correct file. Otherwise it lists the problems and asks for confirmation.
- During the show the nodes are locked: kiosk mode, input dropped, and with Accessibility access a system-wide event tap drops all keyboard and mouse input. Only the MacBook can unlock them.
- Fresco Node installs a user LaunchAgent: it starts at login and restarts after a crash (within about 3 s), then rejoins the show at the correct frame.
- If Fresco restarts on the MacBook during a show, it leaves the nodes' program and lock alone until the operator presses a button.
- Quitting Fresco while the nodes are locked asks for confirmation.

## Repository

```
Sources/Shared      protocol, framing, clock, geometry, media, transfer, decoder, crop renderer
Sources/Node        Fresco Node app
Sources/Conductor   Fresco app (SwiftUI)
Resources           Info.plists, Shaders.metal
Tests               self-tests (framing, names, mesh, blend, crop, clock, transfer, render and decode)
docs                manual and handoff notes
```
