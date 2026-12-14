<p align="center"><img src="docs/img/banner.jpg" alt="Knights and Merchants Remake (KaM Remake) running on the PlayStation Vita" width="640"></p>

<h1 align="center">KaM Remake for PS Vita: Knights and Merchants on the PlayStation Vita</h1>

<p align="center">
  <b>Knights and Merchants Remake as a native PlayStation Vita homebrew game (VPK).</b><br>
  The classic medieval castle-building strategy game, rebuilt for a handheld: full single player,
  campaigns and tutorials, a build wheel on L, an analog cursor, the rear touch pad, music and sound.
</p>

<p align="center">
  <a href="../../actions/workflows/build.yml"><img src="../../actions/workflows/build.yml/badge.svg" alt="build status"></a>
  <a href="../../releases"><img src="https://img.shields.io/badge/download-VPK-003791" alt="download VPK"></a>
  <img src="https://img.shields.io/badge/platform-PS%20Vita%20%7C%20PS%20TV-003791" alt="PS Vita, PS TV">
  <img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="AGPL-3.0">
</p>

---

**KaM Remake** is the community remake of the classic real-time strategy and city-building game
*Knights and Merchants: The Shattered Kingdom* (Joymania, 1998). Build a medieval economy (woodcutters,
farms, mills, bakeries, mines, smithies), train an army and win the campaigns.

This project ports it to the Vita as a real native game, not an emulator or a stream: the Pascal engine
is compiled to ARM code with Free Pascal, drawn with vitaGL, and driven by controls designed for the
PS Vita instead of a mouse and keyboard. It runs on a hacked PS Vita (1000 / 2000) and the PS TV.

| Main menu | Build wheel (hold or tap L) |
| :---: | :---: |
| ![KaM Remake main menu on PS Vita](docs/img/menu.jpg) | ![KaM Remake build wheel on PS Vita: houses on a ring, road / field / vineyard on the D-pad](docs/img/build-wheel.jpg) |
| **Placing a house** | **Single player** |
| ![Placing a storehouse with the analog cursor, button hints at the bottom right](docs/img/placing.jpg) | ![KaM Remake single player map list on PS Vita](docs/img/single-player.jpg) |
| **In game, side panel open** | **Side panel build page** |
| ![KaM Remake gameplay on PS Vita](docs/img/in-game.jpg) | ![KaM Remake build menu on PS Vita](docs/img/build-menu.jpg) |

<sub>Screenshots at the Vita's native 960×544.</sub>

## Features

- **Native speed**: ARM build at up to 444 MHz, batched OpenGL drawing, C zlib for loading and saving,
  saves written on a background thread (no autosave hitch), game sprites loaded on the spare cores
  while the menu starts.
- **Battery friendly**: CPU / GPU clocks follow the load, idle screens draw fewer frames.
- **Made for the Vita**: a build wheel on L (every house in a fixed place, tap L to keep it open),
  full-screen map with a side panel on Start, an analog cursor on the right stick, the rear touch pad
  as a second hand (drag the map, pinch to zoom), a button bar that always shows what the buttons do
  right now, D-pad menus with a focus ring, **Continue** on the main menu.
- **Full game**: single player maps, campaigns, tutorials, music and sound effects, every language of KaM Remake.
- **Your data stays yours**: no game data is included or downloaded.

## Install

You need a hacked Vita or PS TV (HENkaku / h-encore / Ensō), VitaShell, and **your own copy of the game**.

1. Download `kamvita.vpk` from [Releases](../../releases) (or the latest [build artifact](../../actions)).
2. Game data: install [KaM Remake](https://www.kamremake.com/download/) on a PC, together with the original
   *Knights and Merchants* data it asks for. Copy the whole KaM Remake folder to `ux0:data/kamremake/`.
3. `ur0:data/libshacccg.suprx` must exist (the shader compiler). Extract it with
   [ShaRKBR33D](https://github.com/Rinnegatamante/ShaRKBR33D) if you don't have it.
4. Install the VPK with VitaShell and start **KaM Remake** from the LiveArea.

## Controls

### In game

| Button | Action |
| :---: | --- |
| <img src="docs/img/buttons/lstick.svg" height="24" alt="Left stick"> | Scroll the map (zoom: pinch on the rear pad or the screen) |
| <img src="docs/img/buttons/rstick.svg" height="24" alt="Right stick"> | Move the cursor (house and road previews follow it) |
| <img src="docs/img/buttons/cross.svg" height="24" alt="Cross"> | Select, build, press buttons (left click) |
| <img src="docs/img/buttons/r.svg" height="24" alt="R"> | Order: walk, attack (right click). Hold R and push the right stick to choose the facing. In build mode R places: hold R and steer for long roads |
| <img src="docs/img/buttons/circle.svg" height="24" alt="Circle"> | Cancel: leave build mode, let go of the selected house or troop, close the open panel |
| <img src="docs/img/buttons/square.svg" height="24" alt="Square"> | Build menu (side panel) |
| <img src="docs/img/buttons/l.svg" height="24" alt="L"> | Build wheel. Right stick points at a house, D-pad picks road / field / vineyard / erase, R turns the page (basics, food, industry, military). Hold L and release to take it, or tap L: the wheel stays open, L / R turn the pages, Cross takes it |
| <img src="docs/img/buttons/dpad.svg" height="24" alt="D-pad"> | Walk through the side panel buttons (<img src="docs/img/buttons/cross.svg" height="16" alt="Cross"> presses) |
| <img src="docs/img/buttons/triangle.svg" height="24" alt="Triangle"> | Go to the last alert |
| <img src="docs/img/buttons/start.svg" height="24" alt="Start"> | Tap: side panel on / off. Hold: game menu |
| <img src="docs/img/buttons/select.svg" height="24" alt="Select"> | Pause |
| <img src="docs/img/buttons/touch.svg" height="24" alt="Touch screen"> | Tap = click, long press or two-finger tap = order, drag = scroll, pinch = zoom |
| <img src="docs/img/buttons/rear.svg" height="24" alt="Rear touch pad"> | Slide one finger = drag the map, pinch = zoom, two-finger tap = side panel on / off |

The map fills the screen. The side panel slides in and out with Start (D-pad and Square open it too).
Selecting a house brings its page in; Circle lets go of the house and the panel leaves again.
Houses keep their place on the build wheel; the ones the map has not unlocked yet are shaded.
The main menu starts with **Continue**: your newest save in one press. Touch, the stick cursor and the
D-pad each keep their own place: a tap does not move the stick cursor. While an order is held the map
stays still and the cursor stays on the target; on release it returns there.

### Menus

| Button | Action |
| :---: | --- |
| <img src="docs/img/buttons/dpad.svg" height="24" alt="D-pad"> <img src="docs/img/buttons/lstick.svg" height="24" alt="Left stick"> | Move the highlight (inside a list: change the selection) |
| <img src="docs/img/buttons/cross.svg" height="24" alt="Cross"> | Press |
| <img src="docs/img/buttons/circle.svg" height="24" alt="Circle"> | Back |
| <img src="docs/img/buttons/l.svg" height="24" alt="L"> <img src="docs/img/buttons/r.svg" height="24" alt="R"> | Page through lists |
| <img src="docs/img/buttons/rstick.svg" height="24" alt="Right stick"> | Free cursor |
| <img src="docs/img/buttons/rear.svg" height="24" alt="Rear touch pad"> | Slide to scroll lists |

## FAQ

**Can I play Knights and Merchants on the PS Vita?** Yes: install this VPK on a hacked Vita or PS TV
and add the game data from your own copy (see Install).

**Is the game included?** No. The port contains no game data. KaM Remake is free, but it needs the data
of the original *Knights and Merchants* (Steam / GOG "Knights and Merchants" or a CD).

**Which consoles?** PS Vita 1000 (OLED), PS Vita 2000 (slim) and PS TV, on HENkaku / h-encore / Ensō.
The PS TV has no touch screen or rear pad: zoom with L3 / R3 (press the sticks) on the controller.

**Multiplayer, map editor?** Not yet: the port is single player (campaigns, single maps, tutorials, saves).

**How long does the battery last?** The clocks follow the load and idle screens draw fewer frames;
`fps=30` (the default) is the battery-friendly setting. See Settings.

**Found a bug?** Open an [issue](../../issues/new/choose) and attach `ux0:data/kamremake/kam.log`.

## Settings

`ux0:data/kamremake/vita.cfg` is created on first start. Edit it with VitaShell and restart the game.

```ini
fps=30       # 20..60, lower = longer battery life
power=auto   # auto = clocks follow the load, max = always the top clock
cpu=444      # top clock: 444 (GPU 222) or 333 (GPU 166)
```

With `power=auto` the game picks the lowest CPU / GPU clock (222, 333 or 444 MHz) that keeps the frame
rate, jumps to full speed while loading, and draws idle menus and a paused game at 15 frames a second.

## Build from source

CI ([build.yml](.github/workflows/build.yml)) builds the VPK on every push. Locally, inside the
`vitasdk/vitasdk` Docker image (with `fpc`, `git`, `patch`, `curl`):

```sh
scripts/build-fpc.sh     # FPC 3.2.4 Vita cross compiler (drl-vita recipe), into /opt/fpc-vita
scripts/fetch-deps.sh    # engine sources at pinned commits + our patches, into ref/
port/kam/build.sh        # -> port/kam/out/kamvita.vpk
```

Windows scripts (`port/kam/*.ps1`) and the porting notes are in [docs/ROADMAP.md](docs/ROADMAP.md).

## How it works

| Part | From |
| --- | --- |
| Engine | [kam-remake-android](https://github.com/Vadim170/kam-remake-android) (KaM Remake r16397 with Android changes), patched in [`port/kam/patches`](port/kam/patches) |
| Pascal compiler | Free Pascal 3.2.4 + [drl-vita](https://github.com/xob0t/drl-vita)'s Vita patch + [`port/fpc`](port/fpc) |
| Vita runtime | [`port/rt`](port/rt): heap, threads, files and time for the FPC embedded RTL |
| Host | [`port/kam`](port/kam): vitaGL setup, draw batching, input, cursor, boot screen, music (minimp3 / vorbis), clocks |

## Credits and licenses

- **KaM Remake** by the KaM Remake team ([kamremake.com](https://www.kamremake.com)), AGPL-3.0.
- **kam-remake-android** by Vadim170, AGPL-3.0.
- **drl-vita** by xob0t: the FPC-on-Vita method and patch. The patch is downloaded at build time
  and is not part of this repository.
- [vitaGL](https://github.com/Rinnegatamante/vitaGL), [VitaSDK](https://vitasdk.org),
  [Free Pascal](https://www.freepascal.org), [Lazarus LazUtils](https://www.lazarus-ide.org),
  [PascalScript](https://github.com/remobjects/pascalscript), [minimp3](https://github.com/lieff/minimp3),
  OpenAL Soft, libogg / libvorbis, zlib.
- Button glyphs in [`docs/img/buttons`](docs/img/buttons) are drawn for this project
  ([make_buttons.py](docs/img/buttons/make_buttons.py)).

This port is released under the [GNU AGPL-3.0](LICENSE), the license of KaM Remake.

*Knights and Merchants* is a trademark of its owners. PlayStation and PS Vita are trademarks of
Sony Interactive Entertainment. This project is not affiliated with them or with the KaM Remake team.
**No game data is included**: you need your own copy of the game.
