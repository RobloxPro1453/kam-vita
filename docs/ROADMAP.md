# Roadmap

Strategy: don't reinvent anything. Two existing projects already solve the two hard halves:

| Problem | Solved by | What we take |
| --- | --- | --- |
| Free Pascal on the Vita | [drl-vita](https://github.com/xob0t/drl-vita) (GPL-2.0) | `fpc-vita.patch` for FPC 3.2.4 (Thumb interworking, 8-byte stack alignment, RTL OS hooks), the runtime shim design (`vitart` heap/threads/strings, `vitaos` + `vitafs.c` files/time) |
| KaM Remake without Windows | [kam-remake-android](https://github.com/Vadim170/kam-remake-android) (AGPL-3.0, KaM r16397) | engine source with `{$IFDEF ANDROID}` changes, LCL shims, BASS replacement (`bass_android.c`), OpenAL sound, touch gestures |

Our work is the bridge between them: a Vita host layer instead of the Android Java/C host.

> License note: drl-vita's shims are GPL-2.0 (version not stated as "or later"). Before copying
> them into this AGPL-3.0 repo, either confirm "or later" with the author or write our own
> equivalents using them only as a reference. The FPC patch is applied to FPC itself and kept
> as a separate patch file, which is fine.

## Phase 0: Toolchain ✅

- [x] VitaSDK native Windows (`C:\vitasdk`), packages: sdl2_vitagl, vitaGL, vitaShaRK, openal-soft, libogg, libvorbis, zlib, libvita2d, freetype, libpng, libjpeg
- [x] FPC 3.2.4 + drl-vita patch → `C:\fpc-vita\install324` (`ppcrossarm`, `units/arm-embedded`)
- [x] Vita3K + firmware 3.74 (`C:\Vita3K`)
- [x] drl-vita FPC runtime self-test: **37/37 pass** in Vita3K (`port/selftest`)

## Phase 1: Engine compiles for the Vita (headless) ✅

Goal: every KaM unit compiles with `ppcrossarm`, and the linked ELF boots to the first log line.

1. ✅ Source base = kam-remake-android tree (r16397), plus the `pascalscript` submodule
   (`git submodule update --init --depth 1 src/ext/pascalscript_submodule`). PascalScript already
   has an ARM EABIHF call implementation (`Source/arm.inc`), which matches the Vita ABI.
2. ✅ Our own runtime `port/rt/` (`vitart.pas`, `vitaos.pas`, `vitahost.c`): heap, threads, files, time.
   Self-test `port/rttest`: **25/25 pass** in Vita3K (`run.ps1`).
3. ✅ Real threads via pthread. The embedded RTL's TThread was a stub; fixed in FPC itself by
   `port/fpc/fpc-vita-tthread.patch` (generic *nix TThread + AfterConstruction resume).
   Each thread opens its own Input/Output (they are threadvars).
4. ✅ Build script `port/kam/build.ps1` (`-Compile` = Pascal only; `compile.ps1` prints errors, `run.ps1` runs in Vita3K):
   - FPC package units precompiled first without UNIX, then LazUtils (Lazarus 3.0, sparse clone in `ref/lazarus`)
     and the engine with `-dUNIX -dANDROID -dVITA`, so the engine follows the Android code paths.
   - `port/kam/shims/`: Android LCL shims + Vita `BaseUnix`/`Unix`/`UnixUtil`/`cthreads`/`cwstring`/`KMAndroidLog`.
   - `port/kam/net/`: no-op LNet backends (no networking yet; multiplayer UI is hidden).
5. ✅ Engine source changes kept as patches (apply to `ref/` after cloning):
   - `port/kam/patches/kam-vita.patch` (kam-remake-android): static `external` for ogg/vorbis/bass,
     own `dlopen`/`dlsym` for GL/OpenAL, newlib `timespec` layout, FPC 3.2.4 `const` comparers,
     settings/saves in the data dir, AlphaShadows and savepoints off.
   - `port/kam/patches/lazutils-vita.patch` (ref/lazarus): `dev:` paths count as absolute.
   - PascalScript: android `pascalscript-aarch64.patch` first, then `port/kam/patches/pascalscript-vita.patch`
     (native `arm.inc` caller instead of Rtti.Invoke).
6. ✅ Boot test in Vita3K: all 461 units initialize, log `[kam] headless boot OK` (r16398).

## Phase 2: Graphics

1. ✅ Vita host without SDL: `KM_VitaMain.pas` drives the Android C API (`kam_init` / `kam_frame` /
   `kam_touch`); `vitamain.c` starts vitaGL directly. The engine renders a 1270×720 virtual screen;
   wrapped `glViewport`/`glScissor` scale it onto 960×544. GL/OpenAL entry points come through our
   `dlsym` (`vr_gl_lookup`); missing ones get a no-op stub.
2. ✅ Fixed-function OpenGL 1.x works on vitaGL (8 MB legacy pool for immediate mode), no gl4es.
3. ✅ Main menu renders in Vita3K (stable, ~48 fps). Memory: `ATTRIBUTE2=12` (extended memory),
   280 MB newlib heap, `AlphaShadows` forced off (16-bit sprite textures). Check with `snap.ps1`.
4. `libshacccg.suprx` on the real console (user extracts it with ShaRKBR33D); Vita3K needs it in `ur0:data/` too.
5. ✅ In-game textures complete (Town Tutorial in Vita3K: terrain, water, houses, units, trees, sidebar,
   build menu icons). Checkered shadows are the non-alpha shadow mode (original KaM look).
   Fixes needed to get there:
   - Texture memory: vitaGL stores `GL_RGB5_A1` / `GL_ALPHA` uploads as 32-bit when the data is RGBA bytes;
     `w_glTexImage2D` (vitamain.c) converts to 5551 / A8 first (saves ~70 MB).
   - LazUtils `ExpandFileNameUTF8` looped forever on `ux0:` paths (not "absolute"), eating all memory while
     saving: `port/kam/patches/lazutils-vita.patch` treats `dev:` prefixes as absolute.
   - VitaSDK newlib has a 32-bit `time_t`: `TKMTimeSpec` and the BaseUnix shim records fixed
     (game ran at the wrong speed, log times were garbage).
   - Flat UI shapes (slider tracks, check boxes, bevels, minimap frame) were invisible: the UI draws them
     with texture 0 bound and `GL_TEXTURE_2D` enabled, vitaGL samples an empty texture. Wrapped
     `glEnable/glDisable/glBindTexture/glActiveTexture/glIsEnabled` keep texturing on only while a real
     texture is bound (vitamain.c).
   - In-memory savepoints (replay rewind) disabled under `VITA` (memory; also crashed in `TKMSavePointCollection.Save`).
   - Memory in game (tutorial): ~71 MB Pascal, ~119 MB newlib total, vitaGL pools full (vram 96, ram 60, phycont 26).
6. ✅ Sharper picture: menus (1270×720 scaled down) switch textures to `GL_LINEAR` while scaled
   (`filter_sync` in vitamain.c); in game the engine is resized to 1016×576 (`UpdateScreenMode`, via
   `kam_in_game` / `kam_resize` like the Android host): the gameplay sidebar needs 576 px
   (`SIDEBAR_REQUIRED_HEIGHT`; 960×544 cut off its bottom), and 0.94 scale is nearly 1:1.
   Owner feedback from the real Vita (2026-12-14): music OK, other maps OK, text / quality too low (this fix),
   needs optimization, placement preview odd with touch (the right-stick cursor gives hover previews).
7. Todo: GUI / tileset atlases are still 32-bit RGBA (3 × 16 MB); could go 16-bit if memory gets tight.
8. Todo: test a big map (memory) and a campaign mission.

## Phase 3: Input

1. ✅ Front touch: Android gesture code via `kam_touch` (tap = left click, long press / two-finger tap =
   right click, drag = pan, pinch = zoom). Verified with scripted taps (menu → Town Tutorial).
2. ✅ Buttons (`KM_VitaMain.HandleButtons`): left stick / D-pad scroll the map, L / R zoom out / in,
   Start / Square = Escape (menu, back), Triangle = center on last alert, Select = pause.
   Scroll and zoom move the viewport directly (arrow keys through `kam_key` did not scroll).
3. ✅ Right stick = mouse cursor drawn by the host (`vr_draw_cursor`), Cross / Circle = left / right
   button (hold to drag). Hover works, so house / road placement previews follow it; pushing it to the
   screen edge scrolls the map. Touching the screen hides it.
4. Vita IME for text fields (player name, chat, save names).
5. Debug: `ux0:data/kamremake/dbg_input.txt` scripts input (`frame x y` = tap, `frame b <hex mask> <frames>`
   = hold buttons); `snap.ps1 -Install -At 30,60` takes Vita3K window screenshots.

## Phase 4: Sound

1. Sound effects: OpenAL-soft (VitaSDK package).
2. Music: port `bass_android.c` (BASS API subset over minimp3 / libvorbisfile).
   `bass.pas`, `Ogg.pas`, `Codec.pas`, `VorbisFile.pas` already link statically under `VITA`;
   the headless build links only because nothing calls them yet (`--gc-sections`).

## Phase 5: Game data and packaging

1. Data from the user's Steam KaM TPR + KaM Remake installer → `ux0:data/kamremake/`.
2. Memory budget: the Vita has ~256 MB usable; check texture loading (free CPU copies after upload, as drl-vita did).
3. LiveArea art, `param.sfo`, versioned VPK.

## Phase 6: Real hardware and release

1. Test on the real Vita (alignment faults only show up there: `packed record` audit like drl-vita).
2. Performance / battery: ✅ `ux0:data/kamremake/vita.cfg` (created with defaults on first start):
   `fps=30` (frame cap, the loop sleeps the rest of the frame), `cpu=333|444`, `gpu=166|222` (bus and
   crossbar follow). Defaults favour battery: 30 fps, 333 / 166. In Vita3K: menus 3.3 ms, game ~7 ms per frame. `kam.log` prints every 120 frames:
   fps, engine ms (input + game update + GL calls), swap ms, slowest frame. Next: read those numbers
   from the real Vita, then profile the hot spots (immediate-mode GL, terrain, sprite batching).
   In Vita3K the engine part takes exactly 16.6 ms per frame (vitaGL probably waits for the GPU there).
3. GitHub repo, AGPL-3.0, release VPK (no game data): https://github.com/RobloxPro1453/kam-vita,
   local clone `github/` (push authorized by the owner). CI `.github/workflows/build.yml` in `vitasdk/vitasdk`:
   `scripts/build-fpc.sh` (FPC 3.2.4 @66940ee + drl-vita patch @f9427be downloaded + our tthread patch, cached),
   `scripts/fetch-deps.sh` (pinned sources + patches into `ref/`), `port/kam/build.sh` (Linux build.ps1).
   First CI run: FPC built OK, failed at fetch-deps (pascalscript-vita.patch was relative to the pristine file;
   regenerated on top of the aarch64 patch, commit 5c1ad2e). Second run: FPC built + cached, sources OK,
   `Build VPK` failed: Linux is case sensitive (`uses unix` vs `Unix.pas`); all our unit files are now
   lowercase. **CI is green since commit e042127** (VPK as build artifact; a `v*` tag makes a release).
   CI errors show up as an annotation (public API `check-runs/<job>/annotations`; logs need sign-in).
   The unauthenticated GitHub API allows 60 requests per hour: do not poll it in a loop. Old note: read its log (logs need a signed-in browser) and fix Linux-only issues (file name case, paths).
   LiveArea art in `port/kam/sce_sys` (made by `make_images.py`), packed by both build scripts.
   README screenshots in `github/docs/img` (Vita3K, `snap.ps1` + `dbg_input.txt`).

## Open bug (2026-12-14): crash on the real Vita

- Owner reports **C2-12828-1** on the real Vita, dump `ux0:data/psp2core-1797204232-0x0000353e09-eboot.bin.psp2dmp`.
  Unknown when (boot or in game) and which VPK (the one copied to `D:\kamremake.vpk` over USB, without LiveArea).
- C2-12828-1 = app crash (often a data abort: unaligned NEON/VFP or `packed record` access, which Vita3K ignores).
- Cause found (vita-parse-core, ported to Python 3 in the scratchpad): `abort` from `std::terminate` in a
  static constructor (`expression.o`, `operator new` failed) inside `__libc_init_array`, i.e. every malloc
  failed before `main`: newlib could not allocate its 280 MB heap block. Fix: heap 224 MB (`port/rt/vitahost.c`);
  160 MB was too small (loading the tutorial peaks above 150 MB). vitaGL now gets 116 MB ram pool in Vita3K.
  Free memory is logged to kam.log at start (`[gl] free memory`). New VPK copied to the Vita (`ux0:kamremake.vpk`),
  ELF kept as `port/kam/out/kamvita_on_vita.elf`. If it still crashes: the console has less free memory
  (user plugins, or no extended mode): then lower the loading peak or use a runtime-sized second heap.
- Second real-Vita run (heap 224 MB): kam.log showed `[gl] free memory: user 11 MB`, then
  `EThread: Failed to create new thread` while loading fonts and a crash in `vr_event_set`. Root cause of both
  crashes: `vita-mksfoex -s ATTRIBUTE2=12` stored the value as a **string**, so the console ignored it and gave
  the normal 256 MB, not the extended ~365 MB (Vita3K ignores the attribute). Fixed with `-d ATTRIBUTE2=12`
  (integer, like GTA SA / Vampire Survivors VPKs). The vitaGL splash (logo + hex shader hash) is vitaGL
  compiling shaders on first start.
- **Runs on the real Vita** after that fix (2026-12-14): free user memory 120 MB with a 224 MB heap,
  Town Tutorial in game at 30 fps, engine ~18 ms per frame at 333 MHz.
- Owner feedback round 3 and fixes (same day):
  - Turkish crashed (dump: `SetLength` of a 16 MB atlas in `TKMSpritePack.PrepareAtlases` got nil while the
    locale switch reloaded fonts and `Units.rxa` loaded in the background): heap 224 to 256 MB; the runtime's
    GetMem / ReAllocMem now `RunError(203)` (EOutOfMemory) instead of returning nil.
  - Slow loading (real Vita log: tileset + `GenerateTerrainTransitions` to fonts 8.7 s, fonts 2.4 s, `Units.rxa`
    7.5 s, campaign scanner 48 s in the background, map start 16.6 s): `KM_VitaZ.pas` replaces paszlib's
    `TDecompressionStream` with C zlib for .rxx / .rxa / fonts (Vita3K: fonts 186 ms); worker threads are
    pinned to cores 1-2 and the main thread to core 0 (`vr_thread_create` trampoline); menus and loading run
    at 444 / 222 MHz, the game at the vita.cfg clocks. New log lines `Locale texts loaded` / `Sounds loaded`
    to find the rest of the 8.7 s gap.
  - D-pad menu navigation: D-pad jumps the cursor to the nearest clickable control in that direction
    (`NavigateMenu`: visible, enabled, not covered, button-like classes), auto-repeat, left stick moves the
    cursor in menus, L / R = mouse wheel (lists). In game the D-pad still scrolls the map.
  - Cursor: the game's own cursors from GUI.rx (gauntlet, scroll arrows, ...) via `gSystem.Cursor`,
    drawn by `vr_draw_sprite` with the PC hotspot offsets.
  - Next from the real Vita: check the new load times in `Logs/KaM_*.log`, in-game engine time (18 ms),
    autosave stall (1.7 s frame), "Failed to initialize the music playback device" in the KaM log.
- LiveArea background did not show: the template had content-rev 1 (cached); now style a5, content-rev 3.
- How the dump was read: get the `.psp2dmp` over USB (VitaShell, `ux0:data/`), parse it with vita-parse-core
  (github.com/xyzz/vita-parse-core, needs `port/kam/out/kamvita.elf` from the same build), then addr2line the PC.
  Keep the ELF of every VPK given to the owner.

## Round 4 (2026-12-14): real-Vita log of round 3
- Turkish crashed a few seconds after the switch (dump: `TKMImage.Paint`, menu background, `gGFXData[rxGuiMain]`
  read as nil while `ManageAsyncResLoader` repainted). Root: `ToggleLocale` force-restarted the async game
  resource loader mid-`Units` load. Vita build no longer restarts it (sprites don't depend on the locale);
  `TKMImage.Paint` also skips sprites that are not loaded.
- Load times (real Vita, round 3): locale texts 6.6 s (all ~25 libx parsed), Units 13.6 s (2 s load + atlas
  packing), campaign scan 16-48 s, autosave 1.8 s frame every minute.
  - `TKMTextLibraryMulti.LoadLocale` reads only the user / fallback / default locales (also campaigns);
    libx lines skip the UTF16-UTF8-UTF16 escape round trip, `TextToArray` grows geometrically.
  - Atlas packing: quicksort instead of O(n^2) sort, bin tree prunes full branches (`fMaxW/fMaxH`, same
    layout), `CopySpritesToAtlas` copies rows with `Move` (same pixels as the per-pixel loop).
  - Saves: `KM_VitaZ.TCompressionStream` (C zlib level 1, lossless) replaces paszlib's compressor;
    `TDecompressionStream` now seeks back over unread input on destroy (saves have data after blocks).
- Controls: in game the D-pad walks the sidebar / dialog buttons (left stick scrolls the map); the rear
  touch pad moves the cursor like a laptop touchpad (`REAR_GAIN`), Cross / Circle click.
- Verified in Vita3K: Turkish boot, Town Tutorial renders as before, D-pad snaps to sidebar buttons.
  Not yet measured on the real Vita.

## Round 5 (2026-12-14)
- Real-Vita log of round 4: boot to menu 6 s (was 13-18 s), all game sprites ready at 17.7 s, locale texts
  0.4 s, campaign scan 13 s, map start 2.7 s, no crash. Menu frame 22 ms at 444 MHz, game 18 ms at 333 MHz.
- Map names missing in Single Player on the real Vita (fine in Vita3K): list text is clipped with 4 user
  clip planes (`TKMRenderUI.ApplyClipX/Y`); vitaGL's clip-plane path drew nothing on hardware (and Vita3K
  ignored the clip, so labels overflowed there). `vitamain.c` now turns the planes into a scissor rect.
- Immediate-mode batcher (`vitamain.c`, `gl_thunks.S` from `gen_thunks.py`): glBegin/glEnd quads,
  triangles, lines and points are recorded (eye space, shadow modelview) and drawn as one glEnd; every other
  GL entry point goes through a thunk that flushes first. Redundant glBlendFunc / glLineWidth /
  glAlphaFunc / GL_TEXTURE_2D toggles and same-texture binds are dropped. Vita3K: tutorial ~200 glEnd per
  frame become ~165 draws, so draw calls are not the main cost.
- Profiling in kam.log: `engine X ms (ticks T, render R)` and `draws N/frame`, `[gl] batch breaks: ...`
  (what ends batches). Next: read these from the real Vita and attack the bigger of ticks / render.

## Round 6 (2026-12-14)
- Real-Vita log of round 5: render 15-21 ms at 333 MHz (dominant), ticks up to 11 ms in battles, autosave
  0.8-1.2 s hitch, swap 0.2 ms (GPU idle). Music was silent: the Vita has one OpenAL device, so
  `bass_vita.c` no longer opens its own; the stream thread waits for the sound effects' context and shares it.
- Controls: R (and Circle) = right click / order, so the right thumb stays on the stick to turn the facing
  arrow while R is held. The map does not scroll (left stick or edge) while an order is held: the arrow used
  to move with the view and the order went to the old spot. Zoom = hold L + left stick up/down.
- PC key names: `TKMResKeys.GetKeyNameById` returns Vita buttons (Pause = SELECT, alert = TRIANGLE) or
  nothing, so hints drop keyboard keys; the pause text says "SELECT"; the keyboard bindings button is hidden.
- Boot screen: `splash.z` (zlib raw RGB, made by `sce_sys/make_images.py`) with a progress bar driven by the
  engine's loading callbacks (9 steps), instead of a frozen frame with the GL info.
- Saves: on the Vita `TKMWorkerThread` runs `TKMWorkerJob`s on a real thread (FPC has no closures), so
  compressing and writing saves and the autosave rename happen off the game thread; synchronous work and
  `Save` wait for queued jobs first, which keeps the order.
- vita.cfg version 2: in-game default 444 / 222 MHz (old files are rewritten once).
- README: controls with drawn PlayStation-style button glyphs (`docs/img/buttons/make_buttons.py`).
- Verified in Vita3K: splash and bar, music thread shares the context, pause text, no scroll while R held.
  Not yet tested on the real Vita.

## Round 7 (2026-12-14)
- Real-Vita log of round 6 (read over USB: VitaShell USB mode mounts ux0 as D:): boot to menu 5.5 s, in game
  14.5 ms per frame at 444 MHz (ticks 1.3, render 12.4), Units sprites 2.2 s load + 3.6 s MakeGFX on a worker
  + 1.4 s texture upload; first map start waited for them.
- Mission results cut off: `TKMGamePlayInterface.Resize` centred `Panel_Stats` with its old height (page ended
  96 px low after a game-to-menu resize). Fixed the order; the host also uses 1355x768 for these pages.
- Order (R / Circle) held: the cursor stays within `DIR_CURSOR_CIRCLE_RAD` of the target, like the PC game
  restricts the mouse, so a held stick only turns the facing arrow; it springs back on release.
- Power governor (`GovernClocks`): levels 222/111, 333/166, 444/222 MHz (CPU/GPU, bus and crossbar follow);
  up at once when a frame takes > 85 % of its budget, down after 2 s with room to spare, top level for 3 s on
  loading (engine callbacks `vr_clock_boost`, or a frame > 3 budgets). Idle menus / paused game: 15 fps after
  2 s without input. kam.log prints the share of frames per clock. vita.cfg version 3: `power=auto|max`, `cpu`.
- Game sprites start loading inside `TKMGameApp.Create` (right after the menu resources), not after the main
  menu is built.
- Options: resolution, VSync and video blocks hidden on the Vita (fixed screen, no video player).

## Round 8 (planned): Vita-native redesign
Owner: round 7 works, but it still feels like an emulator. Redesign from the ground up, no patches.
Full plan and the owner's feedback: [VITA_UX.md](VITA_UX.md).
- [x] Input core (host): three styles that never fight (focus / stick cursor / touch), each with its own
      position; the engine mouse follows the last one used. Focus ring (gold, slides, breathes) drawn with
      `TKMRenderUI`; D-pad and left stick (menus) move it edge-to-edge; lists take Up/Down/L/R themselves,
      sliders Left/Right; Cross presses. Stick cursor: dead zone, power curve, speed ramp, slower over buttons,
      per-second speeds. Circle = cancel (leaves build mode, then the engine's Esc), R = order.
      The frame-cap sleep wakes on any input (`vr_sleep_input_us`).
- [x] Button bar (bottom right) with drawn PlayStation glyphs, English / Turkish.
- [x] Full-screen map: `GetToolbarWidth` = 0 on the Vita; the sidebar (and the message icons) slide in on
      D-pad / Square (build menu, focus on its first button) / a new selection / a touch at the left edge,
      and slide out 1.5 s after the player is back on the map. Rear two-finger tap pins it.
- [x] Rear pad: one-finger grab-pan (map follows the finger), two-finger pinch zoom, edge band ignored;
      in menus a slide scrolls lists.
- [x] Round 9 (owner after playing): side panel is a toggle, never auto-hides: Start tap = panel on / off,
      Start hold = game menu; D-pad / Square open it; rear two-finger tap toggles. Rear grab-pan x3 and
      squared pinch (small pad, short finger travel).
- [x] Battery bug from the real-Vita log: 36-51 fps with fps=30 and 444 MHz 98 % of the time. The input-wake
      sleep woke on a *held* stick / resting finger; now only a change wakes it. Watching the map without
      input: 20 fps. Governor steps down when the slower clock keeps 72 % average / 100 % worst of the budget
      of the frame rate in force.
- [x] Main menu (Vita): Continue (newest single player save, one press) on top, Load Game one press away,
      bigger buttons, map editor / replays / version + OpenGL label hidden.
- [x] Build wheel (round 10): hold L + right stick = ring of the houses this player may build
      (`TKMGUIGameBuild.VitaButton/VitaPress`), L + D-pad = road / field / vineyard / erase in the centre,
      release L to pick, Circle cancels; the name of the pick is shown; no side panel needed.
- [x] Single player page in the console layout (campaigns first, big buttons); Load's Back returns to the
      main menu (Load moved there).
- [x] Round 11: list screens (maps, saves) start with the focus on their biggest list. Automatic row
      selection was tried and dropped: selecting before the background map scan ends trips
      `aIndex = -1 fCount = 0 (KM_Maps.pas, line 1524)`.
- [x] The "darker button" next to the focus is not a hover bug (logged `CtrlOver` = focus): the
      `bsMenu` stone texture differs per position.
- [x] Boot: interp.dat (0.38 s) is read on first use behind the map loading screen
      (`TKMResource.GetInterpolation`, touched in `GameLoadingStep`), not before the menu.
      Real-Vita boot breakdown (round 8 log): render init 0.33 s, GUI 0.6 s, GUIMain 1.05 s, tileset +
      transitions 0.5 s, locale texts 0.53 s, fonts 0.77 s, tile colours 0.65 s.
- [x] Round 12 (owner): the wheel opens on holding L alone (0.25 s; L + left stick stays zoom).
      In build mode R is the left button (place, hold + steer the right stick for long roads);
      out of build mode R stays the order button.
- [x] Real-Vita log round 11: 30 fps held, but 444 MHz 80-96 %: avg 16 ms, single 28-35 ms spikes blocked
      every step down. Governor now steps up on one frame > 1.3 budget or two > 0.9 in a row, and
      down while the worst frame stays under 1.25 budget at the slower clock. GPU top clock 166 MHz
      (swap waits 0.2 ms: the GPU idles).
- [x] Round 13 (owner: "the wheel is ugly, doesn't work with a soldier selected, L+stick zoom fights it,
      the side panel toggle has small critical bugs"). Rethought L as one job:
  - L+left stick zoom removed (zoom = rear / screen pinch); the wheel opens on the L press itself.
  - Root cause of "no wheel with a soldier selected": the engine's UpdateSelectedObject hides the
    build page every tick while a unit / house is selected, and that resets the cursor to cmNone.
    New `VitaBuildPick` drops the selection and opens the build page first (like the PC build tab).
  - Lock state was read from the build buttons, which only refresh while that page is shown: the
    wheel offered locked houses. Now `Hand.Locks.HouseCanBuild` directly (engine and host).
  - Wheel redrawn: ring of 7 fixed slots per page (basics / food / industry / military, R or a left
    stick flick turns the page), lit wedge + stick arrowhead, the pick's name and wood / stone cost in
    the hub, tools on a D-pad cross on the left (left thumb), locked houses shaded with "not yet".
  - Mouse buttons are released only by the button that pressed them: a button let go under the
    wheel never sends a stray release (a release places houses).
  - Side panel: Circle now lets go of the selected house / troop (end of the engine's Esc chain);
    selecting a house brings the panel in and deselecting takes it out again (only if it came by
    itself); closing by rear tap hands the focus back to the cursor (ring was left on an off-screen
    panel); a new gameplay interface (load / restart) re-applies the slide; a Start press seen while
    the wheel was open no longer toggles on its release.
  - Button bar in build mode: R Place, Circle Done, L Build.
- [x] Round 14 (owner): the button bar never hides in game and follows the context (nothing selected,
      troop, house, build mode, order held, panel focus, paused). Tap L = the wheel stays open
      (holding L for long tired the hand): then L / R turn the pages, Cross takes, Circle closes; hold
      and release still works. PS TV: L3 / R3 zoom (Ext2 controller read; no touch there).
      GitHub: keyword-rich README (title, intro, FAQ), new screenshots, issue template, first release tag.
- [x] Round 15 (owner): the round 14 Ext2 controller read left both sticks dead on a real Vita
      (`sceCtrlPeekBufferPositiveExt2` reads with its own sampling mode, never set): back to the plain
      read, L3 / R3 zoom dropped (a Vita has no stick clicks). Options page: console layout (sound and
      picture / gameplay, stick speed, mods / language; no hidden-panel holes, no replay block), the
      scroll speed slider now sets the left stick's map speed. Load page opens with the top save
      picked (minimap shown, Cross loads). List hint shows L/R.
- [x] Round 16 (owner): menu sliders ran backwards (Right lowered the value: the engine's wheel step is
      inverted), now Right = more, set directly. The rear two-finger tap that toggles the side panel
      fired when a palm on the pad edge joined a dragging finger (panel popped open while sliding the
      map): now both fingers must land together on the inner pad and stay still. The 2 s 'hitch' in the
      round 11 log was quitting to the menu, not play. Boot: the tileset CRC (saves store it) is cached
      in ux0:data/kamremake/tiles.crc keyed by tiles.json size and date (skips a full JSON re-serialize).
- [ ] Options: bigger controls (owner: still too small)
- [ ] Menu shell: L/R tabs
- [ ] Boot: font / GUIMain texture cache (the remaining big items above)
- [ ] In-game: context panel, top resource strip, cursor magnetism on units
- [ ] Boot: atlas cache, sliced texture uploads, late campaign scan
- [ ] Polish: transitions, PC wording audit, suspend / resume, LiveArea
