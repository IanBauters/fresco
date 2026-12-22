# Fresco — operator manual

Version 0.1.0. Written in ASD-STE100 Simplified Technical English.

Fresco shows one video as one image across many projectors. Each projector has its own Mac. One MacBook controls all the Macs. The edges between projectors blend. Each projection bends to fit the surface, for example a vaulted ceiling.

There are two apps:

| App | Where | Function |
|---|---|---|
| **Fresco** | The control MacBook | Find the nodes, align the projections, prepare the video, play, lock and unlock. |
| **Fresco Node** | Each projector Mac (node) | Show the projection. Play the video at the same time as all other nodes. |

---

## 1. Safety and limits

**WARNING:** Do not connect the show network to the internet. Fresco has no password. Any computer on the show network can find the nodes.

**WARNING:** Do not touch the power button of a node during the show. Software cannot block the power button.

**CAUTION:** Keep a copy of the show file (File › Export Show). Only the Mac that has the show file can unlock the nodes.

**CAUTION:** Projectors do not start their image at the same time to the millisecond. Macs have no genlock. The nodes show the same video frame, but the difference between two projectors can be up to one refresh (20 ms at 50 Hz). On slow movement, you cannot see this. On fast horizontal movement across an edge, you can possibly see it.

**NOTE:** When the show starts, all keyboards and mice on the nodes stop. The node screens show a red border. Only Fresco on the MacBook can release the nodes.

---

## 2. Equipment

- 1 MacBook with macOS 14 or later, and a USB-C to Ethernet adapter.
- 1 Mac for each projector, with macOS 14 or later. Apple silicon and Intel Macs are both correct.
- 1 network switch, gigabit, with sufficient ports. A router with DHCP is recommended (for example UniFi Cloud Gateway Ultra), but it is not necessary.
- 1 Ethernet cable for each Mac.
- 1 HDMI cable (or USB-C to HDMI adapter) for each projector. Keep HDMI cables short.

---

## 3. Prepare the Macs (one time)

Do these steps on each node Mac.

1. Install macOS. Use the same user account on all nodes.
2. Give the Mac a clear name. Use System Settings › General › About › Name. For example: `Fresco-01`.
3. Put a label with the same name on the Mac.
4. Set the desktop picture to black on all displays.
5. Turn off "Displays have separate Spaces" (System Settings › Desktop & Dock). The menu bar then shows only on the iMac screen.
6. Make sure that the iMac screen is the main display (the display with the menu bar).
7. Turn off automatic login protection: turn off FileVault, then turn on automatic login for the show user.
8. Set "Turn display off" and "Start Screen Saver" to Never.
9. Turn off automatic software updates.
10. Turn on Do Not Disturb permanently.
11. Turn off Wi-Fi and Bluetooth. Connect the Ethernet cable.
12. Copy **Fresco Node** to the **Applications** folder.
13. Open **Fresco Node** from the Applications folder.
14. When macOS asks for **Local Network** access, click **Allow**.
15. When macOS asks for **Accessibility** access, open System Settings › Privacy & Security › Accessibility and turn on **Fresco Node**. This gives the full input lock (see section 9).
16. Fresco Node closes and opens again by itself. This is correct: it now starts at each login, and it starts again after a problem.

**NOTE:** If you install a new version of Fresco Node, turn the Accessibility switch off and on again.

**NOTE:** To stop the automatic start, click **Fresco Node › Turn Off Automatic Start** in the menu bar.

---

## 4. Prepare the MacBook (one time)

1. Copy **Fresco** to the **Applications** folder.
2. Open **Fresco**.
3. When macOS asks for **Local Network** access, click **Allow**.

---

## 5. Connect everything

1. Connect all Macs and the MacBook to the switch.
2. Connect each projector to its Mac.
3. Start all node Macs. Fresco Node opens automatically.
4. On the MacBook, open **Fresco**.

Result: the nodes show in the list on the left. Each node gets a number. The iMac screens show the same number.

The projectors stay black. This is correct.

**NOTE:** If a node shows in the section **Controlled by another Fresco**, a different MacBook owns it. Click **Take Over** to control it from this MacBook. You cannot take over a node while it is locked.

---

## 6. Put the nodes in order

1. In the list on the left, drag the nodes into the correct order.
2. Click **Identify** (Setup tab). Each projector shows its number and colour.
3. Make sure that the numbers on the projectors agree with the order that you want.
4. Click **Identify** again to stop.

---

## 7. Set the canvas and the tiles

The canvas is the full image. Its size must be the size of the show video in pixels.

1. Click the **Show** tab.
2. Click **Choose Video…** and select the show video.
3. If Fresco asks to use the video size for the canvas, click **Use**.
4. Click the **Setup** tab.
5. Set the number of **columns** and **rows** of projectors.
6. Set the **overlap** in percent. Start with 15 %.
7. Click **Arrange Nodes**.

Result: the canvas preview shows one coloured tile for each node.

To move one node to a different tile:

1. Select the node in the list.
2. Click **Put in tile…** and select the tile.

---

## 8. Align the projections

Do these steps for each node.

1. Click **Grid** (test patterns).
2. Select the node in the list.
3. Click **Show grid on projector**. The projector shows green lines and white points.
4. In the warp editor, drag the points until the image is correct on the surface.
5. For small changes: click the editor, then use the arrow keys. One push moves the selected point by one projector pixel. Hold Shift to move by 10 pixels. Use **[** and **]** to select the previous or the next point.
6. If the surface is curved, add points. Click **+** next to the number of points.
7. Make sure that:
   - the circles of the Grid pattern are round,
   - the lines continue straight across the edges between projectors.
8. Click **Show grid on projector** again to stop.

Then do the blend and the colour:

1. Click **White**.
2. Look at the overlaps. Adjust **Blend gamma** until the overlaps have the same brightness as the rest. Then adjust **Curve**.
3. Click **Bars**. For each node, adjust **Brightness**, **Red**, **Green** and **Blue** until all projectors look the same.

Then check the synchronisation:

1. Click **Sync**.
2. Make sure that the white bar and the cyan bar stay continuous across all edges.
3. Make sure that the red flash comes on all projectors at the same time.
4. If one projector is always late, set a negative **Delay** for that node, in milliseconds.

**NOTE:** Fresco saves all settings immediately.

---

## 9. Prepare the show

1. Click the **Show** tab.
2. Make sure that there are no orange warnings under the video.
3. Click **Prepare Show**.

Fresco then does these steps:

1. It makes one file for each node from the show video. It uses only the part of the canvas that the node shows.
2. It sends each file to its node through the network.
3. The node checks the file (size and checksum). The node keeps the file only if it is correct.
4. The node loads the start of the video and waits.

Result: each node shows **armed**.

**NOTE:** Nodes that already have the correct file do not get it again.

**NOTE:** If you change the tile of a node after Prepare, its row shows **file out of date**. Click **Prepare Show** again. Changes to the warp, blend and colour do not need a new Prepare.

**NOTE:** Rendering takes approximately the length of the video for 10 nodes on an M1 MacBook. A show video in HEVC (H.265) is faster to read than ProRes on an M1.

---

## 10. Play the show

1. Make sure that all nodes show a green check in the **Nodes** list.
2. Click **Play** (or push Command-Return).

Result:

- All node screens show a red border and **PLAYING — LOCKED**.
- All keyboards and mice on the nodes stop.
- After 3 seconds, all projectors start the video at the same time.
- At the end of the video, all projectors go black at the same time.

If a node is not ready when you click Play, Fresco shows a list of the problems. Click **Play Anyway** only if the show must start. The nodes that are not ready stay black.

**To stop the show:** click **Black** (or push Command-.). All projectors go black immediately. The nodes stay locked.

**To play again:** click **Arm Again**, wait until all nodes show armed, then click **Play**.

---

## 11. Unlock the nodes

The nodes stay locked after the show. This prevents accidents.

1. Click **Unlock iMacs…** (Show tab or Show menu).
2. Click **Unlock**.

Result: the red borders go away. The keyboards and mice on the nodes work again.

**Input lock levels:**

| Level | Condition | What it blocks |
|---|---|---|
| Full | Accessibility access is on for Fresco Node | All keyboard and mouse input on the node. |
| Basic | Accessibility access is off | Keys and clicks to Fresco Node, app switching, Force Quit, log out, Dock and menu bar. Some system shortcuts (for example Spotlight) can possibly still open. |

The **Nodes** list shows **basic lock** for nodes that do not have the full lock.

---

## 12. If there is a problem

| Problem | Cause | Action |
|---|---|---|
| A node does not show in the list | The node is not on the network, or Local Network access is off | Check the cable. On the node, open System Settings › Privacy & Security › Local Network and turn on Fresco Node. |
| A node shows **clock not synced** | Network problem | Check the cable and the switch. Wait 2 seconds. |
| A node shows **not armed** | The file did not arrive, or the node restarted | Click **Prepare Show** again. |
| A node shows **too hot** | The Mac is too hot | Give the Mac more air. |
| A node restarts during the show | Software problem | Wait. Fresco Node starts again in approximately 3 seconds and continues the video at the correct frame. |
| The MacBook stops during the show | — | The nodes continue the video and go black at the end. Open Fresco again (or use a different Mac with the show file) to unlock the nodes. |
| **dropped** frames show for a node | The node cannot decode the video fast enough | Prepare again with a smaller canvas, or close other apps on the node. |

---

## 13. Technical data

| Item | Value |
|---|---|
| Clock synchronisation | UDP port 7700, 10 times a second, precision better than 1 ms on a wired network |
| Node discovery | Bonjour, service type `_fresco._tcp` |
| Control and files | TCP, ports chosen by macOS |
| Node files | `~/Movies/Fresco` on each node |
| Rendered files | `~/Movies/Fresco Renders` on the MacBook |
| Show file | `~/Library/Application Support/Fresco/show.json` on the MacBook |
| Video codec of node files | HEVC (H.265) Main, 8-bit 4:2:0. H.264 if HEVC is not available. One key frame each second. |
| Maximum node file size | 3840 pixels on the longest side |
| Maximum number of nodes | 32 |
| Start delay after Play | 3 seconds |
