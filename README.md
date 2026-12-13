<p align="center"><img src="docs/img/banner.jpg" alt="KaM Remake for PS Vita" width="640"></p>

<p align="center">
  <a href="../../actions/workflows/build.yml"><img src="../../actions/workflows/build.yml/badge.svg" alt="build"></a>
  <img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="AGPL-3.0">
  <img src="https://img.shields.io/badge/platform-PS%20Vita-003791" alt="PS Vita">
</p>

An unofficial port of **[KaM Remake](https://www.kamremake.com)** (Knights and Merchants Remake) to the
PlayStation Vita. Native ARM build, vitaGL rendering, touch and buttons, music and sound.

| Main menu | Single player |
| :---: | :---: |
| ![menu](docs/img/menu.jpg) | ![single player](docs/img/single-player.jpg) |
| **In game** | **Build menu** |
| ![in game](docs/img/in-game.jpg) | ![build menu](docs/img/build-menu.jpg) |

<sub>Screenshots from Vita3K, 960×544.</sub>

## Install

You need a hacked Vita (HENkaku / Ensō), VitaShell, and **your own copy of the game data**.

1. Download `kamvita.vpk` from [Releases](../../releases) (or the latest [build artifact](../../actions)).
2. Game data: install [KaM Remake](https://www.kamremake.com/download/) on a PC, with the original
   *Knights and Merchants* data it asks for. Copy the KaM Remake folder to `ux0:data/kamremake/`.
3. `ur0:data/libshacccg.suprx` must exist (the shader compiler, extract it with
   [ShaRKBR33D](https://github.com/Rinnegatamante/ShaRKBR33D)).
4. Install the VPK with VitaShell and start **KaM Remake** from the LiveArea.

## Controls

| Input | Action |
| --- | --- |
| Touch | tap = click, long press / two-finger tap = right click, drag = pan, pinch = zoom |
| Left stick / D-pad | scroll the map |
| Right stick | mouse cursor (hover shows the house / road preview) |
| ✕ / ◯ | left / right mouse button |
| L / R | zoom out / in |
| Start / □ | menu, back |
| △ | jump to last alert |
| Select | pause |

## Settings

`ux0:data/kamremake/vita.cfg` is created on first start:

```ini
fps=30    # 20..60, lower = longer battery
cpu=333   # 333 or 444 MHz
gpu=166   # 166 or 222 MHz
```

## Build

CI ([build.yml](.github/workflows/build.yml)) builds the VPK on every push. Locally, inside the
`vitasdk/vitasdk` Docker image (with `fpc`, `git`, `patch`, `curl`):

```sh
scripts/build-fpc.sh     # FPC 3.2.4 Vita cross compiler (drl-vita recipe), into /opt/fpc-vita
scripts/fetch-deps.sh    # engine sources at pinned commits + our patches, into ref/
port/kam/build.sh        # -> port/kam/out/kamvita.vpk
```

Windows scripts (`port/kam/*.ps1`) and the port notes are in [docs/ROADMAP.md](docs/ROADMAP.md).

## How it works

| Part | From |
| --- | --- |
| Engine | [kam-remake-android](https://github.com/Vadim170/kam-remake-android) (KaM Remake r16397 with Android changes), patched in [`port/kam/patches`](port/kam/patches) |
| Pascal compiler | Free Pascal 3.2.4 + [drl-vita](https://github.com/xob0t/drl-vita)'s Vita patch + [`port/fpc`](port/fpc) |
| Vita runtime | [`port/rt`](port/rt): heap, threads, files, time for the FPC embedded RTL |
| Host | [`port/kam`](port/kam): vitaGL setup, input, cursor, music (minimp3 / vorbis), power settings |

## Credits and licenses

- **KaM Remake** by the KaM Remake team ([kamremake.com](https://www.kamremake.com)), AGPL-3.0.
- **kam-remake-android** by Vadim170, AGPL-3.0.
- **drl-vita** by xob0t: the FPC-on-Vita method and patch. The patch is downloaded at build time
  and is not part of this repository.
- [vitaGL](https://github.com/Rinnegatamante/vitaGL), [VitaSDK](https://vitasdk.org),
  [Free Pascal](https://www.freepascal.org), [Lazarus LazUtils](https://www.lazarus-ide.org),
  [PascalScript](https://github.com/remobjects/pascalscript), [minimp3](https://github.com/lieff/minimp3),
  OpenAL Soft, libogg / libvorbis.

This port is released under the [GNU AGPL-3.0](LICENSE), the license of KaM Remake.

*Knights and Merchants* is a trademark of its owners. This project is not affiliated with them,
with the KaM Remake team or with Sony. **No game data is included**: you need your own copy of the game.
