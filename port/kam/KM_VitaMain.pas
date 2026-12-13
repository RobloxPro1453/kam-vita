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
  Classes, SysUtils, StrUtils, vitart, KM_Defaults, KM_Points, KM_AndroidExports,
  KM_GameApp, KM_InterfaceGame, KM_Viewport, KM_ResKeys, KM_ResTypes;

const
  // Menus: virtual screen 720 px high (menus need at least 1024x720), same aspect as the 960x544 display.
  // In game: the sidebar needs 576 px (SIDEBAR_REQUIRED_HEIGHT), so 1016x576 is the smallest size where
  // it fits; that is almost 1:1 on the 960x544 display (sharp text, less GPU fill than 1270x720).
  VIRT_W = 1270;
  VIRT_H = 720;
  GAME_W = 1016;
  GAME_H = 576;
  CONFIG_FILE = 'vita.cfg';
  DATA_DIR = 'ux0:data/kamremake/';

type
  TVrInput = record
    Touches: LongInt;
    X0, Y0, X1, Y1: Single;
    Buttons: LongWord;
    LX, LY, RX, RY: LongInt;
  end;

function vr_gl_init(aW, aH: LongInt): LongInt; cdecl; external name 'vr_gl_init';
procedure vr_gl_swap; cdecl; external name 'vr_gl_swap';
procedure vr_input_poll(out aIn: TVrInput); cdecl; external name 'vr_input_poll';
function vr_mem_used: PtrUInt; cdecl; external name 'vr_mem_used';
function vr_heap_used: PtrUInt; cdecl; external name 'vr_heap_used';
procedure vr_gl_mem_report; cdecl; external name 'vr_gl_mem_report';
procedure vr_gl_screenshot(aPath: PAnsiChar); cdecl; external name 'vr_gl_screenshot';
procedure vr_gl_set_virtual(aW, aH: LongInt); cdecl; external name 'vr_gl_set_virtual';
procedure vr_draw_cursor(aX, aY: Single); cdecl; external name 'vr_draw_cursor';
function vr_time_us: Int64; cdecl; external name 'vr_time_us';
procedure vr_set_clocks(aCpu, aGpu: LongInt); cdecl; external name 'vr_set_clocks';
procedure vr_sleep_us(aUs: LongInt); cdecl; external name 'vr_sleep_us';

const
  // SCE_CTRL_* bits (psp2common/ctrl.h)
  BTN_SELECT = $0001; BTN_START = $0008;
  BTN_UP = $0010; BTN_RIGHT = $0020; BTN_DOWN = $0040; BTN_LEFT = $0080;
  BTN_LTRIGGER = $0100; BTN_RTRIGGER = $0200; BTN_L1 = $0400; BTN_R1 = $0800;
  BTN_TRIANGLE = $1000; BTN_CIRCLE = $2000; BTN_CROSS = $4000; BTN_SQUARE = $8000;
  STICK_DEAD = 32;       // analog stick dead zone (center is 128)
  SCROLL_SPEED = 10;     // map scroll, virtual pixels per frame at full stick
  ZOOM_STEP = 1.02;      // zoom factor per frame while L/R is held
  CURSOR_SPEED = 16;     // cursor, virtual pixels per frame at full right stick
  MOUSE_LEFT = 0; MOUSE_RIGHT = 1;

var
  gQuit: Boolean;
  gShots: Boolean;
  gPrev: TVrInput;
  gVirtW: Integer = VIRT_W;
  gVirtH: Integer = VIRT_H;
  gInGame: Boolean;

  // Right stick cursor
  gCursorX, gCursorY: Single;
  gCursorShown: Boolean;

  // ux0:data/kamremake/vita.cfg
  gFpsCap: Integer;     // frame rate limit (30 saves battery, 60 = smoothest)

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

// Right stick moves a mouse cursor (hover works: house / road placement previews follow it),
// Cross = left button, Circle = right button. Touching the screen hides it.
procedure HandleCursor(const aIn: TVrInput);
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

  ax := Axis(aIn.RX);
  ay := Axis(aIn.RY);
  if (ax <> 0) or (ay <> 0) then
  begin
    // Squared response: slow and precise near the center, fast at full tilt
    gCursorX := gCursorX + Abs(ax) * ax * CURSOR_SPEED;
    gCursorY := gCursorY + Abs(ay) * ay * CURSOR_SPEED;
    if gCursorX < 0 then gCursorX := 0;
    if gCursorY < 0 then gCursorY := 0;
    if gCursorX > gVirtW - 1 then gCursorX := gVirtW - 1;
    if gCursorY > gVirtH - 1 then gCursorY := gVirtH - 1;
    gCursorShown := True;
    // Also enables edge scrolling: pushing the cursor against the screen border scrolls the map
    kam_mouse(TOUCH_MOVE, MOUSE_LEFT, Round(gCursorX), Round(gCursorY));
  end;

  MouseButton(aIn, BTN_CROSS, MOUSE_LEFT);
  MouseButton(aIn, BTN_CIRCLE, MOUSE_RIGHT);
end;

// Physical buttons: left stick / D-pad scroll the map, L/R zoom, right stick + Cross / Circle = mouse,
// Start / Square = Escape (menu, back), Triangle = go to the last alert, Select = pause
procedure HandleButtons(const aIn: TVrInput);
var
  vp: TKMViewport;
  dx, dy: Single;
  pos: TKMPointF;
begin
  vp := GameViewport;
  if (vp <> nil) and (kam_text_input_active = 0) then
  begin
    dx := Axis(aIn.LX);
    dy := Axis(aIn.LY);
    if aIn.Buttons and BTN_LEFT <> 0 then dx := -1;
    if aIn.Buttons and BTN_RIGHT <> 0 then dx := 1;
    if aIn.Buttons and BTN_UP <> 0 then dy := -1;
    if aIn.Buttons and BTN_DOWN <> 0 then dy := 1;
    if (dx <> 0) or (dy <> 0) then
    begin
      // SCROLL_SPEED screen pixels per frame at full tilt, whatever the zoom
      pos := vp.Position;
      pos.X := pos.X + dx * SCROLL_SPEED / (CELL_SIZE_PX * vp.Zoom);
      pos.Y := pos.Y + dy * SCROLL_SPEED / (CELL_SIZE_PX * vp.Zoom);
      vp.Position := pos;
    end;

    if aIn.Buttons and (BTN_LTRIGGER or BTN_L1) <> 0 then vp.Zoom := vp.Zoom / ZOOM_STEP;
    if aIn.Buttons and (BTN_RTRIGGER or BTN_R1) <> 0 then vp.Zoom := vp.Zoom * ZOOM_STEP;
  end;

  HandleCursor(aIn);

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

// Menus render at 1270x720 scaled down, the game map at the native 960x544 (like the Android host,
// which uses a smaller minimum size in game)
procedure UpdateScreenMode;
var
  ig: Boolean;
  w, h: Integer;
begin
  ig := kam_in_game <> 0;
  if ig = gInGame then Exit;
  gInGame := ig;
  if ig then begin w := GAME_W; h := GAME_H; end
        else begin w := VIRT_W; h := VIRT_H; end;
  gCursorX := gCursorX * w / gVirtW;
  gCursorY := gCursorY * h / gVirtH;
  gVirtW := w;
  gVirtH := h;
  vr_gl_set_virtual(w, h);
  kam_resize(w, h);
  LogLine(Format('[kam] screen %dx%d', [w, h]));
end;

// Reads (or creates with defaults) ux0:data/kamremake/vita.cfg and applies clocks and frame cap
procedure LoadConfig;
var
  sl: TStringList;
  cpu, gpu: Integer;
begin
  sl := TStringList.Create;
  try
    if FileExists(DATA_DIR + CONFIG_FILE) then
      sl.LoadFromFile(DATA_DIR + CONFIG_FILE)
    else
    begin
      sl.Add('# KaM Remake Vita settings (edit with VitaShell, restart the game)');
      sl.Add('# fps: 30 = saves battery, 60 = smoothest');
      sl.Add('fps=30');
      sl.Add('# cpu: 333 or 444 MHz, gpu: 166 or 222 MHz (higher = faster, drains the battery)');
      sl.Add('cpu=333');
      sl.Add('gpu=166');
      try
        sl.SaveToFile(DATA_DIR + CONFIG_FILE);
      except
      end;
    end;
    gFpsCap := StrToIntDef(sl.Values['fps'], 30);
    if gFpsCap < 20 then gFpsCap := 20;
    if gFpsCap > 60 then gFpsCap := 60;
    cpu := StrToIntDef(sl.Values['cpu'], 333);
    gpu := StrToIntDef(sl.Values['gpu'], 166);
    if cpu >= 444 then cpu := 444 else cpu := 333;
    if gpu >= 222 then gpu := 222 else gpu := 166;
  finally
    sl.Free;
  end;
  vr_set_clocks(cpu, gpu);
  LogLine(Format('[kam] config: fps %d, cpu %d, gpu %d', [gFpsCap, cpu, gpu]));
end;

procedure VitaMainRun;
var
  input: TVrInput;
  frames: Cardinal;
  t0, t1, t2, tStart, tEngine, tSwap, tSlowest: Int64;
begin
  LogLine('[kam] all units initialized, revision ' + GAME_REVISION);
  if vr_gl_init(VIRT_W, VIRT_H) = 0 then
  begin
    LogLine('[kam] vitaGL init failed');
    Exit;
  end;
  LogLine('[kam] vitaGL ready');
  LoadConfig;

  kam_set_callbacks(@CALLBACKS);
  if kam_init(DATA_DIR, VIRT_W, VIRT_H) = 0 then
  begin
    LogLine('[kam] kam_init failed');
    Exit;
  end;
  LogLine('[kam] engine started');

  gShots := FileExists(DATA_DIR + 'dbg_shots.txt');
  LoadTapScript;
  FillChar(gPrev, SizeOf(gPrev), 0);
  gPrev.LX := 128; gPrev.LY := 128; gPrev.RX := 128; gPrev.RY := 128;
  frames := 0;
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
    gPrev := input;
    kam_frame;
    if gCursorShown then
      vr_draw_cursor(gCursorX, gCursorY);
    // Debug: screenshots of the first seconds (ux0:data/kamremake/shot_N.bmp) when dbg_shots.txt exists
    if gShots and ((frames = 120) or (frames = 600)) then
      vr_gl_screenshot(PAnsiChar(AnsiString(DATA_DIR + 'shot_' + IntToStr(frames) + '.bmp')));
    t1 := vr_time_us;
    vr_gl_swap;
    t2 := vr_time_us;
    UpdateScreenMode;
    // Frame cap: sleep the rest of the frame (below 60 fps vsync alone would not idle the CPU)
    if gFpsCap < 60 then
      vr_sleep_us(1000000 div gFpsCap - (vr_time_us - t0) - 1000);

    Inc(tEngine, t1 - t0);
    Inc(tSwap, t2 - t1);
    if t2 - t0 > tSlowest then tSlowest := t2 - t0;
    Inc(frames);
    if frames mod 120 = 0 then
    begin
      // Performance: fps; engine = input + game update + draw calls (CPU), swap = waiting for GPU / vsync
      LogLine(Format('[kam] frame %d, %.1f fps, engine %.1f ms, swap %.1f ms, slowest %.1f ms, heap %d MB pascal, %d MB total%s',
        [frames, 120 * 1000000 / (t2 - tStart), tEngine / 120000, tSwap / 120000, tSlowest / 1000,
         vr_mem_used shr 20, vr_heap_used shr 20, IfThen(gInGame, ', in game', '')]));
      tStart := t2;
      tEngine := 0;
      tSwap := 0;
      tSlowest := 0;
    end;
    if frames mod 1200 = 0 then
      vr_gl_mem_report;
  end;
  kam_shutdown;
  LogLine('[kam] quit');
end;

end.
