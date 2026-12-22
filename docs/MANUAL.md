# Fresco — operator manual

Version 0.3.0. Written in ASD-STE100 Simplified Technical English.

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

**CAUTION:** Projectors do not start their image at the same time to the millisecond. Macs have no genlock. The nodes show the same video frame, but the difference between two projectors can be up to one refresh (20 ms at 50 Hz). On slow movement, you cannot see this. On fast horizontal movement across an edge, you can possibly see it. To make this difference smaller, see 8.1.

**CAUTION:** The Design tab (chapter 7A) gives a calculated start position only. The calculation is correct only if the measurements of the ceiling and the projectors are correct. Always do the alignment of chapter 8 on site.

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

## 7A. Design the show before you go on site (Design tab)

Use the Design tab to plan the ceiling and the projectors on the MacBook. You do not need nodes or projectors for this.

Above the 3D view, there are two rows of controls:

- The view: **Projectors**, **Brightness**, **Canvas template** or **Show video**, and **Reset View**.
- The tool: **Look around** (drag to turn the view, scroll to zoom), **Push/pull** or **Aim**.

### 7A.1 Set the ceiling

1. Click the **Design** tab.
2. Select the **Shape** of the vault: flat, round barrel, pointed barrel, round cross vault or pointed cross vault.
3. Type the **Length** and the **Width** of the room in metres.
4. Type the **Wall height**. This is the height from the floor to the point where the vault starts.
5. Type the **Vault rise**. This is the height from the start of the vault to the top of the vault.
6. For a cross vault, set the number of **Bays**.

**NOTE:** If you do not know a dimension, measure it with a laser distance meter. An error of 1 m in the height gives an error of approximately 7 % in the image size.

### 7A.2 Set the projection area

You can project on a part of the ceiling only.

1. In **Projection area**, type **From (along)** and **To (along)** in metres. This is the part of the length that gets the image.
2. Type **Across** in percent of the curve. 0 % is one wall, 100 % is the other wall.
3. If Fresco shows **The canvas has a different shape than the area**, click **Fix Canvas**.

Result: a white line on the ceiling shows the area. The canvas now covers only this area.

### 7A.3 Set the side aisles and the keep-free zone

If the church has side aisles behind arcades (for example Sint-Elisabeth, Kortrijk):

1. Turn on **Side aisles behind arcades**.
2. Type the **Aisle depth**, the **Arch opening width**, the **Pier width** and the **Arch height (top)**. Measure the arch height from the floor to the top of the opening.
3. Type **First opening at**: the distance from the start of the room to the first arch opening.

Result: the 3D view shows the arches on both sides. Fresco tells you when light from a projector in an aisle hits a pier or the wall above the arches.

The keep-free zone is the area of the audience and the orchestra:

1. Turn on **Use a keep-free zone**.
2. Type the limits of the zone, or click **Whole Nave**.
3. Type the **Height**. Use the height of standing people, music stands and the tallest instruments.

Result: the zone shows as an orange block. Fresco tells you when a projector stands in the zone, and when light goes through the zone below this height.

**CAUTION:** Light that goes through the zone can make shadows of heads and instruments on the ceiling. Correct each warning before the show.

### 7A.4 Change the shape with push and pull

Real vaults are not perfect. You can change the shape by hand.

1. Above the 3D view, select **Push/pull**.
2. Set the **Brush** size and the **Strength**.
3. In the 3D view, drag up on the ceiling to raise it. Drag down to lower it.
4. To cancel the last change, click **Undo Last Stroke**. To remove all changes, click **Reset Push/Pull**.
5. Select **Look around** to move the view again.

To use a 3D scan of the ceiling:

**NOTE:** The LiDAR sensor of an iPhone or iPad measures to approximately 5 m only. For a high vault, use a photo scan (photogrammetry) app.


1. Click **Import Scan…**.
2. Set the up axis, the unit and the height of the lowest point of the scan.
3. Click **Choose File…** and select an OBJ, USDZ, PLY or STL file.

Result: the scan replaces the vault shape. Fresco uses the highest surface that faces down, so lamps under the vault do not change the shape.

### 7A.5 Put the projectors

1. On the **Setup** tab, set the columns, rows and overlap (see chapter 7). For crossed projection on a barrel vault, use 2 rows: one row for each half of the vault.
2. On the **Design** tab, select the **Placement**:
   - **Under the tiles, pointing up**: one projector below each tile.
   - **Crossed, from the sides**: each projector stands at the opposite side of the room and points across. The projectors for the left half of the vault stand on the right side, and the projectors for the right half stand on the left side. With side aisles, each lens goes to the centre of an arch opening.
3. For crossed placement, type the distance of the lens behind the arcade line. Type a negative value to put the lens in the nave.
4. Type the height of the lenses above the floor.
5. Click **Place Automatically**.

Result: Fresco puts one projector for each tile and sets its turn, tilt, roll and zoom. It links the projectors to the nodes in the order of the node list.

**NOTE:** Crossed projection gives a longer distance than projection from below. Make sure that the distance is in the focus range of the projector. If not, put the projectors higher or make the projection area smaller.

To aim one projector by hand:

1. Select the projector in the list.
2. Above the 3D view, select **Aim**.
3. Click the point on the ceiling where the centre of the image must go.

Result: the projector turns to that point. The zoom does not change.

To add or change one projector:

1. Click **Add** and select the projector model. You can use different models in one show.
2. Click the projector in the list or in the 3D view.
3. Change its position (along, across, height), its turn, tilt and roll, and its zoom.
4. Select its **Node**.

**WARNING:** Fresco does not know where the scaffolding, the lamps, the organ or the people are. Make sure that each projector position is safe and that nothing blocks the light.

### 7A.6 Examine the result

Select a view at the top of the 3D view:

| View | What it shows |
|---|---|
| **Projectors** | The colour of the projector that lights each point. Overlaps are lighter. Dark red: a part of the area that has no light. |
| **Brightness** | The brightness in lux. Blue is dark, red is 400 lux or more. |
| **Canvas template** | The canvas with a 1 m grid and the regions of the nodes. |
| **Show video** | The show video on the ceiling. |

If the canvas or the video shows upside down, turn on **Flip preview**.

Read the summary at the top of the inspector: the part of the area that has light, and the darkest and the mean brightness. Read the orange warnings. Examples:

- The distance is more than the focus range of the projector.
- Light hits a pier or the wall above the arches.
- Light goes through the keep-free zone.
- The light hits the ceiling at a very shallow angle.
- The pixels at the far edge of the image are much larger than at the near edge. The far edge is then softer and darker.

**NOTE:** The brightness is calculated from the lumens of the projector, the distance and the angle. It does not include the colour of the stone or the ambient light. Use it to compare positions, not as a measured value.

### 7A.7 Use the design

1. Click **Export Content Template…** to make a PNG for the content designers. The PNG has the canvas size, a 1 m grid, the bays and the regions of the nodes.
2. On site, after you connected the nodes, click **Send Starting Warp to Nodes…**. Each linked node gets its region and a warp from the design.
3. Then do the alignment of chapter 8. You only have to make small changes.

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

### 8.1 Make the timing difference between projectors smaller

Macs cannot lock the refresh of their outputs together (no genlock). The **Nodes** list on the Show tab shows, for each node, the time of its refresh compared with node 1 (for example **+4.2 ms**). The line above the list shows the largest difference.

To make the effect of this difference smaller:

1. Make the show video at the refresh rate of the projectors. Example: 60 fps for 60 Hz.
2. On the **Setup** tab, turn on **Frame blending**. Each node then mixes the two nearest video frames at each refresh. Movement becomes slightly softer, but the edges between projectors move together more smoothly.
3. Use a wider overlap (20 % or more) where there is fast movement.

**NOTE:** The difference can change after a node restarts. It cannot be more than one refresh (16.7 ms at 60 Hz).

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
| Design calculation | Height grid of the ceiling, 161 × 97 points for the analysis. Projectors as a pinhole lens with throw ratio and lens offset. |
| Design file | In the show file (`show.json`), with the ceiling, the side aisles, the keep-free zone, the push/pull changes, the scan and the projectors |
| Maximum number of nodes | 32 |
| Start delay after Play | 3 seconds |
