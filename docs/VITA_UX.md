# Vita-native redesign (Round 8 plan)

Owner feedback after round 7 (2026-12-14), kept close to their words:

- "Still feels like an emulator." Don't be conservative. Redesign menus, sizes and hierarchy from the
  ground up, in the spirit of the game, for a 5-inch screen. A PC game made for a big screen, keyboard and
  mouse must not keep the same interface on a device shaped by PlayStation habits.
- Cursor and input are not responsive, not dynamic, not fun. Tapping the screen makes the cursor jump
  there, then the stick has to bring it back; the same with the D-pad. "Something sits between us and
  the game."
- Use the rear touch pad more creatively and comfortably than "a laptop touch pad".
- Think holistically. No patches: look for the whole, the best.
- Battery stays a top priority (round 7 governor), boot is still slow.

**The owner's points are samples, not the list.** "If I name 1 problem, there are 10." Nothing is done
because the named example is fixed. Each round starts with our own full audit (section 9) and ends only
when every row of the quality bar (section 10) passes on the real Vita.

Rule for this round: **design first, then build**. Every change has to fit one model of how the Vita
version is played. No new feature that only works around an old one.

## 1. The core problem: a fake mouse

Today every input device drives one virtual mouse cursor: touch teleports it, sticks push it, the
D-pad jumps it between buttons, the rear pad slides it. The game then sees mouse clicks. That shared
cursor is the "thing between us":

- Touch moves the stick's cursor, so after a tap the stick starts from the wrong place.
- Menus need pointing at buttons, which no console game asks for.
- A 30 fps game draws the cursor at 30 fps with 2-3 frames of lag, so it feels heavy.

**New model: three input styles that never fight.**

| Style | Used for | Behaviour |
| --- | --- | --- |
| Focus | every menu and every panel in game | A highlighted control, moved by D-pad / left stick, Cross = press, Circle = back. No cursor on screen. |
| Direct touch | front screen, anywhere | The finger is the pointer: act where touched, nothing left behind. Does not move the stick cursor. |
| World cursor | in game, map only | A cursor that only the right stick moves; hidden until the stick is used, hides again after a few seconds idle. |

The game shows only the cursor that belongs to the last device used (like modern hybrid console games).

## 2. Feel: latency and motion

- **Late latching**: read input and draw the cursor right before the swap, every display frame, even
  when the game logic and world render run at 30 fps. The cursor and focus ring are drawn by the host on
  top of the last game frame, so they move at 60 fps with one frame of lag.
- Stick curve: radial dead zone (~12 %), exponential response, short acceleration ramp, max speed tuned
  so crossing the screen takes ~0.6 s. Separate fine speed while an order is held.
- **Magnetism**: the world cursor slows down over units, houses and flags, and snaps a little toward
  them (aim assist). Clicks hit what the player meant on a small screen.
- Focus moves: instant, with key repeat (first repeat 300 ms, then 90 ms), a slide/glow animation of
  ~80 ms and the game's click sound. Focus wraps around lists; L / R page lists and switch tabs.
- Every press gives visible and audible feedback in the same frame.

## 3. Menus: rebuilt for 960x544

KaM's menus are pages of small buttons centred on a 1024x768 parchment. On the Vita:

- **Layout**: one column of big buttons (min 64 px tall on screen) on the left, artwork / preview on the
  right. Text at least 20 px on the real screen. Parchment style, KaM fonts and sounds kept.
- **Button bar**: a strip at the bottom of every screen with the live actions, drawn with PlayStation
  glyphs: "Cross Select   Circle Back   Triangle Details   L/R Tab".
- **Flat hierarchy**: tabs instead of sub-pages, switched with L / R.
  - Main: Continue (last save or autosave, one press), Campaigns, Single maps, Tutorials, Load, Options,
    Credits, Exit. Multiplayer, map editor and replays are hidden (no network, no keyboard).
  - Single maps: list left, minimap and goals right, Triangle = details.
  - Options: tabs Sound, Game, Controls, Language. Controls shows the button map.
- Circle = back everywhere (PlayStation convention); Start stays the in-game menu.
- Fade transitions between screens; music keeps playing over them.

## 4. In game: a console RTS HUD

The PC side panel (build, distribution, stats, menu) covers a third of a 5-inch screen.

- **Full-screen map** by default. A slim top strip: resources that matter, game time, alerts.
- **Build wheel** (as built, round 13): L does one thing in game: hold it and the wheel opens at once.
  Four fixed pages (basics, food, industry, military) of seven houses, so a house is always in the same
  direction; R or a left stick flick turns the page; the D-pad picks road / field / vineyard / erase
  (drawn as a cross on the left, under the left thumb). Release L to take it. Placement: the world
  cursor shows the house, R (or Cross) places, R held and steered lays roads / fields; Circle ends.
  Zoom is not on a button: pinch on the rear pad or the screen.
- **Context panel**: Cross on a unit, house or group opens a compact panel from the right edge (focus
  style, D-pad inside it, Circle closes). Panels: house (wares, workers, repair), barracks / school
  queues, army group (formation, split, join, feed, halt).
- **Orders**: R = order at the world cursor; hold R + right stick = facing (round 7 behaviour kept).
- **Quick keys**: Triangle = last alert, Select = pause, Start = game menu, D-pad left/right in the map =
  cycle army groups, D-pad up/down = cycle storehouse / school / barracks.
- **Overlays on demand**: Square held = stats / ware overview; minimap on a rear-pad gesture (below).
- The old panels stay reachable (they hold every function), but re-laid out to fit the context panel.

## 5. Rear touch pad: a second hand, not a mouse

The rear pad is under the fingers that hold the Vita. Avoid accidental touches: ignore a 60 px band at
the edges where fingers rest, act only on deliberate motion (> 20 px) or two fingers.

| Gesture | Action |
| --- | --- |
| One finger drag | Grab and pan the map (the world follows the finger, like dragging paper) |
| Two finger spread / pinch | Zoom |
| Two finger tap | Toggle minimap overlay; tap on the overlay with the front = jump there |
| Double tap left half / right half | Previous / next army group |
| Hold in menus | Nothing (menus are focus driven) |

The front screen stays free for direct touch; the left stick stays for panning when holding with both
thumbs. Settings can turn rear gestures off.

## 6. Boot and loading

- Target: menu in under 3 s after the LiveArea, first map in under 5 s.
- Cache the built sprite atlases (after MakeGFX) on ux0 the first time, load them raw next time.
- Upload textures in slices over several frames (no 1.4 s freeze when the menu appears).
- Start the campaign scan after the menu has drawn, low priority.
- Loading screens use the splash art with the bar, never a frozen frame.

## 7. Native details

- Suspend / resume (PS button, sleep): pause the game, autosave on suspend, restore audio on resume.
- LiveArea assets and a "Continue" shortcut.
- Save names with date and map, saves sorted newest first.
- No PC wording anywhere ("click", "key", "mouse", "F-keys"): audit the text libraries for VITA.
- Battery: keep round 7 governor; the new HUD draws less (no side panel every frame); a static menu
  stops redrawing when nothing moves.

## 8. Build order

1. Input core: focus system in the engine (`TKMMasterControl`: focusable controls, directional search,
   focus ring), host late-latched cursor, device switching, stick curve, Circle = back.
2. Menu shell: button bar, main menu, tabs, Continue. Re-lay the remaining pages for 960x544.
3. In-game HUD: full-screen map, top strip, build wheel, context panel, quick keys.
4. Rear pad gestures, magnetism.
5. Boot: atlas cache, sliced uploads, late campaign scan.
6. Polish: transitions, wording audit, suspend / resume, LiveArea.

Each step ends with a Vita3K check of every screen and a real-Vita VPK.

## 9. Full audit (we find the problems, not the owner)

Walk every screen and flow with buttons only, then with touch only, then mixed. Screenshot each one,
log every finding here before fixing anything. Look for: clipped or tiny text, PC wording, dead or
unreachable controls, wrong focus order, cursor or touch surprises, missing feedback, hitches, wrong
sound, layout that wastes the small screen, anything a PlayStation player would not expect.

Screens:
- Boot: splash, missing data, missing `libshacccg.suprx`, low storage, first start vs later starts.
- Main menu, single maps, campaigns (campaign map, briefing, voice / text), tutorials, load, options
  (every tab), credits, exit.
- Loading screens, mission start, results, statistics, campaign "next mission", defeat.
- In game: every side panel tab (build, ratios, stats, menu, save, load, settings, quit), every house
  panel (all house types: stores, schools, barracks, markets, towers, workshops, farms), unit panel,
  army panel (formation, split, join, feed, halt), message log, alerts, goals, allies, pause, speed-up,
  chat / multiplayer leftovers, hints and tooltips.
- Dialogs: confirm boxes, error boxes, overwrite save, text input (save names: on-screen keyboard?).

Flows and conditions:
- Every language (Turkish first): text width, special characters, fonts.
- Long play: 2 h session, memory, heat, frame time drift, autosave count, battery % per hour.
- Big battles, big maps, fast speed, many houses.
- Suspend / resume, PS button, sleep in menu and in game, removing the memory card, low battery warning.
- Save / load / autosave, campaign progress kept after restart, settings kept.
- Sound: music between screens and maps, volume, SFX in menus, audio after resume.

## 10. Quality bar ("done" means all of these on the real Vita)

| Area | Bar |
| --- | --- |
| Frame rate | 30 fps locked in a big battle, no hitch > 50 ms (autosave, loading panels, new houses) |
| Input | stick / button to screen < 50 ms; cursor and focus at 60 fps; no input lost or doubled |
| Control | every action reachable with buttons only and with touch only; nothing needs precise pointing |
| Text | nothing clipped in any language; min ~20 px; no PC words |
| Layout | every screen designed for 960x544, not scaled down; consistent button bar |
| Boot | menu < 3 s, first map < 5 s, no frozen frame ever |
| Battery | measured % per hour in menu / game / pause, better than round 7 |
| Stability | 2 h without crash or leak; suspend / resume safe |
| Feel | a PlayStation player picks it up without reading the controls page |
