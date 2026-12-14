{ KaM Remake Vita - host entry point.
  Drives the engine through the Android port's C API (KM_AndroidExports:
  kam_init / kam_frame / kam_touch ...), the way the Android JNI host does,
  with vitaGL for graphics (vitamain.c).
  SPDX-License-Identifier: AGPL-3.0-or-later }
unit KM_VitaMain;
{$I KaM_Remake.inc}

interface

procedure VitaMainRun;

implementation

uses
  Classes, SysUtils, StrUtils, Math, vitart, KM_Defaults, KM_Points, KM_AndroidExports,
  KM_GameApp, KM_InterfaceGame, KM_Viewport, KM_ResKeys, KM_ResTypes,
  KM_System, KM_Resource, KM_ResSprites, KM_Controls, KM_Game, KM_InterfaceGamePlay;

const
  // Menus: virtual screen 720 px high (menus need at least 1024x720), same aspect as the 960x544 display.
  // In game: the sidebar needs 576 px (SIDEBAR_REQUIRED_HEIGHT), so 1016x576 is the smallest size where
  // it fits; that is almost 1:1 on the 960x544 display (sharp text, less GPU fill than 1270x720).
  VIRT_W = 1270;
  VIRT_H = 720;
  GAME_W = 1016;
  GAME_H = 576;
  // Mission results / statistics are laid out for the full 1024x768 design
  STATS_W = 1355;
  STATS_H = 768;
  CONFIG_FILE = 'vita.cfg';
  DATA_DIR = 'ux0:data/kamremake/';

type
  TVrInput = record
    Touches: LongInt;
    X0, Y0, X1, Y1: Single;
    Buttons: LongWord;
    LX, LY, RX, RY: LongInt;
    BackTouches: LongInt; // rear touch pad
    BX, BY: Single;
  end;

function vr_gl_init(aW, aH: LongInt): LongInt; cdecl; external name 'vr_gl_init';
procedure vr_splash_begin(aTotal: LongInt); cdecl; external name 'vr_splash_begin';
procedure vr_splash_end; cdecl; external name 'vr_splash_end';
procedure vr_gl_swap; cdecl; external name 'vr_gl_swap';
procedure vr_input_poll(out aIn: TVrInput); cdecl; external name 'vr_input_poll';
function vr_mem_used: PtrUInt; cdecl; external name 'vr_mem_used';
function vr_heap_used: PtrUInt; cdecl; external name 'vr_heap_used';
procedure vr_gl_mem_report; cdecl; external name 'vr_gl_mem_report';
procedure vr_gl_screenshot(aPath: PAnsiChar); cdecl; external name 'vr_gl_screenshot';
procedure vr_gl_set_virtual(aW, aH: LongInt); cdecl; external name 'vr_gl_set_virtual';
procedure vr_draw_cursor(aX, aY: Single); cdecl; external name 'vr_draw_cursor';
function vr_time_us: Int64; cdecl; external name 'vr_time_us';
procedure vr_clock_level(aLevel: LongInt); cdecl; external name 'vr_clock_level';
function vr_clock_take_boost: LongInt; cdecl; external name 'vr_clock_take_boost';
procedure vr_sleep_us(aUs: LongInt); cdecl; external name 'vr_sleep_us';
procedure vr_pin_main_thread; cdecl; external name 'vr_pin_main_thread';
procedure vr_batch_report; cdecl; external name 'vr_batch_report';
procedure vr_batch_stats(out aDraws, aSaved: LongWord); cdecl; external name 'vr_batch_stats';
function vr_prof_take(aSlot: LongInt): Int64; cdecl; external name 'vr_prof_take';
procedure vr_draw_sprite(aTex: Cardinal; u1, v1, u2, v2, x, y, w, h: Single); cdecl; external name 'vr_draw_sprite';

const
  // SCE_CTRL_* bits (psp2common/ctrl.h)
  BTN_SELECT = $0001; BTN_START = $0008;
  BTN_UP = $0010; BTN_RIGHT = $0020; BTN_DOWN = $0040; BTN_LEFT = $0080;
  BTN_LTRIGGER = $0100; BTN_RTRIGGER = $0200; BTN_L1 = $0400; BTN_R1 = $0800;
  BTN_TRIANGLE = $1000; BTN_CIRCLE = $2000; BTN_CROSS = $4000; BTN_SQUARE = $8000;
  ORDER_BTNS = BTN_CIRCLE or BTN_RTRIGGER or BTN_R1; // right click in game
  STICK_DEAD = 32;       // analog stick dead zone (center is 128)
  SPLASH_STEPS = 9;    // engine loading steps during kam_init (the log prints the real count)
  SCROLL_SPEED = 10;     // map scroll, virtual pixels per frame at full stick
  ZOOM_STEP = 1.02;      // zoom factor per frame while L/R is held
  CURSOR_SPEED = 16;     // cursor, virtual pixels per frame at full right stick
  REAR_GAIN = 1.6;       // rear touch pad: cursor pixels per finger pixel (like a laptop touchpad)
  MOUSE_LEFT = 0; MOUSE_RIGHT = 1;

var
  gQuit: Boolean;
  gShots: Boolean;
  gPrev: TVrInput;
  gStatsPage: Boolean = False;
  gAutoPower: Boolean = True;
  gMaxLevel: Integer = 2;
  gClockLevel: Integer = 2;
  gGovSum: Single;
  gGovMax: Int64;
  gGovN, gGovCalm, gGovHold: Integer;
  gLevelFrames: array [0..2] of Cardinal; // frames spent per clock level (log)
  gOrdering: Boolean = False;   // order button held in game
  gOrderX, gOrderY: Single;     // where the order was given
  gVirtW: Integer = VIRT_W;
  gVirtH: Integer = VIRT_H;
  gInGame: Boolean;

  // Right stick cursor
  gCursorX, gCursorY: Single;
  gCursorShown: Boolean;

  // ux0:data/kamremake/vita.cfg
  gFpsCap: Integer;     // frame rate limit (30 saves battery, 60 = smoothest)

  // D-pad / L / R auto-repeat in menus
  gRepeatBtn: LongWord;
  gRepeatFrames: Integer;

  // Debug: scripted input from dbg_input.txt, one event per line:
  //   "frame x y"            tap at virtual coordinates (finger down for 4 frames)
  //   "frame b mask count"   hold buttons (SCE_CTRL_* bits, hex) for count frames
  //   "frame s rx ry count"  hold the right stick (0..255) for count frames
  gScript: array of record
    Frame: Cardinal;
    Kind: Char; // 't'ap, 'b'uttons, 's'tick
    A, B, C: LongInt;
  end;

procedure CbShowMessage(aTitle, aText: PAnsiChar); cdecl;
begin
  LogLine('[msg] ' + aTitle + ': ' + aText);
end;

procedure CbClipboardSet(aText: PAnsiChar); cdecl;
begin
end;

function CbClipboardGet: PAnsiChar; cdecl;
begin
  Result := '';
end;

procedure CbOpenURL(aURL: PAnsiChar); cdecl;
begin
end;

procedure CbQuit; cdecl;
begin
  gQuit := True;
end;

procedure CbPlayVideo(aPath: PAnsiChar; aVolume, aStretch: Integer); cdecl;
begin
  // No video playback yet: report it finished right away
  kam_video_finished;
end;

procedure CbStopVideo; cdecl;
begin
end;

const
  CALLBACKS: TKMHostCallbacks = (
    ShowMessage: CbShowMessage;
    ClipboardSet: CbClipboardSet;
    ClipboardGet: CbClipboardGet;
    OpenURL: CbOpenURL;
    Quit: CbQuit;
    PlayVideo: CbPlayVideo;
    StopVideo: CbStopVideo);

// Front touch -> Android style touch events (MotionEvent actions)
procedure HandleTouch(const aIn: TVrInput);
begin
  if (gPrev.Touches = 0) and (aIn.Touches > 0) then
  begin
    kam_touch(TOUCH_DOWN, 1, aIn.X0, aIn.Y0, 0, 0);
    if aIn.Touches > 1 then
      kam_touch(TOUCH_POINTER_DOWN, 2, aIn.X0, aIn.Y0, aIn.X1, aIn.Y1);
  end
  else
  if (gPrev.Touches = 1) and (aIn.Touches = 2) then
    kam_touch(TOUCH_POINTER_DOWN, 2, aIn.X0, aIn.Y0, aIn.X1, aIn.Y1)
  else
  if (gPrev.Touches = 2) and (aIn.Touches = 1) then
    kam_touch(TOUCH_POINTER_UP, 2, gPrev.X0, gPrev.Y0, gPrev.X1, gPrev.Y1)
  else
  if (gPrev.Touches > 0) and (aIn.Touches = 0) then
    kam_touch(TOUCH_UP, 1, gPrev.X0, gPrev.Y0, 0, 0)
  else
  if (aIn.Touches > 0) and ((aIn.X0 <> gPrev.X0) or (aIn.Y0 <> gPrev.Y0) or (aIn.X1 <> gPrev.X1) or (aIn.Y1 <> gPrev.Y1)) then
    kam_touch(TOUCH_MOVE, aIn.Touches, aIn.X0, aIn.Y0, aIn.X1, aIn.Y1);
end;

function Pressed(const aIn: TVrInput; aBtn: LongWord): Boolean;
begin
  Result := (aIn.Buttons and aBtn <> 0) and (gPrev.Buttons and aBtn = 0);
end;

// Game map viewport, nil in menus
function GameViewport: TKMViewport;
begin
  Result := nil;
  if (gGameApp <> nil) and (gGameApp.ActiveInterface is TKMUserInterfaceGame) then
    Result := TKMUserInterfaceGame(gGameApp.ActiveInterface).Viewport;
end;

// Stick axis (0..255) -> -1..1 outside the dead zone
function Axis(aValue: Integer): Single;
begin
  Result := 0;
  if aValue < 128 - STICK_DEAD then Result := (aValue - (128 - STICK_DEAD)) / (128 - STICK_DEAD);
  if aValue > 128 + STICK_DEAD then Result := (aValue - (128 + STICK_DEAD)) / (127 - STICK_DEAD);
end;

procedure PressKey(aKey: Word);
begin
  kam_key(KEY_DOWN, aKey, 0);
  kam_key(KEY_UP, aKey, 0);
end;

procedure MouseButton(const aIn: TVrInput; aBtn: LongWord; aMouse: Integer);
begin
  if Pressed(aIn, aBtn) then
  begin
    gCursorShown := True;
    kam_mouse(TOUCH_DOWN, aMouse, Round(gCursorX), Round(gCursorY));
  end
  else
  if (aIn.Buttons and aBtn = 0) and (gPrev.Buttons and aBtn <> 0) then
    kam_mouse(TOUCH_UP, aMouse, Round(gCursorX), Round(gCursorY));
end;

procedure MoveCursorTo(aX, aY: Single);
var
  dx, dy, d: Single;
begin
  // Holding an order: the cursor only turns the facing arrow, like the PC game restricts the
  // mouse to the direction circle, so a held stick can't run off (and scroll the view)
  if gOrdering then
  begin
    dx := aX - gOrderX;
    dy := aY - gOrderY;
    d := Hypot(dx, dy);
    if d > DIR_CURSOR_CIRCLE_RAD then
    begin
      aX := gOrderX + dx * DIR_CURSOR_CIRCLE_RAD / d;
      aY := gOrderY + dy * DIR_CURSOR_CIRCLE_RAD / d;
    end;
  end;
  gCursorX := EnsureRange(aX, 0, gVirtW - 1);
  gCursorY := EnsureRange(aY, 0, gVirtH - 1);
  gCursorShown := True;
  kam_mouse(TOUCH_MOVE, MOUSE_LEFT, Round(gCursorX), Round(gCursorY));
end;

// ---- Menu navigation with the D-pad: jump the cursor to the next control in that direction ----

function MenuControls: TKMMasterControl;
begin
  Result := nil;
  if (gGameApp <> nil) and (gGameApp.ActiveInterface <> nil) then
    Result := gGameApp.ActiveInterface.MyControls;
end;

// Controls the player can click: visible, enabled, not covered by another panel
function IsNavTarget(aMaster: TKMMasterControl; C: TKMControl): Boolean;
const
  KINDS: array [0..9] of string = ('Button', 'CheckBox', 'Radio', 'TrackBar', 'DropBox', 'DropList',
                                   'ListBox', 'ColumnBox', 'Edit', 'Tab');
var
  I: Integer;
  hit: TKMControl;
  cx, cy: Integer;
begin
  Result := False;
  if not C.IsClickable or not C.Hitable or (C.Width < 6) or (C.Height < 6) then Exit;
  if Assigned(C.OnClick) or Assigned(C.OnClickShift) or C.Focusable then
    Result := True
  else
    for I := Low(KINDS) to High(KINDS) do
      if Pos(KINDS[I], C.ClassName) > 0 then
        Result := True;
  if not Result then Exit;

  // Covered by a dialog or panel on top?
  cx := C.AbsLeft + C.Width div 2;
  cy := C.AbsTop + C.Height div 2;
  if (cx < 0) or (cy < 0) or (cx >= gVirtW) or (cy >= gVirtH) then Exit(False);
  hit := aMaster.HitControl(cx, cy);
  while (hit <> nil) and (hit <> C) do
    hit := hit.Parent;
  Result := hit = C;
end;

procedure CollectTargets(aMaster: TKMMasterControl; P: TKMPanel; var aList: TArray<TKMControl>);
var
  I: Integer;
  C: TKMControl;
begin
  for I := 0 to P.ChildCount - 1 do
  begin
    C := P.Childs[I];
    if not C.Visible then Continue;
    if C is TKMPanel then
      CollectTargets(aMaster, TKMPanel(C), aList)
    else
    if IsNavTarget(aMaster, C) then
    begin
      SetLength(aList, Length(aList) + 1);
      aList[High(aList)] := C;
    end;
  end;
end;

// aDX, aDY: direction (-1, 0, 1). (0, 0) = nearest control.
procedure NavigateMenu(aDX, aDY: Integer);
var
  master: TKMMasterControl;
  list: TArray<TKMControl>;
  I: Integer;
  cx, cy, along, across, score, best: Single;
  target: TKMControl;
begin
  master := MenuControls;
  if (master = nil) or (master.MasterPanel = nil) then Exit;
  list := nil;
  CollectTargets(master, master.MasterPanel, list);
  target := nil;
  best := MaxSingle;
  for I := 0 to High(list) do
  begin
    cx := list[I].AbsLeft + list[I].Width / 2 - gCursorX;
    cy := list[I].AbsTop + list[I].Height / 2 - gCursorY;
    if (aDX = 0) and (aDY = 0) then
      score := Hypot(cx, cy)
    else
    begin
      along := cx * aDX + cy * aDY;
      across := Abs(cx * aDY) + Abs(cy * aDX);
      if along < 8 then Continue;
      score := along + 2.5 * across;
    end;
    if score < best then
    begin
      best := score;
      target := list[I];
    end;
  end;
  if target <> nil then
    MoveCursorTo(target.AbsLeft + target.Width / 2, target.AbsTop + target.Height / 2);
end;

// True on the press and then repeatedly while held (after 9 frames, every 4 frames)
function Repeated(const aIn: TVrInput; aBtn: LongWord): Boolean;
begin
  Result := False;
  if aIn.Buttons and aBtn = 0 then
  begin
    if gRepeatBtn = aBtn then gRepeatBtn := 0;
    Exit;
  end;
  if Pressed(aIn, aBtn) then
  begin
    gRepeatBtn := aBtn;
    gRepeatFrames := 0;
    Exit(True);
  end;
  if gRepeatBtn <> aBtn then Exit;
  Inc(gRepeatFrames);
  Result := (gRepeatFrames >= 9) and ((gRepeatFrames - 9) mod 4 = 0);
end;

// D-pad jumps between buttons (menus, and the sidebar / dialogs in game). In menus L / R scroll lists.
procedure HandleNavButtons(const aIn: TVrInput; aMenu: Boolean);
begin
  if kam_text_input_active <> 0 then Exit;
  if Repeated(aIn, BTN_UP)    then if gCursorShown then NavigateMenu( 0, -1) else NavigateMenu(0, 0);
  if Repeated(aIn, BTN_DOWN)  then if gCursorShown then NavigateMenu( 0,  1) else NavigateMenu(0, 0);
  if Repeated(aIn, BTN_LEFT)  then if gCursorShown then NavigateMenu(-1,  0) else NavigateMenu(0, 0);
  if Repeated(aIn, BTN_RIGHT) then if gCursorShown then NavigateMenu( 1,  0) else NavigateMenu(0, 0);
  if not aMenu then Exit;
  if Repeated(aIn, BTN_LTRIGGER or BTN_L1) then kam_wheel( 1, Round(gCursorX), Round(gCursorY));
  if Repeated(aIn, BTN_RTRIGGER or BTN_R1) then kam_wheel(-1, Round(gCursorX), Round(gCursorY));
end;

// Rear touch pad works like a laptop touchpad: sliding a finger moves the cursor
procedure HandleRearPad(const aIn: TVrInput);
begin
  if (aIn.BackTouches > 0) and (gPrev.BackTouches > 0) and (aIn.Touches = 0) then
    if (aIn.BX <> gPrev.BX) or (aIn.BY <> gPrev.BY) then
      MoveCursorTo(gCursorX + (aIn.BX - gPrev.BX) * REAR_GAIN, gCursorY + (aIn.BY - gPrev.BY) * REAR_GAIN);
end;

// Right stick moves a mouse cursor (hover works: house / road placement previews follow it),
// Cross = left button, Circle = right button. Touching the screen hides it.
// In menus the left stick moves it too.
procedure HandleCursor(const aIn: TVrInput; aMenu: Boolean);
var
  ax, ay: Single;
begin
  if aIn.Touches > 0 then
  begin
    gCursorX := aIn.X0;
    gCursorY := aIn.Y0;
    gCursorShown := False;
    IGNORE_MOUSE_SCROLLING := True; // no edge scrolling from a finger left near the border
    Exit;
  end;

  if not aMenu and Pressed(aIn, ORDER_BTNS) and not gOrdering then
  begin
    gOrdering := True;
    gOrderX := gCursorX;
    gOrderY := gCursorY;
  end;

  ax := Axis(aIn.RX);
  ay := Axis(aIn.RY);
  if aMenu and (ax = 0) and (ay = 0) then
  begin
    ax := Axis(aIn.LX);
    ay := Axis(aIn.LY);
  end;
  if (ax <> 0) or (ay <> 0) then
  begin
    // Squared response: slow and precise near the center, fast at full tilt
    // Also enables edge scrolling: pushing the cursor against the screen border scrolls the map
    MoveCursorTo(gCursorX + Abs(ax) * ax * CURSOR_SPEED, gCursorY + Abs(ay) * ay * CURSOR_SPEED);
  end;

  HandleRearPad(aIn);
  MouseButton(aIn, BTN_CROSS, MOUSE_LEFT);
  // In game R is the main order button: the right thumb stays on the stick to turn the
  // direction arrow while R is held. Circle does the same for quick orders.
  if aMenu then
    MouseButton(aIn, BTN_CIRCLE, MOUSE_RIGHT)
  else
    MouseButton(aIn, ORDER_BTNS, MOUSE_RIGHT);
  // Order given: the cursor springs back to where it was given
  if gOrdering and (aMenu or (aIn.Buttons and ORDER_BTNS = 0)) then
  begin
    gOrdering := False;
    if not aMenu then
      MoveCursorTo(gOrderX, gOrderY);
  end;
end;

// In game:
//   left stick = scroll the map, L held + left stick up/down = zoom (pinch works too),
//   right stick / rear touch pad = cursor, Cross = left click (select, build),
//   R or Circle = right click (order; hold and turn the right stick for the facing),
//   D-pad = walk the sidebar buttons, Triangle = go to the last alert,
//   Start / Square = menu / back, Select = pause.
// While an order is held the view stays put, so the direction arrow stays on its target.
procedure HandleButtons(const aIn: TVrInput);
var
  vp: TKMViewport;
  dx, dy: Single;
  pos: TKMPointF;
  ordering: Boolean;
begin
  vp := GameViewport;
  ordering := (vp <> nil) and (aIn.Buttons and ORDER_BTNS <> 0);
  if (vp <> nil) and (kam_text_input_active = 0) and not ordering then
  begin
    dx := Axis(aIn.LX);
    dy := Axis(aIn.LY);
    if aIn.Buttons and (BTN_LTRIGGER or BTN_L1) <> 0 then
    begin
      // Zoom: push up = closer
      if dy <> 0 then
        vp.Zoom := vp.Zoom * Power(ZOOM_STEP, -dy * Abs(dy) * 2);
    end
    else
    if (dx <> 0) or (dy <> 0) then
    begin
      // SCROLL_SPEED screen pixels per frame at full tilt, whatever the zoom
      pos := vp.Position;
      pos.X := pos.X + dx * SCROLL_SPEED / (CELL_SIZE_PX * vp.Zoom);
      pos.Y := pos.Y + dy * SCROLL_SPEED / (CELL_SIZE_PX * vp.Zoom);
      vp.Position := pos;
    end;
  end;

  HandleNavButtons(aIn, vp = nil);
  HandleCursor(aIn, vp = nil);
  // kam_mouse clears this each call, so set it after the cursor update: no edge scrolling
  // while an order is held
  if ordering then
    IGNORE_MOUSE_SCROLLING := True;

  if Pressed(aIn, BTN_START) or Pressed(aIn, BTN_SQUARE) then
    kam_back;
  if (gResKeys <> nil) and (vp <> nil) then
  begin
    if Pressed(aIn, BTN_TRIANGLE) then PressKey(gResKeys[kfCenterAlert]);
    if Pressed(aIn, BTN_SELECT) then PressKey(gResKeys[kfPause]);
  end;
end;

procedure LoadTapScript;
var
  sl: TStringList;
  parts: TStringArray;
  I, N: Integer;
begin
  if not FileExists(DATA_DIR + 'dbg_input.txt') then Exit;
  sl := TStringList.Create;
  try
    sl.LoadFromFile(DATA_DIR + 'dbg_input.txt');
    N := 0;
    SetLength(gScript, sl.Count);
    for I := 0 to sl.Count - 1 do
    begin
      parts := Trim(sl[I]).Split([' ']);
      if Length(parts) < 3 then Continue;
      gScript[N].Frame := StrToIntDef(parts[0], 0);
      if parts[1] = 'b' then
      begin
        if Length(parts) < 4 then Continue;
        gScript[N].Kind := 'b';
        gScript[N].A := StrToIntDef('$' + parts[2], 0);
        gScript[N].B := StrToIntDef(parts[3], 1);
      end
      else
      if parts[1] = 's' then
      begin
        if Length(parts) < 5 then Continue;
        gScript[N].Kind := 's';
        gScript[N].A := StrToIntDef(parts[2], 128);
        gScript[N].C := StrToIntDef(parts[3], 128);
        gScript[N].B := StrToIntDef(parts[4], 1);
      end
      else
      begin
        gScript[N].Kind := 't';
        gScript[N].A := StrToIntDef(parts[1], 0);
        gScript[N].B := StrToIntDef(parts[2], 0);
      end;
      Inc(N);
    end;
    SetLength(gScript, N);
    LogLine('[kam] input script: ' + IntToStr(N) + ' events');
  finally
    sl.Free;
  end;
end;

// Fakes a short touch for scripted taps: finger down on the tap frame, up 4 frames later
procedure ApplyTapScript(aFrame: Cardinal; var aIn: TVrInput);
var
  I: Integer;
begin
  for I := 0 to High(gScript) do
  with gScript[I] do
    if Kind = 's' then
    begin
      if (aFrame >= Frame) and (aFrame < Frame + Cardinal(B)) then
      begin
        aIn.RX := A;
        aIn.RY := C;
      end;
    end
    else
    if Kind = 'b' then
    begin
      if (aFrame >= Frame) and (aFrame < Frame + Cardinal(B)) then
        aIn.Buttons := aIn.Buttons or LongWord(A);
      if aFrame = Frame then
        LogLine(Format('[kam] buttons $%x for %d frames', [A, B]));
    end
    else
    if (aFrame >= Frame) and (aFrame < Frame + 4) then
    begin
      aIn.Touches := 1;
      aIn.X0 := A;
      aIn.Y0 := B;
      if aFrame = Frame then
        LogLine(Format('[kam] tap %d,%d', [A, B]));
    end;
end;

// The game's own cursor (gauntlet, scroll arrows, ...) from GUI.rx, like the PC version.
// Falls back to a plain arrow before the sprites are loaded.
procedure DrawCursor;
const
  // Hotspot corrections from TKMSystem.MakeCursors
  SF = 17; SH = 8;
  CURSOR_OFFSET_X: array [TKMCursorImageType] of Integer = (0,0,20, 0, 0,-8, 9,0, 1,1,1,0,-1,-1,-1,0, SH,SF,SF,SF,SH, 0, 0,0, 0,0,0,27,0);
  CURSOR_OFFSET_Y: array [TKMCursorImageType] of Integer = (0,9,10,18,20,44,13,0,-1,0,1,1, 1, 0,-1,0, 0 ,0 ,SH,SF,SF,SF,SH,0,28,0,0,28,0);
var
  kind: TKMCursorImageType;
  idx: Integer;
  hx, hy: Integer;
  pivot: TKMPoint;
begin
  kind := kmcDefault;
  if gSystem <> nil then
    kind := gSystem.Cursor;
  if kind = kmcInvisible then Exit;
  if kind = kmcAnimatedDirSelector then
    kind := kmcDefault;
  idx := CURSOR_SPRITE_INDEX[kind];
  if (gRes <> nil) and (gRes.Sprites <> nil) and (idx < Length(gGFXData[rxGui]))
  and (idx < gRes.Sprites[rxGui].RXData.Count) and (gGFXData[rxGui, idx].Tex.TexID <> 0) then
    with gGFXData[rxGui, idx] do
    begin
      pivot.X := gRes.Sprites[rxGui].RXData.Pivot[idx].X;
      pivot.Y := gRes.Sprites[rxGui].RXData.Pivot[idx].Y;
      hx := Max(-pivot.X + CURSOR_OFFSET_X[kind], 0);
      hy := Max(-pivot.Y + CURSOR_OFFSET_Y[kind], 0);
      vr_draw_sprite(Tex.TexID, Tex.u1, Tex.v1, Tex.u2, Tex.v2,
                     Round(gCursorX) - hx, Round(gCursorY) - hy, PxWidth, PxHeight);
    end
  else
    vr_draw_cursor(gCursorX, gCursorY);
end;

// Clocks: level 0 = 222 / 111 MHz, 1 = 333 / 166, 2 = 444 / 222 (CPU / GPU).
// power=auto runs at the lowest level that keeps the frame rate, which is where the battery
// goes: idle menus, a paused or quiet map need far less than a big battle. Loading (a long
// frame, or the engine's loading callbacks) jumps straight to the top level.
procedure ApplyClocks;
begin
  vr_clock_level(gClockLevel);
end;

procedure SetClockLevel(aLevel: Integer);
begin
  aLevel := EnsureRange(aLevel, 0, gMaxLevel);
  if not gAutoPower then aLevel := gMaxLevel;
  gClockLevel := aLevel;
  gGovSum := 0;
  gGovMax := 0;
  gGovN := 0;
  gGovCalm := 0;
  ApplyClocks;
end;

// aBusy: this frame's work (input, update, draw, swap) in microseconds
procedure GovernClocks(aBusy: Int64);
const
  // Work time grows by this much one level down (clock ratio)
  SLOWER: array [1..2] of Single = (333 / 222, 444 / 333);
var
  budget, avg: Single;
begin
  if not gAutoPower then Exit;
  budget := 1000000 / gFpsCap;
  // Loading (engine callback or a very long frame): full speed for the next 3 s
  if (vr_clock_take_boost <> 0) or (aBusy > 3 * budget) then
  begin
    SetClockLevel(gMaxLevel);
    gGovHold := 3 * gFpsCap;
    Exit;
  end;
  if gGovHold > 0 then
  begin
    Dec(gGovHold);
    Exit;
  end;
  // Running late: up at once
  if (aBusy > 0.85 * budget) and (gClockLevel < gMaxLevel) then
  begin
    SetClockLevel(gClockLevel + 1);
    Exit;
  end;
  gGovSum := gGovSum + aBusy;
  if aBusy > gGovMax then gGovMax := aBusy;
  Inc(gGovN);
  if gGovN < gFpsCap then Exit; // judge once per second
  avg := gGovSum / gGovN;
  // Down only if the slower clock still leaves plenty of room, two seconds in a row
  if (gClockLevel > 0) and (avg * SLOWER[gClockLevel] < 0.6 * budget)
  and (gGovMax * SLOWER[gClockLevel] < 0.9 * budget) then
    Inc(gGovCalm)
  else
    gGovCalm := 0;
  gGovSum := 0;
  gGovMax := 0;
  gGovN := 0;
  if gGovCalm >= 2 then
    SetClockLevel(gClockLevel - 1);
end;

// Menus render at 1270x720 scaled down, the game map at the native 960x544 (like the Android host,
// which uses a smaller minimum size in game)
function StatsPageVisible: Boolean;
begin
  Result := (gGameApp <> nil) and (gGame <> nil) and (gGame.GamePlayInterface <> nil)
    and (gGameApp.ActiveInterface = gGame.GamePlayInterface)
    and gGame.GamePlayInterface.IsFullScreenPageVisible;
end;

procedure UpdateScreenMode;
var
  ig, st: Boolean;
  w, h: Integer;
begin
  ig := kam_in_game <> 0;
  st := not ig and StatsPageVisible;
  if (ig = gInGame) and (st = gStatsPage) then Exit;
  gInGame := ig;
  gStatsPage := st;
  if ig then begin w := GAME_W; h := GAME_H; end
  else if st then begin w := STATS_W; h := STATS_H; end
  else begin w := VIRT_W; h := VIRT_H; end;
  gCursorX := gCursorX * w / gVirtW;
  gCursorY := gCursorY * h / gVirtH;
  gVirtW := w;
  gVirtH := h;
  vr_gl_set_virtual(w, h);
  kam_resize(w, h);
  ApplyClocks;
  LogLine(Format('[kam] screen %dx%d', [w, h]));
end;

// Reads (or creates with defaults) ux0:data/kamremake/vita.cfg and applies clocks and frame cap
procedure LoadConfig;
var
  sl: TStringList;
  cpu: Integer;
begin
  sl := TStringList.Create;
  try
    if FileExists(DATA_DIR + CONFIG_FILE) then
      sl.LoadFromFile(DATA_DIR + CONFIG_FILE);
    // Version 3: clocks follow the load (power=auto)
    if sl.Values['version'] <> '3' then
    begin
      sl.Clear;
      sl.Add('# KaM Remake Vita settings (edit with VitaShell, restart the game)');
      sl.Add('version=3');
      sl.Add('# fps: 30 = saves battery, 60 = smoothest');
      sl.Add('fps=30');
      sl.Add('# power: auto = CPU / GPU clocks follow the load (longest battery life),');
      sl.Add('#        max = always the top clock below');
      sl.Add('power=auto');
      sl.Add('# top CPU clock: 444 (GPU 222) or 333 (GPU 166)');
      sl.Add('cpu=444');
      try
        sl.SaveToFile(DATA_DIR + CONFIG_FILE);
      except
      end;
    end;
    gFpsCap := StrToIntDef(sl.Values['fps'], 30);
    if gFpsCap < 20 then gFpsCap := 20;
    if gFpsCap > 60 then gFpsCap := 60;
    cpu := StrToIntDef(sl.Values['cpu'], 444);
    if cpu >= 444 then gMaxLevel := 2 else gMaxLevel := 1;
    gAutoPower := not SameText(Trim(sl.Values['power']), 'max');
  finally
    sl.Free;
  end;
  SetClockLevel(gMaxLevel); // boot and the first frames load: full speed
  LogLine(Format('[kam] config: fps %d, power %s, top clock %d MHz',
    [gFpsCap, IfThen(gAutoPower, 'auto', 'max'), IfThen(gMaxLevel = 2, 444, 333)]));
end;

procedure VitaMainRun;
var
  input: TVrInput;
  frames, idle: Cardinal;
  cap: Integer;
  t0, t1, t2, tStart, tEngine, tSwap, tSlowest: Int64;
  draws, merged: LongWord;
begin
  LogLine('[kam] all units initialized, revision ' + GAME_REVISION);
  vr_pin_main_thread;
  if vr_gl_init(VIRT_W, VIRT_H) = 0 then
  begin
    LogLine('[kam] vitaGL init failed');
    Exit;
  end;
  LogLine('[kam] vitaGL ready');
  LoadConfig;

  kam_set_callbacks(@CALLBACKS);
  vr_splash_begin(SPLASH_STEPS);
  if kam_init(DATA_DIR, VIRT_W, VIRT_H) = 0 then
  begin
    LogLine('[kam] kam_init failed');
    Exit;
  end;
  vr_splash_end;
  LogLine('[kam] engine started');

  gShots := FileExists(DATA_DIR + 'dbg_shots.txt');
  LoadTapScript;
  FillChar(gPrev, SizeOf(gPrev), 0);
  gPrev.LX := 128; gPrev.LY := 128; gPrev.RX := 128; gPrev.RY := 128;
  frames := 0;
  idle := 0;
  gCursorX := VIRT_W / 2;
  gCursorY := VIRT_H / 2;
  tStart := vr_time_us;
  tEngine := 0;
  tSwap := 0;
  tSlowest := 0;
  while not gQuit do
  begin
    t0 := vr_time_us;
    vr_input_poll(input);
    ApplyTapScript(frames, input);
    HandleTouch(input);
    HandleButtons(input);
    if (input.Buttons <> 0) or (input.Touches > 0) or (input.BackTouches > 0)
    or (Axis(input.LX) <> 0) or (Axis(input.LY) <> 0) or (Axis(input.RX) <> 0) or (Axis(input.RY) <> 0) then
      idle := 0
    else
      Inc(idle);
    gPrev := input;
    kam_frame;
    if gCursorShown then
      DrawCursor;
    // Debug: screenshots of the first seconds (ux0:data/kamremake/shot_N.bmp) when dbg_shots.txt exists
    if gShots and ((frames = 120) or (frames = 600)) then
      vr_gl_screenshot(PAnsiChar(AnsiString(DATA_DIR + 'shot_' + IntToStr(frames) + '.bmp')));
    t1 := vr_time_us;
    vr_gl_swap;
    t2 := vr_time_us;
    UpdateScreenMode;
    GovernClocks(t2 - t0);
    Inc(gLevelFrames[gClockLevel]);
    // Frame cap: sleep the rest of the frame (below 60 fps vsync alone would not idle the CPU).
    // Nothing moves on a menu or a paused game: after 2 s without input draw only 15 frames a second.
    cap := gFpsCap;
    if (idle > 2 * gFpsCap) and (not gInGame or ((gGame <> nil) and gGame.IsPaused))
    and (gRes <> nil) and gRes.Sprites.GameResLoadCompleted then // menus also finish loading sprites
      cap := Min(cap, 15);
    if cap < 60 then
      vr_sleep_us(1000000 div cap - (vr_time_us - t0) - 1000);

    Inc(tEngine, t1 - t0);
    Inc(tSwap, t2 - t1);
    if t2 - t0 > tSlowest then tSlowest := t2 - t0;
    Inc(frames);
    if frames mod 120 = 0 then
    begin
      // Performance: fps; engine = input + game update + draw calls (CPU), swap = waiting for GPU / vsync
      vr_batch_stats(draws, merged);
      LogLine(Format('[kam] frame %d, %.1f fps, engine %.1f ms (ticks %.1f, render %.1f), swap %.1f ms, slowest %.1f ms, ' +
                     'draws %d/frame (%d merged), heap %d MB pascal, %d MB total%s',
        [frames, 120 * 1000000 / (t2 - tStart), tEngine / 120000, vr_prof_take(0) / 120000, vr_prof_take(1) / 120000,
         tSwap / 120000, tSlowest / 1000, draws div 120, merged div 120,
         vr_mem_used shr 20, vr_heap_used shr 20, IfThen(gInGame, ', in game', '')]));
      tStart := t2;
      tEngine := 0;
      tSwap := 0;
      tSlowest := 0;
    end;
    if frames mod 1200 = 0 then
    begin
      vr_gl_mem_report;
      // Share of frames at 222 / 333 / 444 MHz since the last report
      LogLine(Format('[kam] clocks: 222 %d%%, 333 %d%%, 444 %d%%',
        [gLevelFrames[0] * 100 div 1200, gLevelFrames[1] * 100 div 1200, gLevelFrames[2] * 100 div 1200]));
      FillChar(gLevelFrames, SizeOf(gLevelFrames), 0);
    end;
    if frames mod 600 = 0 then
      vr_batch_report;
  end;
  kam_shutdown;
  LogLine('[kam] quit');
end;

end.
