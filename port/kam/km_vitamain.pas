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
  KM_System, KM_Resource, KM_ResSprites, KM_Controls, KM_Game, KM_InterfaceGamePlay,
  KM_ControlsList, KM_ControlsTrackBar, KM_Cursor, KM_RenderUI, KM_ResFonts, KM_ResSound, KM_Sound,
  KM_GameSettings, KM_ResTexts, KM_HandsCollection, KM_GUIGameBuild, KM_ControlsBase, LCLType;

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
    BX1, BY1: Single;     // second rear point
  end;

  TInputMode = (imFocus, imStick, imTouch);
  TRearState = (rsIdle, rsPending, rsPan, rsTwo, rsPinch, rsIgnored);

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
procedure vr_sleep_input_us(aUs: LongInt); cdecl; external name 'vr_sleep_input_us';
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
  ORDER_BTNS = BTN_RTRIGGER or BTN_R1; // right click in game
  STICK_DEAD = 32;       // analog stick dead zone (center is 128)
  SPLASH_STEPS = 9;    // engine loading steps during kam_init (the log prints the real count)
  SCROLL_SPEED = 10;     // map scroll, virtual pixels per frame at full stick
  ZOOM_STEP = 1.02;      // zoom factor per frame while L/R is held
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
  gGovN, gGovCalm, gGovHold, gGovLate: Integer;
  gLevelFrames: array [0..2] of Cardinal; // frames spent per clock level (log)
  gOrdering: Boolean = False;   // order button held in game
  gOrderX, gOrderY: Single;     // where the order was given
  gVirtW: Integer = VIRT_W;
  gVirtH: Integer = VIRT_H;
  gInGame: Boolean;

  // Right stick cursor
  gCursorX, gCursorY: Single;
  gCursorIdle: Single;      // seconds since the stick cursor last moved
  gStickHeld: Single;       // seconds at full tilt (speed ramp)
  gMode: TInputMode = imFocus;

  // Focus (menus, side panel)
  gFocus: TKMControl;       // compared by address with live controls only
  gFocusL, gFocusT, gFocusW, gFocusH: Integer;
  gFocusX, gFocusY: Single;
  gFocusDown: Boolean;
  gRingL, gRingT, gRingW, gRingH: Single; // drawn ring, slides toward the focus
  gStickNavDir: LongWord;
  gStickNavFrames: Integer;
  gHintUntil: Int64;        // in game: show the button bar until this time

  // Rear touch pad gestures
  gRear: TRearState = rsIdle;
  gRearX0, gRearY0, gRearD0, gRearDist, gRearWheel: Single;
  gRearT0: Int64;

  // Auto-hiding side panel in game
  gSlide: Single;           // 0 = shown, 224 = off the left edge
  gSlideDirty: Boolean;
  gSidebarPinned: Boolean;
  gSidebarShowAt: Int64;
  gLastSel: Pointer;

  // Build wheel
  gWheel: Boolean;
  gWheelSel, gWheelLastSel: Integer;
  gWheelItems: array of Integer;   // VitaButton indexes on the ring
  gLDownAt: Int64;
  gLZoom: Boolean;
  gRBuild: Boolean;  // R went down in build mode: it is the left button (place, drag roads)

  // ux0:data/kamremake/vita.cfg
  gFpsCap: Integer;     // frame rate limit (30 saves battery, 60 = smoothest)
  gCap: Integer = 30;   // limit in force this frame (lower on idle screens)
  gStartDown: Int64;    // Start: tap = side panel, hold = game menu
  gStartHeld: Boolean;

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

// ---- Three input styles that never fight (docs/VITA_UX.md, section 1) ----
//   imFocus: D-pad / left stick in menus move a highlight between controls, Cross presses it.
//   imStick: the right stick moves the world cursor; only the stick and order spring-back move it.
//   imTouch: the finger is the pointer; it leaves the stick cursor and the focus where they were.
// The engine sees one mouse: it is moved to whichever style was used last.

procedure SendMouse(aAction, aBtn: Integer; aX, aY: Single);
begin
  kam_mouse(aAction, aBtn, Round(aX), Round(aY));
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
  gMode := imStick;
  gCursorIdle := 0;
  SendMouse(TOUCH_MOVE, MOUSE_LEFT, gCursorX, gCursorY);
end;

// Mouse button at the stick cursor (switches the engine mouse back to it)
procedure CursorButton(const aIn: TVrInput; aBtn: LongWord; aMouse: Integer);
begin
  if Pressed(aIn, aBtn) then
  begin
    gMode := imStick;
    gCursorIdle := 0;
    SendMouse(TOUCH_DOWN, aMouse, gCursorX, gCursorY);
  end
  else
  if (aIn.Buttons and aBtn = 0) and (gPrev.Buttons and aBtn <> 0) then
    SendMouse(TOUCH_UP, aMouse, gCursorX, gCursorY);
end;

// ---- Focus navigation ----

function MenuControls: TKMMasterControl;
begin
  Result := nil;
  if (gGameApp <> nil) and (gGameApp.ActiveInterface <> nil) then
    Result := gGameApp.ActiveInterface.MyControls;
end;

// Controls the player can press: visible, enabled, not covered by another panel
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

function NavTargets: TArray<TKMControl>;
var
  master: TKMMasterControl;
begin
  Result := nil;
  master := MenuControls;
  if (master <> nil) and (master.MasterPanel <> nil) then
    CollectTargets(master, master.MasterPanel, Result);
end;

// gFocus is only compared by address with live controls, never used before this check
function FocusAlive(const aList: TArray<TKMControl>): Boolean;
var
  I: Integer;
begin
  Result := False;
  if gFocus <> nil then
    for I := 0 to High(aList) do
      if aList[I] = gFocus then
        Exit(True);
end;

procedure SetFocus(C: TKMControl);
begin
  if C = nil then Exit;
  if (C <> gFocus) and (gFocus <> nil) and (gRes <> nil) then
    gSoundPlayer.Play(sfxnButtonClick, 0.3); // soft tick on every move
  gFocus := C;
  // The ring is drawn from these numbers only (the control may be freed by the next frame)
  gFocusL := C.AbsLeft;
  gFocusT := C.AbsTop;
  gFocusW := C.Width;
  gFocusH := C.Height;
  gFocusX := C.AbsLeft + C.Width / 2;
  gFocusY := C.AbsTop + C.Height / 2;
  gMode := imFocus;
  // Hover the engine mouse there: buttons light up and hints show, like on the PC
  SendMouse(TOUCH_MOVE, MOUSE_LEFT, gFocusX, gFocusY);
end;

// First control of a new screen: the top one, left first on the same row
function DefaultTarget(const aList: TArray<TKMControl>): TKMControl;
var
  I: Integer;
  score, best: Single;
begin
  Result := nil;
  // A list screen (maps, saves, campaigns) starts on its biggest list, like a console menu
  best := 0;
  for I := 0 to High(aList) do
    if (aList[I] is TKMSearchableList) and (aList[I].Height > 150)
    and (aList[I].Width * aList[I].Height > best) then
    begin
      best := aList[I].Width * aList[I].Height;
      Result := aList[I];
    end;
  // (no automatic selection: map / save lists fill in the background and selecting a row before
  // the scan is done trips an assertion in KM_Maps)
  if Result <> nil then
    Exit;
  best := MaxSingle;
  for I := 0 to High(aList) do
  begin
    score := aList[I].AbsTop + aList[I].AbsLeft * 0.3;
    if score < best then
    begin
      best := score;
      Result := aList[I];
    end;
  end;
end;

// The focus needs the side panel on screen: bring it in at once (no slide)
procedure ShowSidebarNow;
begin
  if gInGame and (gSlide > 0) and (gGame <> nil) and (gGame.GamePlayInterface <> nil)
  and (gGameApp.ActiveInterface = gGame.GamePlayInterface) then
  begin
    gSlide := 0;
    gGame.GamePlayInterface.SetSidebarSlide(0);
  end;
  gSidebarPinned := True;
end;

// aDX, aDY: direction (-1, 0, 1); (0, 0) = nearest to the last focus
procedure NavigateFocus(aDX, aDY: Integer);
var
  list: TArray<TKMControl>;
  I: Integer;
  cx, cy, along, across, score, best: Single;
  target: TKMControl;
begin
  if gInGame then
    ShowSidebarNow;
  list := NavTargets;
  if Length(list) = 0 then Exit;
  // Coming back to focus mode: resume where the focus was
  if (gMode <> imFocus) and FocusAlive(list) then
  begin
    SetFocus(gFocus);
    Exit;
  end;
  target := nil;
  best := MaxSingle;
  for I := 0 to High(list) do
  begin
    if list[I] = gFocus then Continue;
    cx := list[I].AbsLeft + list[I].Width / 2 - gFocusX;
    cy := list[I].AbsTop + list[I].Height / 2 - gFocusY;
    if (aDX = 0) and (aDY = 0) or not FocusAlive(list) then
      score := Hypot(cx, cy)
    else
    begin
      // Edge to edge, so wide lists and narrow buttons compare fairly:
      // along = gap in the direction of travel, across = gap sideways (0 when they overlap)
      if aDY <> 0 then
      begin
        if aDY > 0 then along := list[I].AbsTop - (gFocusT + gFocusH)
                   else along := gFocusT - (list[I].AbsTop + list[I].Height);
        across := Max(0, Max(list[I].AbsLeft - (gFocusL + gFocusW), gFocusL - (list[I].AbsLeft + list[I].Width)));
        if (along < -4) or (cy * aDY < 4) then Continue;
      end
      else
      begin
        if aDX > 0 then along := list[I].AbsLeft - (gFocusL + gFocusW)
                   else along := gFocusL - (list[I].AbsLeft + list[I].Width);
        across := Max(0, Max(list[I].AbsTop - (gFocusT + gFocusH), gFocusT - (list[I].AbsTop + list[I].Height)));
        if (along < -4) or (cx * aDX < 4) then Continue;
      end;
      score := Max(along, 0) + 3 * across + 0.05 * Hypot(cx, cy);
    end;
    if score < best then
    begin
      best := score;
      target := list[I];
    end;
  end;
  if target <> nil then
    SetFocus(target);
end;

// Lists take Up / Down themselves (selection), True if the selection moved
function ListKey(C: TKMControl; aKey: Word): Boolean;
var
  old: Integer;
begin
  Result := False;
  if not (C is TKMSearchableList) then Exit;
  old := TKMSearchableList(C).ItemIndex;
  TKMSearchableList(C).KeyDown(aKey, []);
  Result := TKMSearchableList(C).ItemIndex <> old;
end;

// True on the press and then repeatedly while held (after 9 frames, every 3 frames)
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
  Result := (gRepeatFrames >= 9) and ((gRepeatFrames - 9) mod 3 = 0);
end;

// Left stick in menus works like the D-pad: one step on a push, then repeats while held
function StickDirection(const aIn: TVrInput): LongWord;
var
  ax, ay: Single;
begin
  Result := 0;
  ax := Axis(aIn.LX);
  ay := Axis(aIn.LY);
  if Max(Abs(ax), Abs(ay)) < 0.5 then Exit;
  if Abs(ax) > Abs(ay) then
    Result := IfThen(ax < 0, BTN_LEFT, BTN_RIGHT)
  else
    Result := IfThen(ay < 0, BTN_UP, BTN_DOWN);
end;

procedure FocusStep(aBtn: LongWord);
var
  list: TArray<TKMControl>;
begin
  list := NavTargets;
  if (gMode = imFocus) and FocusAlive(list) then
  begin
    // Inside a list Up / Down move the selection; at its ends the focus leaves the list
    if (aBtn = BTN_UP) and ListKey(gFocus, VK_UP) then Exit;
    if (aBtn = BTN_DOWN) and ListKey(gFocus, VK_DOWN) then Exit;
    // Sliders: Left / Right change the value (mouse wheel over the slider)
    if (gFocus is TKMTrackBar) and (aBtn in [BTN_LEFT, BTN_RIGHT]) then
    begin
      kam_wheel(IfThen(aBtn = BTN_RIGHT, 1, -1), Round(gFocusX), Round(gFocusY));
      Exit;
    end;
  end;
  case aBtn of
    BTN_UP:    NavigateFocus( 0, -1);
    BTN_DOWN:  NavigateFocus( 0,  1);
    BTN_LEFT:  NavigateFocus(-1,  0);
    BTN_RIGHT: NavigateFocus( 1,  0);
  end;
end;

procedure HandleFocus(const aIn: TVrInput; aMenu: Boolean);
const
  DIRS: array [0..3] of LongWord = (BTN_UP, BTN_DOWN, BTN_LEFT, BTN_RIGHT);
var
  I: Integer;
  dir: LongWord;
  list: TArray<TKMControl>;
begin
  if kam_text_input_active <> 0 then Exit;
  // Focus gone (new screen, dialog, closed panel): menus focus the first control of the new
  // screen, the game hands Cross back to the stick cursor
  if gMode = imFocus then
  begin
    list := NavTargets;
    if not FocusAlive(list) then
    begin
      if aMenu and (Length(list) > 0) then
        SetFocus(DefaultTarget(list))
      else
      begin
        gMode := imStick;
        SendMouse(TOUCH_MOVE, MOUSE_LEFT, gCursorX, gCursorY);
      end;
    end
    else
    if (gFocus.AbsLeft <> gFocusL) or (gFocus.AbsTop <> gFocusT)
    or (gFocus.Width <> gFocusW) or (gFocus.Height <> gFocusH) then
      SetFocus(gFocus); // it moved (scrolled list, resized page)
  end;
  for I := 0 to 3 do
    if Repeated(aIn, DIRS[I]) then
      FocusStep(DIRS[I]);

  if aMenu then
  begin
    dir := StickDirection(aIn);
    if dir = 0 then
      gStickNavDir := 0
    else
    if dir <> gStickNavDir then
    begin
      gStickNavDir := dir;
      gStickNavFrames := 0;
      FocusStep(dir);
    end
    else
    begin
      Inc(gStickNavFrames);
      if (gStickNavFrames >= 9) and ((gStickNavFrames - 9) mod 3 = 0) then
        FocusStep(dir);
    end;

    // L / R: page through the focused list, or scroll what is under the focus
    if Repeated(aIn, BTN_LTRIGGER or BTN_L1) then
      if not ((gMode = imFocus) and ListKey(gFocus, VK_PRIOR)) then
        kam_wheel(1, Round(IfThen(gMode = imFocus, gFocusX, gCursorX)), Round(IfThen(gMode = imFocus, gFocusY, gCursorY)));
    if Repeated(aIn, BTN_RTRIGGER or BTN_R1) then
      if not ((gMode = imFocus) and ListKey(gFocus, VK_NEXT)) then
        kam_wheel(-1, Round(IfThen(gMode = imFocus, gFocusX, gCursorX)), Round(IfThen(gMode = imFocus, gFocusY, gCursorY)));
  end;

  // Cross on the focus
  if gMode <> imFocus then Exit;
  if Pressed(aIn, BTN_CROSS) then
  begin
    if gFocus is TKMSearchableList then
    begin
      if TKMSearchableList(gFocus).ItemIndex < 0 then
        ListKey(gFocus, VK_DOWN)
      else
        TKMSearchableList(gFocus).KeyDown(VK_RETURN, []);
    end
    else
    if not (gFocus is TKMTrackBar) then
    begin
      SendMouse(TOUCH_DOWN, MOUSE_LEFT, gFocusX, gFocusY);
      gFocusDown := True;
    end;
  end;
  if gFocusDown and (aIn.Buttons and BTN_CROSS = 0) then
  begin
    gFocusDown := False;
    SendMouse(TOUCH_UP, MOUSE_LEFT, gFocusX, gFocusY);
  end;
end;

// ---- Rear touch pad: a second hand (grab-pan, pinch zoom, two-finger tap), not a mouse ----
procedure HandleRearPad(const aIn: TVrInput; vp: TKMViewport);
const
  EDGE = 0.08;      // touches that start in this band are the hands holding the Vita
  MOVE_MIN = 18;    // virtual px before a one-finger touch becomes a drag
  PINCH_MIN = 24;   // finger distance change before two fingers become a pinch
  TAP_US = 300000;
  WHEEL_PX = 40;    // menus: finger travel per list scroll step (after REAR_PAN)
  REAR_PAN = 3.0;   // map distance per finger distance
var
  d, dx, dy: Single;
  pos: TKMPointF;
begin
  if aIn.Touches > 0 then
  begin
    gRear := rsIgnored; // the front screen wins
    if aIn.BackTouches = 0 then gRear := rsIdle;
    Exit;
  end;

  if aIn.BackTouches = 0 then
  begin
    // Two-finger tap: pin / unpin the side panel
    if (gRear = rsTwo) and (vr_time_us - gRearT0 < TAP_US) and (vp <> nil) then
    begin
      gSidebarPinned := not gSidebarPinned;
      gSidebarShowAt := 0;
    end;
    gRear := rsIdle;
    Exit;
  end;

  if aIn.BackTouches >= 2 then
  begin
    d := Hypot(aIn.BX1 - aIn.BX, aIn.BY1 - aIn.BY);
    if gRear in [rsIdle, rsPending, rsPan] then
    begin
      gRear := rsTwo;
      gRearT0 := vr_time_us;
      gRearD0 := d;
      gRearDist := d;
    end
    else
    if gRear in [rsTwo, rsPinch] then
    begin
      if Abs(d - gRearD0) > PINCH_MIN then gRear := rsPinch;
      if (gRear = rsPinch) and (vp <> nil) and (gRearDist > 1) then
        vp.Zoom := vp.Zoom * Power(d / gRearDist, 2); // small pad: amplified
      gRearDist := d;
    end;
    Exit;
  end;

  // One finger
  case gRear of
    rsIdle:
      if (aIn.BX < gVirtW * EDGE) or (aIn.BX > gVirtW * (1 - EDGE))
      or (aIn.BY < gVirtH * EDGE) or (aIn.BY > gVirtH * (1 - EDGE)) then
        gRear := rsIgnored
      else
      begin
        gRear := rsPending;
        gRearX0 := aIn.BX;
        gRearY0 := aIn.BY;
        gRearWheel := 0;
      end;
    rsPending:
      if Hypot(aIn.BX - gRearX0, aIn.BY - gRearY0) > MOVE_MIN then
        gRear := rsPan;
    rsTwo, rsPinch:
      gRear := rsIgnored; // one finger lifted: wait until both are up
  end;
  if (gRear = rsPan) and (gPrev.BackTouches = 1) then
  begin
    // The rear pad is small and fingers behind the Vita move little: one stroke goes far
    dx := (aIn.BX - gPrev.BX) * REAR_PAN;
    dy := (aIn.BY - gPrev.BY) * REAR_PAN;
    if vp <> nil then
    begin
      // The map follows the finger, like sliding the parchment from behind
      if gOrdering then Exit;
      pos := vp.Position;
      pos.X := pos.X - dx / (CELL_SIZE_PX * vp.Zoom);
      pos.Y := pos.Y - dy / (CELL_SIZE_PX * vp.Zoom);
      vp.Position := pos;
    end
    else
    begin
      // Menus: slide to scroll the list under the focus
      gRearWheel := gRearWheel + dy;
      while Abs(gRearWheel) >= WHEEL_PX do
      begin
        kam_wheel(IfThen(gRearWheel > 0, 1, -1), Round(gFocusX), Round(gFocusY));
        gRearWheel := gRearWheel - Sign(gRearWheel) * WHEEL_PX;
      end;
    end;
  end;
end;

// ---- World cursor (right stick) ----
// Response: radial dead zone, power curve (precise near the centre), a short ramp to full speed when held
// at the edge, slower over buttons so they are easy to hit. Speed is per second, so 15 / 30 / 60 fps feel the same.
procedure HandleStickCursor(const aIn: TVrInput; aDt: Single);
const
  CUR_SPEED = 900;   // virtual px per second at full tilt
  BOOST = 1.6;       // after RAMP s at full tilt
  RAMP = 0.35;
var
  ax, ay, mag, curve, speed: Single;
  master: TKMMasterControl;
begin
  ax := (aIn.RX - 128) / 127;
  ay := (aIn.RY - 128) / 127;
  mag := Hypot(ax, ay);
  if mag < 0.14 then
  begin
    gStickHeld := 0;
    Exit;
  end;
  if mag > 1 then
  begin
    ax := ax / mag;
    ay := ay / mag;
    mag := 1;
  end;
  curve := Power((mag - 0.14) / 0.86, 2.0);
  if mag > 0.92 then gStickHeld := gStickHeld + aDt else gStickHeld := 0;
  speed := CUR_SPEED * curve * (1 + (BOOST - 1) * EnsureRange((gStickHeld - RAMP) / RAMP, 0, 1));
  if gOrdering then
    speed := speed * 0.5;
  // Over a button: slow down so it is easy to stop on it
  master := MenuControls;
  if (master <> nil) and (master.HitControl(Round(gCursorX), Round(gCursorY)) <> nil)
  and not (master.HitControl(Round(gCursorX), Round(gCursorY)) is TKMPanel) then
    speed := speed * 0.6;
  MoveCursorTo(gCursorX + ax / mag * speed * aDt, gCursorY + ay / mag * speed * aDt);
end;

procedure HandleCursor(const aIn: TVrInput; aMenu: Boolean; aDt: Single);
begin
  if aIn.Touches > 0 then
  begin
    // The finger is its own pointer: the stick cursor and the focus stay where they were
    gMode := imTouch;
    IGNORE_MOUSE_SCROLLING := True; // no edge scrolling from a finger left near the border
    Exit;
  end;

  if not aMenu and Pressed(aIn, ORDER_BTNS) and not gOrdering and not gRBuild then
  begin
    gOrdering := True;
    gOrderX := gCursorX;
    gOrderY := gCursorY;
  end;

  HandleStickCursor(aIn, aDt);

  // Cross clicks at the stick cursor unless the focus has it
  if gMode <> imFocus then
    CursorButton(aIn, BTN_CROSS, MOUSE_LEFT);
  // R = order (right click): the right thumb stays on the stick to turn the facing arrow while R is held
  // In build mode R places (left button): hold R and steer the right stick to lay a long road,
  // the thumb never leaves the stick
  if not aMenu then
    CursorButton(aIn, ORDER_BTNS, IfThen(gRBuild, MOUSE_LEFT, MOUSE_RIGHT));
  // Order given: the cursor springs back to where it was given
  if gOrdering and (aMenu or (aIn.Buttons and ORDER_BTNS = 0)) then
  begin
    gOrdering := False;
    if not aMenu then
      MoveCursorTo(gOrderX, gOrderY);
  end;
end;

// The PC side panel covers a fifth of the 5" screen: the map is full screen and the panel slides in
// only when it is used (D-pad / Square focus, a new selection, a touch at the left edge or on the
// panel, the stick cursor resting on it) and slides out ~1.5 s after the player goes back to the map.
// A two-finger tap on the rear pad pins it.
procedure UpdateSidebar(const aIn: TVrInput; aDt: Single);
const
  SIDEBAR_W = 224;
var
  gp: TKMGamePlayInterface;
  want: Boolean;
  target, old: Integer;
begin
  if not gInGame or (gGame = nil) or (gGame.GamePlayInterface = nil)
  or (gGameApp.ActiveInterface <> gGame.GamePlayInterface) then Exit;
  gp := gGame.GamePlayInterface;
  // Owner's call (round 9): the panel is a toggle, it never hides by itself.
  // Start (tap) or a rear two-finger tap opens / closes it; D-pad and Square open it.
  want := gSidebarPinned;
  target := IfThen(want, 0, SIDEBAR_W);
  old := Round(gSlide);
  if gSlide < target then
    gSlide := Min(target, gSlide + SIDEBAR_W * aDt / 0.15)
  else
    gSlide := Max(target, gSlide - SIDEBAR_W * aDt / 0.12);
  if (Round(gSlide) <> old) or gSlideDirty then
  begin
    gp.SetSidebarSlide(Round(gSlide));
    gSlideDirty := False;
  end;
end;

// ---- Build wheel: hold L and push the right stick (houses on a ring), or L + D-pad for the tools
// (up road, left field, right vineyard, down erase). Release L to pick; the house then follows the
// stick cursor for placement. No side panel needed. ----

function BuildGui: TKMGUIGameBuild;
begin
  Result := nil;
  if gInGame and (gGame <> nil) and (gGame.GamePlayInterface <> nil)
  and (gGameApp.ActiveInterface = gGame.GamePlayInterface) then
    Result := gGame.GamePlayInterface.VitaBuild;
end;

function HandleWheel(const aIn: TVrInput): Boolean;
var
  gui: TKMGUIGameBuild;
  I, n: Integer;
  ax, ay, a: Single;
  lHeld: Boolean;
begin
  Result := False;
  gui := BuildGui;
  lHeld := aIn.Buttons and (BTN_LTRIGGER or BTN_L1) <> 0;
  if (gui = nil) or (kam_text_input_active <> 0) then
  begin
    gWheel := False;
    Exit;
  end;
  ax := (aIn.RX - 128) / 127;
  ay := (aIn.RY - 128) / 127;

  // L pressed: remember when; using the left stick with it means zoom, not the wheel
  if Pressed(aIn, BTN_LTRIGGER or BTN_L1) then
  begin
    gLDownAt := vr_time_us;
    gLZoom := False;
  end;
  if lHeld and ((Axis(aIn.LX) <> 0) or (Axis(aIn.LY) <> 0)) and not gWheel then
    gLZoom := True;

  if not gWheel then
  begin
    // Opens on a short hold of L alone (0.25 s), or at once with the right stick / D-pad
    if not lHeld or gLZoom then Exit;
    if not ((vr_time_us - gLDownAt > 250000) or (Hypot(ax, ay) > 0.5)
    or (aIn.Buttons and (BTN_UP or BTN_DOWN or BTN_LEFT or BTN_RIGHT) <> 0)) then
      Exit;
    // Open: the houses this player may build now
    gWheel := True;
    gWheelSel := -1;
    SetLength(gWheelItems, 0);
    for I := 4 to gui.VitaCount - 1 do
      if gui.VitaButton(I).Enabled and (gui.VitaButton(I).TexID <> 0) then
      begin
        SetLength(gWheelItems, Length(gWheelItems) + 1);
        gWheelItems[High(gWheelItems)] := I;
      end;
  end;

  if not lHeld then
  begin
    gWheel := False;
    if gWheelSel >= 0 then
    begin
      gui.VitaPress(gWheelSel);
      gSoundPlayer.Play(sfxnButtonClick);
      gMode := imStick;
      SendMouse(TOUCH_MOVE, MOUSE_LEFT, gCursorX, gCursorY);
    end;
    Exit(True);
  end;

  // Pick
  n := Length(gWheelItems);
  if (n > 0) and (Hypot(ax, ay) > 0.5) then
  begin
    a := ArcTan2(ax, -ay); // 0 = up, clockwise
    if a < 0 then a := a + 2 * Pi;
    gWheelSel := gWheelItems[Round(a / (2 * Pi) * n) mod n];
  end;
  if aIn.Buttons and BTN_UP <> 0 then gWheelSel := 0;
  if aIn.Buttons and BTN_LEFT <> 0 then gWheelSel := 1;
  if aIn.Buttons and BTN_RIGHT <> 0 then gWheelSel := 2;
  if aIn.Buttons and BTN_DOWN <> 0 then gWheelSel := 3;
  if Pressed(aIn, BTN_CIRCLE) then
  begin
    gWheelSel := -1;
    gWheel := False;
  end;
  if gWheelSel <> gWheelLastSel then
  begin
    if gWheelSel >= 0 then gSoundPlayer.Play(sfxnButtonClick, 0.3);
    gWheelLastSel := gWheelSel;
  end;
  Result := True;
end;

procedure DrawWheel;
var
  gui: TKMGUIGameBuild;
  I, n, idx, x, y, cx, cy, s: Integer;
  r, a: Single;
  b: TKMButtonFlat;
  name: UnicodeString;

  procedure Slot(aIndex, aX, aY: Integer);
  var
    bt: TKMButtonFlat;
    sz: Integer;
  begin
    bt := gui.VitaButton(aIndex);
    sz := IfThen(aIndex = gWheelSel, 52, 42);
    TKMRenderUI.WriteShape(aX - sz div 2, aY - sz div 2, sz, sz, $E0283038, $FF000000);
    TKMRenderUI.WritePicture(aX - 17, aY - 17, 34, 34, [], rxGui, bt.TexID);
    if aIndex = gWheelSel then
      TKMRenderUI.WriteOutline(aX - sz div 2 - 2, aY - sz div 2 - 2, sz + 4, sz + 4, 3, $FF40C8FF);
  end;

begin
  gui := BuildGui;
  if gui = nil then Exit;
  cx := gVirtW div 2;
  cy := gVirtH div 2;
  r := Min(gVirtW, gVirtH) * 0.38;
  TKMRenderUI.WriteShape(0, 0, gVirtW, gVirtH, $70000000);
  TKMRenderUI.WriteCircle(cx, cy, 70, $C0101418);
  n := Length(gWheelItems);
  for I := 0 to n - 1 do
  begin
    a := I / n * 2 * Pi;
    x := cx + Round(r * Sin(a));
    y := cy - Round(r * Cos(a));
    Slot(gWheelItems[I], x, y);
  end;
  // Tools on the D-pad cross
  s := 44;
  Slot(0, cx, cy - s);
  Slot(1, cx - s, cy);
  Slot(2, cx + s, cy);
  Slot(3, cx, cy + s);
  // Name of the pick, above the wheel
  if gWheelSel >= 0 then
  begin
    b := gui.VitaButton(gWheelSel);
    name := b.Hint;
    idx := Pos('[', name);
    if idx > 0 then name := Trim(Copy(name, 1, idx - 1));
    TKMRenderUI.WriteText(cx - 300, cy - Round(r) - 62, 600, name, fntOutline, taCenter, $FFFFFFFF);
  end;
end;

// Circle: cancel / back. In game: leaves build mode first (right click), then closes open
// panels one by one (the engine's Esc), never opens anything.
procedure CircleBack;
begin
  if (gCursor <> nil) and (gCursor.Mode <> cmNone) and (GameViewport <> nil) then
  begin
    SendMouse(TOUCH_DOWN, MOUSE_RIGHT, gCursorX, gCursorY);
    SendMouse(TOUCH_UP, MOUSE_RIGHT, gCursorX, gCursorY);
  end
  else
    kam_back;
end;

// In game:
//   left stick = scroll the map, L held + left stick up/down = zoom (pinch and rear pinch work too),
//   right stick = world cursor, Cross = select / build, R = order (hold + right stick = facing),
//   Circle = cancel / back, D-pad = focus on the side panel, Square = build menu,
//   Triangle = last alert, Start = game menu, Select = pause.
// While an order is held the view stays put, so the direction arrow stays on its target.
procedure HandleButtons(const aIn: TVrInput; aDt: Single);
var
  vp: TKMViewport;
  dx, dy: Single;
  pos: TKMPointF;
  ordering: Boolean;
begin
  vp := GameViewport;
  // R decides at press time what it is: placing (build mode) or an order
  if Pressed(aIn, ORDER_BTNS) then
    gRBuild := (vp <> nil) and (gCursor <> nil) and (gCursor.Mode <> cmNone);
  ordering := (vp <> nil) and (aIn.Buttons and ORDER_BTNS <> 0) and not gRBuild;
  if (vp <> nil) and (kam_text_input_active = 0) and not ordering then
  begin
    dx := Axis(aIn.LX);
    dy := Axis(aIn.LY);
    if aIn.Buttons and (BTN_LTRIGGER or BTN_L1) <> 0 then
    begin
      // Zoom: push up = closer
      if dy <> 0 then
        vp.Zoom := vp.Zoom * Power(ZOOM_STEP, -dy * Abs(dy) * 2 * aDt * 30);
    end
    else
    if (dx <> 0) or (dy <> 0) then
    begin
      // SCROLL_SPEED screen pixels per frame at 30 fps at full tilt, whatever the zoom
      pos := vp.Position;
      pos.X := pos.X + dx * Abs(dx) * SCROLL_SPEED * aDt * 30 / (CELL_SIZE_PX * vp.Zoom);
      pos.Y := pos.Y + dy * Abs(dy) * SCROLL_SPEED * aDt * 30 / (CELL_SIZE_PX * vp.Zoom);
      vp.Position := pos;
    end;
  end;

  // The build wheel owns the right stick, the D-pad and Circle while it is open
  if (vp <> nil) and HandleWheel(aIn) then
    Exit;

  // In game the world cursor leaves focus mode the moment the right stick moves; in menus the
  // right stick is a free cursor for anything the focus can't reach
  HandleFocus(aIn, vp = nil);
  HandleCursor(aIn, vp = nil, aDt);
  HandleRearPad(aIn, vp);
  UpdateSidebar(aIn, aDt);
  // kam_mouse clears this each call, so set it after the cursor update: no edge scrolling
  // while an order is held, or while the focus (not the cursor) drives the mouse
  if ordering or (gMode = imFocus) then
    IGNORE_MOUSE_SCROLLING := True;

  if kam_text_input_active <> 0 then
  begin
    if Pressed(aIn, BTN_CIRCLE) or Pressed(aIn, BTN_START) then kam_back;
    Exit;
  end;
  if Pressed(aIn, BTN_CIRCLE) then
    CircleBack;
  if vp = nil then
  begin
    if Pressed(aIn, BTN_START) or Pressed(aIn, BTN_SQUARE) then kam_back;
  end
  else
  if gResKeys <> nil then
  begin
    // Start: tap = side panel on / off, hold half a second = game menu
    if Pressed(aIn, BTN_START) then
    begin
      gStartDown := vr_time_us;
      gStartHeld := False;
    end;
    if (aIn.Buttons and BTN_START <> 0) and not gStartHeld and (vr_time_us - gStartDown > 500000) then
    begin
      gStartHeld := True;
      ShowSidebarNow;
      PressKey(gResKeys[kfMenuMenu]);
    end;
    if (aIn.Buttons and BTN_START = 0) and (gPrev.Buttons and BTN_START <> 0) and not gStartHeld then
    begin
      gSidebarPinned := not gSidebarPinned;
      if not gSidebarPinned and (gMode = imFocus) then
      begin
        gMode := imStick;
        SendMouse(TOUCH_MOVE, MOUSE_LEFT, gCursorX, gCursorY);
      end;
    end;
    if Pressed(aIn, BTN_SQUARE) then
    begin
      // Build menu, focus on its first button (the road)
      ShowSidebarNow;
      PressKey(gResKeys[kfMenuBuild]);
      gMode := imStick;
      gFocusL := 20; gFocusT := 330; gFocusW := 1; gFocusH := 1;
      gFocusX := 20; gFocusY := 330;
      NavigateFocus(0, 0);
    end;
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

// Focus ring: KaM gold, slides to the new control in ~80 ms, breathes slowly
procedure DrawFocusRing(aDt: Single);
var
  k, pulse: Single;
  a: Cardinal;
begin
  k := EnsureRange(aDt * 14, 0, 1);
  if gRingW = 0 then k := 1;
  gRingL := gRingL + (gFocusL - gRingL) * k;
  gRingT := gRingT + (gFocusT - gRingT) * k;
  gRingW := gRingW + (gFocusW - gRingW) * k;
  gRingH := gRingH + (gFocusH - gRingH) * k;
  pulse := 0.75 + 0.25 * Sin(vr_time_us / 1000000 * 2 * Pi * 0.8);
  a := Round(255 * pulse);
  TKMRenderUI.WriteShape(Round(gRingL) - 3, Round(gRingT) - 3, Round(gRingW) + 6, Round(gRingH) + 6, $18FFFFFF);
  TKMRenderUI.WriteOutline(Round(gRingL) - 4, Round(gRingT) - 4, Round(gRingW) + 8, Round(gRingH) + 8, 3,
                           (a shl 24) or $40C8FF);
  TKMRenderUI.WriteOutline(Round(gRingL) - 5, Round(gRingT) - 5, Round(gRingW) + 10, Round(gRingH) + 10, 1, $C0000000);
end;

// PlayStation face button glyph, centred at X, Y
procedure DrawGlyph(aKind: Char; X, Y: Integer);
const
  R = 11;
  COL_CROSS = $FFE8A47C; COL_CIRCLE = $FF6464EC; COL_SQUARE = $FFD48ADC; COL_TRIANGLE = $FFA8D060;
var
  s: UnicodeString;
begin
  case aKind of
    'x', 'o', 's', 't':
      begin
        TKMRenderUI.WriteCircle(X, Y, R, $F0181818);
        case aKind of
          'x': begin
                 TKMRenderUI.WriteLine(X - 5, Y - 5, X + 5, Y + 5, COL_CROSS, $FFFF, 2);
                 TKMRenderUI.WriteLine(X - 5, Y + 5, X + 5, Y - 5, COL_CROSS, $FFFF, 2);
               end;
          'o': begin
                 TKMRenderUI.WriteCircle(X, Y, 6, COL_CIRCLE);
                 TKMRenderUI.WriteCircle(X, Y, 4, $F0181818);
               end;
          's': TKMRenderUI.WriteOutline(X - 5, Y - 5, 10, 10, 2, COL_SQUARE);
          't': begin
                 TKMRenderUI.WriteLine(X, Y - 6, X + 6, Y + 4, COL_TRIANGLE, $FFFF, 2);
                 TKMRenderUI.WriteLine(X + 6, Y + 4, X - 6, Y + 4, COL_TRIANGLE, $FFFF, 2);
                 TKMRenderUI.WriteLine(X - 6, Y + 4, X, Y - 6, COL_TRIANGLE, $FFFF, 2);
               end;
        end;
      end;
  else
    // Shoulder / Start / Select: a dark pill with the letter
    case aKind of
      'L': s := 'L';
      'R': s := 'R';
      'S': s := 'START';
      'E': s := 'SELECT';
    end;
    TKMRenderUI.WriteShape(X - 14, Y - 9, 28, 18, $F0181818, $FF808080);
    TKMRenderUI.WriteText(X - 14, Y - 7, 28, s, fntMini, taCenter, $FFFFFFFF);
  end;
end;

function Tr(const aEn, aTr: UnicodeString): UnicodeString;
begin
  Result := aEn;
  if (gGameSettings <> nil) and (gGameSettings.Locale = 'tur') then
    Result := aTr;
end;

// Button bar at the bottom right: the live actions of this screen, with PlayStation glyphs
procedure DrawButtonBar(aInGame: Boolean);
type
  THint = record G: Char; T: UnicodeString; end;
var
  hints: array [0..5] of THint;
  N, I, x, y, w, total: Integer;

  procedure Add(aG: Char; const aText: UnicodeString);
  begin
    hints[N].G := aG;
    hints[N].T := aText;
    Inc(N);
  end;

begin
  if (gRes = nil) or (gRes.Fonts = nil) then Exit;
  N := 0;
  if not aInGame then
  begin
    Add('x', Tr('Select', 'Se'#$E7));
    Add('o', Tr('Back', 'Geri'));
    if (gMode = imFocus) and (gFocus is TKMSearchableList) then
      Add('L', Tr('Page', 'Sayfa'));
  end
  else
  begin
    if gMode = imFocus then
    begin
      Add('x', Tr('Press', 'Bas'));
      Add('o', Tr('Close', 'Kapat'));
    end
    else
    begin
      Add('x', Tr('Select', 'Se'#$E7));
      Add('R', Tr('Order', 'Emir'));
      Add('o', Tr('Cancel', #$130'ptal'));
      Add('L', Tr('Hold: Build', 'Bas'#$131'l'#$131': '#$130'n'#$15F'a'));
      Add('t', Tr('Alert', 'Uyar'#$131));
      Add('S', Tr('Panel', 'Panel'));
    end;
  end;
  // Measure, then draw right-aligned
  total := 12;
  for I := 0 to N - 1 do
    Inc(total, 30 + gRes.Fonts[fntGrey].GetTextSize(hints[I].T).X + 16);
  y := gVirtH - 18;
  x := gVirtW - total;
  TKMRenderUI.WriteShape(x - 4, y - 15, total + 8, 30, $B0000000, $60C8FFFF);
  Inc(x, 12);
  for I := 0 to N - 1 do
  begin
    DrawGlyph(hints[I].G, x + 11, y);
    w := gRes.Fonts[fntGrey].GetTextSize(hints[I].T).X;
    TKMRenderUI.WriteText(x + 28, y - 8, w + 4, hints[I].T, fntGrey, taLeft, $FFFFFFFF);
    Inc(x, 30 + w + 16);
  end;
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
  budget := 1000000 / gCap; // the frame rate in force (lower when idle)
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
  // Running late: up at once on a clearly late frame, or after two late ones in a row
  // (a single 28-35 ms spike every few seconds kept the CPU at 444 MHz 90 % of the time)
  if aBusy > 0.9 * budget then Inc(gGovLate) else gGovLate := 0;
  if ((aBusy > 1.3 * budget) or (gGovLate >= 2)) and (gClockLevel < gMaxLevel) then
  begin
    gGovLate := 0;
    SetClockLevel(gClockLevel + 1);
    Exit;
  end;
  gGovSum := gGovSum + aBusy;
  if aBusy > gGovMax then gGovMax := aBusy;
  Inc(gGovN);
  if gGovN < gFpsCap then Exit; // judge once per second
  avg := gGovSum / gGovN;
  // Down only if the slower clock still leaves plenty of room, two seconds in a row
  // Down when the average fits well at the slower clock; the worst frame may go a little over
  // (one late frame now and then is invisible, the battery saving is not)
  if (gClockLevel > 0) and (avg * SLOWER[gClockLevel] < 0.72 * budget)
  and (gGovMax * SLOWER[gClockLevel] < 1.25 * budget) then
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
  // A map starts with the world cursor in the middle and the controls shown for a while;
  // menus start in focus mode (the first control is picked on the next frame)
  if ig then
  begin
    gMode := imStick;
    gCursorX := w / 2;
    gCursorY := h / 2;
    gHintUntil := vr_time_us + 12000000;
    // A map starts with the full-screen view; Start brings the side panel
    gSlide := 224;
    gSlideDirty := True;
    gSidebarPinned := False;
  end
  else
    gMode := imFocus;
  gFocus := nil;
  gRingW := 0;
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
  t0, t1, t2, tStart, tEngine, tSwap, tSlowest, tPrev: Int64;
  dt: Single;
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
  tPrev := tStart;
  tEngine := 0;
  tSwap := 0;
  tSlowest := 0;
  while not gQuit do
  begin
    t0 := vr_time_us;
    dt := EnsureRange((t0 - tPrev) / 1000000, 0.005, 0.1);
    tPrev := t0;
    vr_input_poll(input);
    ApplyTapScript(frames, input);
    HandleTouch(input);
    HandleButtons(input, dt);
    if (input.Buttons <> 0) or (input.Touches > 0) or (input.BackTouches > 0)
    or (Axis(input.LX) <> 0) or (Axis(input.LY) <> 0) or (Axis(input.RX) <> 0) or (Axis(input.RY) <> 0) then
      idle := 0
    else
      Inc(idle);
    gPrev := input;
    kam_frame;
    // Overlays: focus ring, button bar, stick cursor (only the one of the style in use)
    if (gMode = imFocus) and (gFocus <> nil) then
      DrawFocusRing(dt);
    if (not gInGame and (Length(NavTargets) > 0)) or (gInGame and ((gMode = imFocus) or (vr_time_us < gHintUntil))) then
      DrawButtonBar(gInGame);
    if gWheel then
      DrawWheel
    else
    if gMode = imStick then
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
      cap := Min(cap, 15)
    else
    // Watching the map without touching anything: 20 fps is plenty for KaM's animations
    // (the original ran slower), and it is a third less work for the CPU and GPU
    if gInGame and (idle > 2 * gFpsCap) then
      cap := Min(cap, 20);
    gCap := cap;
    // The sleep ends early on any input, so the first press after an idle spell is answered at once
    if cap < 60 then
      vr_sleep_input_us(1000000 div cap - (vr_time_us - t0) - 1000);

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
    if gShots and (frames mod 60 = 0) and (MenuControls <> nil) and (MenuControls.CtrlOver <> nil) then
      LogLine(Format('[dbg] over %s at %d,%d; focus %d,%d mode %d', [MenuControls.CtrlOver.ClassName,
        MenuControls.CtrlOver.AbsLeft, MenuControls.CtrlOver.AbsTop, gFocusL, gFocusT, Ord(gMode)]));
  end;
  kam_shutdown;
  LogLine('[kam] quit');
end;

end.
