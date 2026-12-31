# Developer notes

## Values read from the original

| What | Value |
|---|---|
| Armour | Tank 160, others 100 (at 100% armour) |
| Machine gun | 50 bullets, one every 50 ms (hovercraft 16 ms), damage 4, reload 1 s |
| Railgun | damage 75, 1 s |
| Cluster bomb | 40 pieces, each 30 damage within 30 units, 1.5 s |
| Rockets | clip of 6 (Hummer 12), 40 damage within 30 units, reload 1.5 s |
| Homing and guided missile | 90 damage within 60 units, 1.5 s |
| BFG | 50 per second within 150 units, 160 damage on impact, 2.5 s |
| Mine | damage 50, at most 10, lives for 1 minute |
| Self-destruct | up to 300 damage within 200 units |

## Differences from the original

- Bullet hits do not depend on the frame rate (the original could miss them at low FPS).
- Widescreen shows more of the map on the sides. **Options > Display and sound** has the modern settings.
- Current gamepads instead of the old joystick support.
- Up to 4 people and 24 bots in a network game.

## During a match

- `Esc` opens the menu, `Esc` again or CONTINUE returns to the match. Single player pauses; network games keep running.
- `Tab` (hold): scoreboard. `T`: chat. `M`: change team. `P`: pause. `N`: names. `F11`: fullscreen.
- Numpad `0-9`, or `B` without a numpad: orders for your bots in Capture The Cow. Player 2 uses the digit keys.

## The original package

`original/recwar.zip` is never changed. `scripts/pack.gd` reads maps, texts and sounds from it and enlarges the graphics on the GPU at the first start. The result is kept in `user://art.bin`. Its licence does not allow distributing changed copies without permission, so the enlarged graphics are neither in this repository nor in the exe.

## Your own maps

`.map` files in the `maps` folder next to `RecWar.exe` join the level list (**Maps...** in the menu opens the folder; when run from the Godot editor it is `user://maps`). Make them with the built-in **Map editor** or the original `MapEditor.exe`. Limits: 1000 x 1000 tiles, and your own textures can be added at the end of `maps/TextureList.txt` (`name kind friction power` plus `name.bmp`). Network games allow 125 x 125 tiles and only the built-in textures; the host sends the map to the others.

Editor shortcuts: `B` brush, `E` rectangle (Shift: frame), `G` fill, `S` select, `R` rotate, `M` mirror, `Ctrl+Z/Y`, `Ctrl+C/X/V`, right click picks a tile, wheel zooms, middle button pans, `F` fits, `F5` tests.

## Network

- **Internet:** the third and fourth main buttons open the room list. The **Host** box holds the relay address; the default is `DEFAULT_SERVER` in `scripts/net.gd`. Rooms can have a password. If the host leaves, crashes or stays silent for 8 seconds, the player with the best connection takes over. Scores, teams, cows, mines, bots and positions are kept; only bullets in the air are lost.
- **LAN:** pick **Play over: Local network (LAN)** when creating a game. It uses TCP and UDP ports 47800-47803, so the firewall must allow the game on private networks. If a room does not appear, type the host's address (such as `192.168.1.20`) into the Host box. A LAN room closes when its host leaves.
- Everyone needs the same version. Raise `VER` in `scripts/net.gd` whenever the packets change.

## Exporting

Use the `Windows` preset. Godot does not write the icon into the exe by itself: run `tools/build_icon.py` on the export template and select the result under Custom Template > Release.
