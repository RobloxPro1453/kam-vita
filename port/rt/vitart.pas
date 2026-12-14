{ KaM Remake Vita - core runtime for FPC's arm-embedded RTL.

  The embedded RTL has no heap, no threads and an ASCII-only string manager.
  This unit installs:
  - a memory manager on top of newlib malloc
  - a pthread based thread manager with real threads and threadvars
    (same design as FPC's rtl/unix/cthreads.pp)
  - a UTF-8 Unicode string manager
  - console output to sceClibPrintf and ux0:data/kamremake/kam.log

  It must be the first unit in the program's uses clause. It uses heapmgr
  itself so heapmgr's initialization runs first and doesn't replace ours.

  SPDX-License-Identifier: AGPL-3.0-or-later }
unit vitart;

{$mode objfpc}
{$H+}

interface

uses
  heapmgr, consoleio;

const
  VITA_DATA_DIR = 'ux0:data/kamremake';

procedure LogLine(const s: RawByteString);

implementation

{ ---------------------------------------------------------- C side ---- }

procedure vr_log_open(path: PChar); cdecl; external name 'vr_log_open';
procedure vr_log_write(buf: PChar; len: LongInt); cdecl; external name 'vr_log_write';
function  vr_mkdir(p: PChar): LongInt; cdecl; external name 'vr_mkdir';

function  vr_mem_get(size: PtrUInt): Pointer; cdecl; external name 'vr_mem_get';
procedure vr_mem_free(p: Pointer); cdecl; external name 'vr_mem_free';
function  vr_mem_realloc(p: Pointer; size: PtrUInt): Pointer; cdecl; external name 'vr_mem_realloc';
function  vr_mem_size(p: Pointer): PtrUInt; cdecl; external name 'vr_mem_size';

type
  TVrThreadFn = function(arg: Pointer): Pointer; cdecl;

function  vr_thread_create(fn: TVrThreadFn; arg: Pointer; stack: LongWord; out id: PtrUInt): LongInt; cdecl; external name 'vr_thread_create';
function  vr_thread_join(id: PtrUInt; ret: PPointer): LongInt; cdecl; external name 'vr_thread_join';
procedure vr_thread_detach(id: PtrUInt); cdecl; external name 'vr_thread_detach';
procedure vr_thread_exit(ret: Pointer); cdecl; external name 'vr_thread_exit';
function  vr_thread_self: PtrUInt; cdecl; external name 'vr_thread_self';
procedure vr_thread_yield; cdecl; external name 'vr_thread_yield';
function  vr_tls_create(dtor: Pointer): PtrUInt; cdecl; external name 'vr_tls_create';
function  vr_tls_get(key: PtrUInt): Pointer; cdecl; external name 'vr_tls_get';
procedure vr_tls_set(key: PtrUInt; v: Pointer); cdecl; external name 'vr_tls_set';

function  vr_mutex_new: Pointer; cdecl; external name 'vr_mutex_new';
procedure vr_mutex_free(m: Pointer); cdecl; external name 'vr_mutex_free';
procedure vr_mutex_lock(m: Pointer); cdecl; external name 'vr_mutex_lock';
function  vr_mutex_trylock(m: Pointer): LongInt; cdecl; external name 'vr_mutex_trylock';
procedure vr_mutex_unlock(m: Pointer); cdecl; external name 'vr_mutex_unlock';

function  vr_event_new(manual, initial: LongInt): Pointer; cdecl; external name 'vr_event_new';
procedure vr_event_free(e: Pointer); cdecl; external name 'vr_event_free';
procedure vr_event_set(e: Pointer); cdecl; external name 'vr_event_set';
procedure vr_event_reset(e: Pointer); cdecl; external name 'vr_event_reset';
function  vr_event_wait(e: Pointer; timeout_ms: LongInt): LongInt; cdecl; external name 'vr_event_wait';

{ ------------------------------------------------------------ heap ---- }

function VGetMem(Size: PtrUInt): Pointer;
begin
  Result := vr_mem_get(Size);
  if (Result = nil) and (Size > 0) then
    RunError(203); // out of memory: becomes EOutOfMemory instead of a crash on a nil pointer
end;

function VFreeMem(p: Pointer): PtrUInt;
begin
  Result := vr_mem_size(p);
  vr_mem_free(p);
end;

function VFreeMemSize(p: Pointer; Size: PtrUInt): PtrUInt;
begin
  Result := VFreeMem(p);
end;

function VAllocMem(Size: PtrUInt): Pointer;
begin
  Result := VGetMem(Size);
  if Result <> nil then
    FillChar(Result^, Size, 0);
end;

function VReAllocMem(var p: Pointer; Size: PtrUInt): Pointer;
begin
  if Size = 0 then
  begin
    vr_mem_free(p);
    p := nil;
  end
  else
  begin
    Result := vr_mem_realloc(p, Size);
    if Result = nil then
      RunError(203); // p stays valid
    p := Result;
  end;
  Result := p;
end;

function VMemSize(p: Pointer): PtrUInt;
begin
  Result := vr_mem_size(p);
end;

procedure VNoop;
begin
end;

procedure InstallMemoryManager;
var
  mm: TMemoryManager;
begin
  GetMemoryManager(mm);   { keep heapmgr's status functions }
  mm.NeedLock := False;
  mm.Getmem := @VGetMem;
  mm.Freemem := @VFreeMem;
  mm.FreememSize := @VFreeMemSize;
  mm.AllocMem := @VAllocMem;
  mm.ReAllocMem := @VReAllocMem;
  mm.MemSize := @VMemSize;
  mm.InitThread := @VNoop;
  mm.DoneThread := @VNoop;
  mm.RelocateHeap := @VNoop;
  SetMemoryManager(mm);
end;

{ --------------------------------------------------------- threads ---- }

const
  ThreadVarBlockSize: DWord = 0;

var
  TlsKey: PtrUInt = 0;
  TlsReady: LongBool = False;

procedure VInitThreadVar(var offset: DWord; size: DWord);
begin
  ThreadVarBlockSize := Align(ThreadVarBlockSize, 8);
  offset := ThreadVarBlockSize;
  Inc(ThreadVarBlockSize, size);
end;

{ Thread variable blocks come from C malloc, not the Pascal heap: the heap
  and exception code use threadvars themselves. }
procedure VAllocateThreadVars;
var
  block: Pointer;
begin
  block := vr_mem_get(ThreadVarBlockSize);
  FillChar(block^, ThreadVarBlockSize, 0);
  vr_tls_set(TlsKey, block);
end;

function VRelocateThreadVar(offset: DWord): Pointer;
var
  p: Pointer;
begin
  p := vr_tls_get(TlsKey);
  if p = nil then
  begin
    { a thread we did not create (e.g. an SDL/OpenAL C thread calling back) }
    VAllocateThreadVars;
    InitThread(1000000000);
    p := vr_tls_get(TlsKey);
  end;
  Result := p + offset;
end;

procedure VReleaseThreadVars;
begin
  vr_mem_free(vr_tls_get(TlsKey));
  vr_tls_set(TlsKey, nil);
end;

procedure InitTls;
begin
  if InterLockedExchange(LongInt(TlsReady), Ord(True)) = 0 then
  begin
    TlsKey := vr_tls_create(nil);
    InitThreadVars(@VRelocateThreadVar);
  end;
end;

type
  PThreadInfo = ^TThreadInfo;
  TThreadInfo = record
    f: TThreadFunc;
    p: Pointer;
    stklen: PtrUInt;
  end;

procedure OpenStdIO; forward;

function ThreadMain(param: Pointer): Pointer; cdecl;
var
  ti: TThreadInfo;
begin
  VAllocateThreadVars;
  ti := PThreadInfo(param)^;
  Dispose(PThreadInfo(param));
  InitThread(ti.stklen);
  OpenStdIO;
  Result := Pointer(ti.f(ti.p));
  DoneThread;
end;

function VBeginThread(sa: Pointer; stacksize: PtrUInt; ThreadFunction: TThreadFunc;
  p: Pointer; creationFlags: DWord; var ThreadId: TThreadID): TThreadID;
var
  ti: PThreadInfo;
  id: PtrUInt;
begin
  if not TlsReady then
    InitTls;
  if not IsMultiThread then
  begin
    LazyInitThreading;
    IsMultiThread := True;
  end;
  New(ti);
  ti^.f := ThreadFunction;
  ti^.p := p;
  ti^.stklen := stacksize;
  if vr_thread_create(@ThreadMain, ti, stacksize, id) <> 0 then
  begin
    Dispose(ti);
    ThreadId := TThreadID(0);
  end
  else
    ThreadId := TThreadID(id);
  Result := ThreadId;
end;

procedure VEndThread(ExitCode: DWord);
begin
  DoneThread;
  vr_thread_detach(vr_thread_self);
  vr_thread_exit(Pointer(PtrInt(ExitCode)));
end;

function VThreadUnsupported(threadHandle: TThreadID): DWord;
begin
  Result := DWord(-1);
end;

function VCloseThread(threadHandle: TThreadID): DWord;
begin
  Result := 0;
end;

procedure VThreadSwitch;
begin
  vr_thread_yield;
end;

function VWaitForThreadTerminate(threadHandle: TThreadID; TimeoutMs: LongInt): DWord;
var
  ret: Pointer;
begin
  ret := nil;
  vr_thread_join(PtrUInt(threadHandle), @ret);
  Result := DWord(PtrUInt(ret));
end;

function VThreadSetPriority(threadHandle: TThreadID; Prio: LongInt): Boolean;
begin
  Result := True;
end;

function VThreadGetPriority(threadHandle: TThreadID): LongInt;
begin
  Result := 0;
end;

function VGetCurrentThreadId: TThreadID;
begin
  Result := TThreadID(vr_thread_self);
end;

procedure VSetThreadDebugNameA(threadHandle: TThreadID; const ThreadName: AnsiString);
begin
end;

procedure VSetThreadDebugNameU(threadHandle: TThreadID; const ThreadName: UnicodeString);
begin
end;

{ TRTLCriticalSection is a fixed record; its first field holds our mutex. }
procedure VInitCriticalSection(var cs);
begin
  PPointer(@cs)^ := vr_mutex_new;
end;

procedure VDoneCriticalSection(var cs);
begin
  vr_mutex_free(PPointer(@cs)^);
  PPointer(@cs)^ := nil;
end;

procedure VEnterCriticalSection(var cs);
begin
  vr_mutex_lock(PPointer(@cs)^);
end;

function VTryEnterCriticalSection(var cs): LongInt;
begin
  Result := vr_mutex_trylock(PPointer(@cs)^);
end;

procedure VLeaveCriticalSection(var cs);
begin
  vr_mutex_unlock(PPointer(@cs)^);
end;

function VBasicEventCreate(EventAttributes: Pointer; AManualReset, InitialState: Boolean;
  const Name: AnsiString): PEventState;
begin
  Result := vr_event_new(Ord(AManualReset), Ord(InitialState));
end;

procedure VBasicEventDestroy(state: PEventState);
begin
  vr_event_free(state);
end;

procedure VBasicEventResetEvent(state: PEventState);
begin
  vr_event_reset(state);
end;

procedure VBasicEventSetEvent(state: PEventState);
begin
  vr_event_set(state);
end;

function VBasicEventWaitFor(timeout: Cardinal; state: PEventState; FUseComWait: Boolean): LongInt;
const
  wrSignaled = 0;
  wrTimeout = 1;
var
  ms: LongInt;
begin
  if timeout = $FFFFFFFF then
    ms := -1
  else
    ms := LongInt(timeout);
  if vr_event_wait(state, ms) <> 0 then
    Result := wrSignaled
  else
    Result := wrTimeout;
end;

function VRTLEventCreate: PRTLEvent;
begin
  Result := PRTLEvent(vr_event_new(0, 0));
end;

procedure VRTLEventDestroy(AEvent: PRTLEvent);
begin
  vr_event_free(AEvent);
end;

procedure VRTLEventSetEvent(AEvent: PRTLEvent);
begin
  vr_event_set(AEvent);
end;

procedure VRTLEventResetEvent(AEvent: PRTLEvent);
begin
  vr_event_reset(AEvent);
end;

procedure VRTLEventWaitFor(AEvent: PRTLEvent);
begin
  vr_event_wait(AEvent, -1);
end;

procedure VRTLEventWaitForTimeout(AEvent: PRTLEvent; timeout: LongInt);
begin
  vr_event_wait(AEvent, timeout);
end;

function VInitManager: Boolean;
begin
  Result := True;
end;

function VDoneManager: Boolean;
begin
  Result := True;
end;

procedure InstallThreadManager;
var
  tm: TThreadManager;
begin
  FillChar(tm, SizeOf(tm), 0);
  tm.InitManager := @VInitManager;
  tm.DoneManager := @VDoneManager;
  tm.BeginThread := @VBeginThread;
  tm.EndThread := @VEndThread;
  tm.SuspendThread := @VThreadUnsupported;
  tm.ResumeThread := @VThreadUnsupported;
  tm.KillThread := @VThreadUnsupported;
  tm.CloseThread := @VCloseThread;
  tm.ThreadSwitch := @VThreadSwitch;
  tm.WaitForThreadTerminate := @VWaitForThreadTerminate;
  tm.ThreadSetPriority := @VThreadSetPriority;
  tm.ThreadGetPriority := @VThreadGetPriority;
  tm.GetCurrentThreadId := @VGetCurrentThreadId;
  tm.SetThreadDebugNameA := @VSetThreadDebugNameA;
{$ifdef FPC_HAS_FEATURE_UNICODESTRINGS}
  tm.SetThreadDebugNameU := @VSetThreadDebugNameU;
{$endif}
  tm.InitCriticalSection := @VInitCriticalSection;
  tm.DoneCriticalSection := @VDoneCriticalSection;
  tm.EnterCriticalSection := @VEnterCriticalSection;
  tm.TryEnterCriticalSection := @VTryEnterCriticalSection;
  tm.LeaveCriticalSection := @VLeaveCriticalSection;
  tm.InitThreadVar := @VInitThreadVar;
  tm.RelocateThreadVar := @VRelocateThreadVar;
  tm.AllocateThreadVars := @VAllocateThreadVars;
  tm.ReleaseThreadVars := @VReleaseThreadVars;
  tm.BasicEventCreate := @VBasicEventCreate;
  tm.BasicEventDestroy := @VBasicEventDestroy;
  tm.BasicEventResetEvent := @VBasicEventResetEvent;
  tm.BasicEventSetEvent := @VBasicEventSetEvent;
  tm.BasiceventWaitFOr := @VBasicEventWaitFor;
  tm.RTLEventCreate := @VRTLEventCreate;
  tm.RTLEventDestroy := @VRTLEventDestroy;
  tm.RTLEventSetEvent := @VRTLEventSetEvent;
  tm.RTLEventResetEvent := @VRTLEventResetEvent;
  tm.RTLEventWaitFor := @VRTLEventWaitFor;
  tm.RTLEventWaitForTimeout := @VRTLEventWaitForTimeout;
  SetThreadManager(tm);
end;

{ ---------------------------------------------------------- strings ---- }
{ Everything is UTF-8. Single-byte code pages (Latin-1/1252) map byte to
  code point, which is what KaM's legacy 8-bit data needs. Case mapping is
  ASCII only for now. }

function IsSingleByteCP(cp: TSystemCodePage): Boolean; inline;
begin
  Result := (cp = 28591) or (cp = 1252) or (cp = CP_NONE);
end;

procedure VUnicode2AnsiMove(source: PUnicodeChar; var dest: RawByteString; cp: TSystemCodePage; len: SizeInt);
var
  i: SizeInt;
  n: SizeUInt;
begin
  if cp = CP_ACP then
    cp := DefaultSystemCodePage;
  if IsSingleByteCP(cp) then
  begin
    SetLength(dest, len);
    for i := 0 to len - 1 do
      if Ord(source[i]) < 256 then
        dest[i + 1] := AnsiChar(Ord(source[i]))
      else
        dest[i + 1] := '?';
  end
  else
  begin
    SetLength(dest, len * 3);
    n := UnicodeToUtf8(PChar(dest), len * 3 + 1, source, len);
    if n > 0 then
      SetLength(dest, n - 1)
    else
      dest := '';
  end;
  SetCodePage(dest, cp, False);
end;

procedure VAnsi2UnicodeMove(source: PChar; cp: TSystemCodePage; var dest: UnicodeString; len: SizeInt);
var
  i: SizeInt;
  n: SizeUInt;
begin
  if cp = CP_ACP then
    cp := DefaultSystemCodePage;
  if IsSingleByteCP(cp) then
  begin
    SetLength(dest, len);
    for i := 0 to len - 1 do
      dest[i + 1] := UnicodeChar(Ord(source[i]));
  end
  else
  begin
    SetLength(dest, len);
    n := Utf8ToUnicode(PUnicodeChar(dest), len + 1, source, len);
    if n > 0 then
      SetLength(dest, n - 1)
    else
      dest := '';
  end;
end;

procedure VWide2AnsiMove(source: PWideChar; var dest: RawByteString; cp: TSystemCodePage; len: SizeInt);
begin
  VUnicode2AnsiMove(PUnicodeChar(source), dest, cp, len);
end;

procedure VAnsi2WideMove(source: PChar; cp: TSystemCodePage; var dest: WideString; len: SizeInt);
var
  u: UnicodeString;
begin
  VAnsi2UnicodeMove(source, cp, u, len);
  dest := u;
end;

function UpCh(c: UnicodeChar): UnicodeChar; inline;
begin
  if (c >= 'a') and (c <= 'z') then
    Result := UnicodeChar(Ord(c) - 32)
  else
    Result := c;
end;

function LoCh(c: UnicodeChar): UnicodeChar; inline;
begin
  if (c >= 'A') and (c <= 'Z') then
    Result := UnicodeChar(Ord(c) + 32)
  else
    Result := c;
end;

function VUpperUnicode(const S: UnicodeString): UnicodeString;
var
  i: SizeInt;
begin
  Result := S;
  UniqueString(Result);
  for i := 1 to Length(Result) do
    Result[i] := UpCh(Result[i]);
end;

function VLowerUnicode(const S: UnicodeString): UnicodeString;
var
  i: SizeInt;
begin
  Result := S;
  UniqueString(Result);
  for i := 1 to Length(Result) do
    Result[i] := LoCh(Result[i]);
end;

function VUpperWide(const S: WideString): WideString;
begin
  Result := VUpperUnicode(S);
end;

function VLowerWide(const S: WideString): WideString;
begin
  Result := VLowerUnicode(S);
end;

function VCompareUnicode(const s1, s2: UnicodeString; Options: TCompareOptions): PtrInt;
var
  i, n: SizeInt;
  a, b: UnicodeChar;
begin
  n := Length(s1);
  if Length(s2) < n then
    n := Length(s2);
  for i := 1 to n do
  begin
    a := s1[i];
    b := s2[i];
    if coIgnoreCase in Options then
    begin
      a := UpCh(a);
      b := UpCh(b);
    end;
    if a <> b then
      Exit(PtrInt(Ord(a)) - PtrInt(Ord(b)));
  end;
  Result := Length(s1) - Length(s2);
end;

function VCompareWide(const s1, s2: WideString; Options: TCompareOptions): PtrInt;
begin
  Result := VCompareUnicode(s1, s2, Options);
end;

function VCodePointLength(const Str: PChar; MaxLookAhead: PtrInt): PtrInt;
var
  c: Byte;
  need, i: PtrInt;
begin
  c := Byte(Str[0]);
  if c = 0 then
    Exit(0);
  if c < $80 then
    Exit(1);
  if (c and $E0) = $C0 then
    need := 2
  else if (c and $F0) = $E0 then
    need := 3
  else if (c and $F8) = $F0 then
    need := 4
  else
    Exit(-1);
  if need > MaxLookAhead then
    Exit(-1);
  for i := 1 to need - 1 do
    if (Byte(Str[i]) and $C0) <> $80 then
      Exit(-1);
  Result := need;
end;

function VCharLengthPChar(const Str: PChar): PtrInt;
var
  p: PChar;
  n: PtrInt;
begin
  Result := 0;
  p := Str;
  while p^ <> #0 do
  begin
    n := VCodePointLength(p, 4);
    if n <= 0 then
      n := 1;
    Inc(p, n);
    Inc(Result);
  end;
end;

function UpA(c: AnsiChar): AnsiChar; inline;
begin
  if (c >= 'a') and (c <= 'z') then
    Result := AnsiChar(Ord(c) - 32)
  else
    Result := c;
end;

function LoA(c: AnsiChar): AnsiChar; inline;
begin
  if (c >= 'A') and (c <= 'Z') then
    Result := AnsiChar(Ord(c) + 32)
  else
    Result := c;
end;

function VUpperAnsi(const s: AnsiString): AnsiString;
var
  i: SizeInt;
begin
  Result := s;
  UniqueString(Result);
  for i := 1 to Length(Result) do
    Result[i] := UpA(Result[i]);
end;

function VLowerAnsi(const s: AnsiString): AnsiString;
var
  i: SizeInt;
begin
  Result := s;
  UniqueString(Result);
  for i := 1 to Length(Result) do
    Result[i] := LoA(Result[i]);
end;

function CmpPChar(S1, S2: PChar; MaxLen: PtrUInt; IgnoreCase: Boolean): PtrInt;
var
  i: PtrUInt;
  a, b: AnsiChar;
begin
  Result := 0;
  if S1 = nil then S1 := '';
  if S2 = nil then S2 := '';
  i := 0;
  while i < MaxLen do
  begin
    a := S1[i];
    b := S2[i];
    if IgnoreCase then
    begin
      a := UpA(a);
      b := UpA(b);
    end;
    if a <> b then
      Exit(PtrInt(Byte(a)) - PtrInt(Byte(b)));
    if a = #0 then
      Exit(0);
    Inc(i);
  end;
end;

function VCompareStrAnsi(const S1, S2: AnsiString): PtrInt;
var
  n: SizeInt;
begin
  n := Length(S1);
  if Length(S2) < n then
    n := Length(S2);
  Result := CompareByte(PChar(S1)^, PChar(S2)^, n);
  if Result = 0 then
    Result := Length(S1) - Length(S2);
end;

function VCompareTextAnsi(const S1, S2: AnsiString): PtrInt;
var
  n: SizeInt;
begin
  n := Length(S1);
  if Length(S2) < n then
    n := Length(S2);
  Result := CmpPChar(PChar(S1), PChar(S2), n, True);
  if Result = 0 then
    Result := Length(S1) - Length(S2);
end;

function VStrCompAnsi(S1, S2: PChar): PtrInt;
begin
  Result := CmpPChar(S1, S2, High(PtrUInt), False);
end;

function VStrICompAnsi(S1, S2: PChar): PtrInt;
begin
  Result := CmpPChar(S1, S2, High(PtrUInt), True);
end;

function VStrLCompAnsi(S1, S2: PChar; MaxLen: PtrUInt): PtrInt;
begin
  Result := CmpPChar(S1, S2, MaxLen, False);
end;

function VStrLICompAnsi(S1, S2: PChar; MaxLen: PtrUInt): PtrInt;
begin
  Result := CmpPChar(S1, S2, MaxLen, True);
end;

function VStrLowerAnsi(Str: PChar): PChar;
var
  p: PChar;
begin
  Result := Str;
  if Str = nil then
    Exit;
  p := Str;
  while p^ <> #0 do
  begin
    p^ := LoA(p^);
    Inc(p);
  end;
end;

function VStrUpperAnsi(Str: PChar): PChar;
var
  p: PChar;
begin
  Result := Str;
  if Str = nil then
    Exit;
  p := Str;
  while p^ <> #0 do
  begin
    p^ := UpA(p^);
    Inc(p);
  end;
end;

function VGetStandardCodePage(const stdcp: TStandardCodePageEnum): TSystemCodePage;
begin
  Result := CP_UTF8;
end;

procedure InstallStringManager;
var
  sm: TUnicodeStringManager;
begin
  GetUnicodeStringManager(sm);
  sm.Wide2AnsiMoveProc := @VWide2AnsiMove;
  sm.Ansi2WideMoveProc := @VAnsi2WideMove;
  sm.UpperWideStringProc := @VUpperWide;
  sm.LowerWideStringProc := @VLowerWide;
  sm.CompareWideStringProc := @VCompareWide;
  sm.CharLengthPCharProc := @VCharLengthPChar;
  sm.CodePointLengthProc := @VCodePointLength;
  sm.UpperAnsiStringProc := @VUpperAnsi;
  sm.LowerAnsiStringProc := @VLowerAnsi;
  sm.CompareStrAnsiStringProc := @VCompareStrAnsi;
  sm.CompareTextAnsiStringProc := @VCompareTextAnsi;
  sm.StrCompAnsiStringProc := @VStrCompAnsi;
  sm.StrICompAnsiStringProc := @VStrICompAnsi;
  sm.StrLCompAnsiStringProc := @VStrLCompAnsi;
  sm.StrLICompAnsiStringProc := @VStrLICompAnsi;
  sm.StrLowerAnsiStringProc := @VStrLowerAnsi;
  sm.StrUpperAnsiStringProc := @VStrUpperAnsi;
  sm.ThreadInitProc := @VNoop;
  sm.ThreadFiniProc := @VNoop;
  sm.Unicode2AnsiMoveProc := @VUnicode2AnsiMove;
  sm.Ansi2UnicodeMoveProc := @VAnsi2UnicodeMove;
  sm.UpperUnicodeStringProc := @VUpperUnicode;
  sm.LowerUnicodeStringProc := @VLowerUnicode;
  sm.CompareUnicodeStringProc := @VCompareUnicode;
  sm.GetStandardCodePageProc := @VGetStandardCodePage;
  SetUnicodeStringManager(sm);
  DefaultSystemCodePage := CP_UTF8;
  DefaultFileSystemCodePage := CP_UTF8;
  DefaultRTLFileSystemCodePage := CP_UTF8;
  DefaultUnicodeCodePage := CP_UTF8;
end;

{ ---------------------------------------------------------- console ---- }

threadvar
  LineBuf: string[250];

procedure FlushLine;
begin
  if Length(LineBuf) > 0 then
    vr_log_write(@LineBuf[1], Length(LineBuf));
  LineBuf := '';
end;

function ConWrite(ACh: Char; AUserData: Pointer): Boolean;
begin
  if Length(LineBuf) = 250 then
    FlushLine;
  LineBuf := LineBuf + ACh;
  if ACh = #10 then
    FlushLine;
  Result := True;
end;

function ConRead(var ACh: Char; AUserData: Pointer): Boolean;
begin
  ACh := #26; { EOF: there is no keyboard on stdin }
  Result := True;
end;

{ Input/Output/StdOut/... are threadvars: every thread needs its own open copies. }
procedure OpenStdIO;
begin
  OpenIO(Output, @ConWrite, @ConRead, fmOutput, nil);
  OpenIO(StdOut, @ConWrite, @ConRead, fmOutput, nil);
  OpenIO(ErrOutput, @ConWrite, @ConRead, fmOutput, nil);
  OpenIO(StdErr, @ConWrite, @ConRead, fmOutput, nil);
  OpenIO(Input, @ConWrite, @ConRead, fmInput, nil);
end;

procedure InstallConsole;
begin
  vr_mkdir(VITA_DATA_DIR);
  vr_log_open(VITA_DATA_DIR + '/kam.log');
  OpenStdIO;
end;

procedure LogLine(const s: RawByteString);
var
  t: RawByteString;
begin
  t := s + #10;
  vr_log_write(PChar(t), Length(t));
end;

initialization
  InstallMemoryManager;
  InstallThreadManager;
  InstallStringManager;
  InstallConsole;
  LogLine('[vitart] runtime ready');
end.
