# RecWar Remake

A modernized remake of **RecWar (Recreational Warfare)**, the 2002 top-down vehicle shooter by **Willem Janssen**, built in Godot 4.4.

![RecWar Remake](docs/images/deathmatch.png)

Physics, weapon values and bot behaviour are based on a study of the original `RecWar.exe`, to stay as close to it as possible.

## Play

Download the zip file from [Releases](https://github.com/bsorhann/recwar-remake/releases/latest), extract it and run `RecWar.exe` (Windows 10/11, 64-bit). There is nothing to install. The first start takes a few seconds longer because the game prepares its graphics.

Windows may warn about an unknown publisher because the file is not signed: choose **More info > Run anyway**.

## Features

**From the original**
- Tank, hovercraft and hummer, with all eight weapons and self-destruct
- Deathmatch, Team War and Capture The Cow
- Bots that find their way, play their role and take orders
- Splitscreen for two players

**New**
- Online play for up to 4 people: room list, passwords, chat and bots
- LAN play with automatic discovery, no server or internet needed
- Host migration online: when the host leaves, the player with the best connection takes over the running match
- Splitscreen and network play at the same time
- Gamepad support with vibration and remappable buttons
- Built-in map editor with undo, symmetry and test matches
- Widescreen, fullscreen, view distance, VSync and FPS limit options

## Screenshots

<p>
  <img src="docs/images/river-fight.png" alt="Tanks fighting in a river between two bridges" width="49%">
  <img src="docs/images/concrete-walls.png" alt="Explosions behind concrete walls" width="49%">
</p>
<p>
  <img src="docs/images/bunker.png" alt="Bunker next to the water" width="49%">
  <img src="docs/images/four-teams.png" alt="Four teams fighting for a cow" width="49%">
</p>
<p>
  <img src="docs/images/capture-the-cow.png" alt="Capture The Cow" width="49%">
  <img src="docs/images/splitscreen.png" alt="Splitscreen match" width="49%">
</p>
<p>
  <img src="docs/images/scoreboard.png" alt="Scoreboard" width="49%">
  <img src="docs/images/map-editor.png" alt="Map editor" width="49%">
</p>

<img src="docs/images/menu.png" alt="Main menu">

## Default controls

| | Player 1 | Player 2 | Gamepad (Xbox) |
|---|---|---|---|
| Drive | Arrow keys | E, D, S, F | Left stick |
| Fire | Ctrl | Z | RT or A |
| Change weapon | Shift | A | X |
| Rotate turret | , and . | W, R | LB, RB |
| Drop mine | Enter | X | B |
| Self-destruct | \ | C | Back |
| Horn | Backspace | Q | Y |
| Scoreboard (hold) | Tab | Tab | Right stick press |

On keyboards without a `\` key of its own (such as Turkish Q), self-destruct is Delete. Everything can be changed in **Options > Configure controls**.

## The original game files

`original/recwar.zip` is Willem Janssen's original freeware package, included **unchanged** (MD5 `20fa5e86a120854274fb5cebfaeb3577`). Its graphics, sounds and maps belong to him and are covered by the licence in its own `Readme.txt`, not by this repository.

The remake reads them from that package on the player's computer and enlarges the graphics there. No modified copies are distributed. The game is free and must stay free.

I tried to reach Willem, but the address in the game no longer works. **Willem, if you see this: please open an issue.** I would love to hear from you, and I will change or remove anything you want.

## Code

| File | What it does |
|---|---|
| `scripts/match.gd` | Game rules, physics, weapons |
| `scripts/bot.gd` | Bot AI |
| `scripts/pack.gd` | Reads the original package and enlarges the graphics on the GPU |
| `scripts/net.gd` | Connection and rooms |
| `scripts/lan.gd` | LAN discovery and the built-in server |
| `scripts/netplay.gd` | Online sync, prediction, lag compensation, host migration |
| `scripts/editor.gd` | Map editor |
| `scripts/menu.gd`, `classic.gd` | Main window and its classic Windows look |
| `scripts/pad.gd` | Gamepad |

Open the folder in Godot 4.4.1 or newer and press F5 to run it. Physics run at 120 steps per second. One player's PC simulates a network match; the [relay server](https://github.com/bsorhann/recwar-relay) only lists rooms and forwards messages.

More details, including the values read from the original, are in [docs/notes.md](docs/notes.md).

## Credits

- **Willem Janssen**: creator of RecWar
- **Batuhan Semih Orhan**: modernized remake

This is a fan project and is not affiliated with the original author.
