{ KaM Remake Vita - OS services for FPC's arm-embedded RTL.

  Fills the system unit's rtl_do_* hooks (Assign/Reset/Rewrite/BlockRead/
  Seek/Erase/MkDir/ChDir/GetDir) and sysutils' SysUtilsHooks (FileOpen,
  FindFirst, FileAge, Now, GetTickCount64, Sleep...). Both hook sets come from
  the drl-vita FPC patch. The C side is vitahost.c.

  Must come right after vitart in the program's uses clause.

  SPDX-License-Identifier: AGPL-3.0-or-later }
unit vitaos;

{$mode objfpc}
{$H+}

interface

implementation

uses
  vitart, sysutils;

function  vr_errno: LongInt; cdecl; external name 'vr_errno';
function  vr_file_open(path: PChar; mode: LongInt): LongInt; cdecl; external name 'vr_file_open';
function  vr_file_create(path: PChar): LongInt; cdecl; external name 'vr_file_create';
function  vr_file_open_rtl(path: PChar; flags: LongInt): LongInt; cdecl; external name 'vr_file_open_rtl';
function  vr_file_read(fd: LongInt; buf: Pointer; n: LongInt): LongInt; cdecl; external name 'vr_file_read';
function  vr_file_write(fd: LongInt; buf: Pointer; n: LongInt): LongInt; cdecl; external name 'vr_file_write';
function  vr_file_seek(fd: LongInt; off: Int64; whence: LongInt): Int64; cdecl; external name 'vr_file_seek';
procedure vr_file_close(fd: LongInt); cdecl; external name 'vr_file_close';
function  vr_file_truncate(fd: LongInt; size: Int64): LongInt; cdecl; external name 'vr_file_truncate';
function  vr_file_size(fd: LongInt): Int64; cdecl; external name 'vr_file_size';
function  vr_file_delete(p: PChar): LongInt; cdecl; external name 'vr_file_delete';
function  vr_file_rename(a, b: PChar): LongInt; cdecl; external name 'vr_file_rename';
function  vr_mkdir(p: PChar): LongInt; cdecl; external name 'vr_mkdir';
function  vr_rmdir(p: PChar): LongInt; cdecl; external name 'vr_rmdir';
function  vr_chdir(p: PChar): LongInt; cdecl; external name 'vr_chdir';
function  vr_getcwd(buf: PChar; len: LongInt): LongInt; cdecl; external name 'vr_getcwd';
function  vr_file_age(p: PChar): LongInt; cdecl; external name 'vr_file_age';
function  vr_fd_age(fd: LongInt): LongInt; cdecl; external name 'vr_fd_age';
function  vr_file_attr(p: PChar): LongInt; cdecl; external name 'vr_file_attr';
function  vr_disk_free(total: LongInt): Int64; cdecl; external name 'vr_disk_free';
procedure vr_local_time(out7: PWord); cdecl; external name 'vr_local_time';
function  vr_ticks_ms: QWord; cdecl; external name 'vr_ticks_ms';
procedure vr_sleep_ms(ms: LongWord); cdecl; external name 'vr_sleep_ms';
function  vr_find_first(path: PChar; name: PChar; name_len: LongInt; out size: Int64; out time, attr: LongInt): Pointer; cdecl; external name 'vr_find_first';
function  vr_find_next(h: Pointer; name: PChar; name_len: LongInt; out size: Int64; out time, attr: LongInt): LongInt; cdecl; external name 'vr_find_next';
procedure vr_find_close(h: Pointer); cdecl; external name 'vr_find_close';

{ Turn Windows-style paths from the game into Vita paths. }
function VitaPath(const s: RawByteString): RawByteString;
var
  i: Integer;
begin
  Result := s;
  UniqueString(Result);
  for i := 1 to Length(Result) do
    if Result[i] = '\' then
      Result[i] := '/';
end;

{ errno -> classic Pascal I/O error codes }
function ErrToIO(e: LongInt): Word;
begin
  case e of
    2: Result := 2;    { ENOENT: file not found }
    13: Result := 5;   { EACCES: access denied }
    17: Result := 5;   { EEXIST }
    20: Result := 3;   { ENOTDIR: path not found }
    28: Result := 101; { ENOSPC: disk full }
  else
    Result := 5;
  end;
end;

{ ---------------------------------------------------- system hooks ---- }

procedure RtlClose(handle: LongInt);
begin
  vr_file_close(handle);
end;

procedure RtlErase(p: PChar);
begin
  if vr_file_delete(PChar(VitaPath(p))) = 0 then
    InOutRes := 2;
end;

procedure RtlRename(p1, p2: PChar);
begin
  if vr_file_rename(PChar(VitaPath(p1)), PChar(VitaPath(p2))) = 0 then
    InOutRes := 5;
end;

function RtlWrite(h: LongInt; addr: Pointer; len: LongInt): LongInt;
begin
  if h in [1, 2] then
  begin
    { Write(Output) bypassed the console unit: still log it }
    LogLine(Copy(PChar(addr), 1, len));
    Exit(len);
  end;
  Result := vr_file_write(h, addr, len);
  if Result < 0 then
  begin
    InOutRes := ErrToIO(vr_errno);
    Result := 0;
  end;
end;

function RtlRead(h: LongInt; addr: Pointer; len: LongInt): LongInt;
begin
  Result := vr_file_read(h, addr, len);
  if Result < 0 then
  begin
    InOutRes := ErrToIO(vr_errno);
    Result := 0;
  end;
end;

function RtlFilePos(handle: LongInt): LongInt;
begin
  Result := LongInt(vr_file_seek(handle, 0, 1));
end;

procedure RtlSeek(handle, pos: LongInt);
begin
  if vr_file_seek(handle, pos, 0) < 0 then
    InOutRes := ErrToIO(vr_errno);
end;

function RtlSeekEnd(handle: LongInt): LongInt;
begin
  Result := LongInt(vr_file_seek(handle, 0, 2));
end;

function RtlFileSize(handle: LongInt): LongInt;
begin
  Result := LongInt(vr_file_size(handle));
end;

procedure RtlTruncate(handle, pos: LongInt);
begin
  if vr_file_truncate(handle, pos) = 0 then
    InOutRes := 5;
end;

procedure RtlOpen(var f; p: PChar; flags: LongInt);
var
  fd: LongInt;
begin
  if (p = nil) or (p^ = #0) then
  begin
    { Assign(f, '') = console }
    if (flags and 3) = 0 then
      FileRec(f).Handle := 0
    else
      FileRec(f).Handle := 1;
    Exit;
  end;
  fd := vr_file_open_rtl(PChar(VitaPath(p)), flags);
  if fd < 0 then
  begin
    FileRec(f).Handle := UnusedHandle;
    InOutRes := ErrToIO(vr_errno);
  end
  else
  begin
    FileRec(f).Handle := fd;
    { Like the *nix do_open: text Append ($10101) arrives as fmAppend and must
      become fmOutput, or the next Write fails with "File not open" }
    case flags and 3 of
      0: FileRec(f).Mode := fmInput;
      1: FileRec(f).Mode := fmOutput;
      2: FileRec(f).Mode := fmInOut;
    end;
  end;
end;

function RtlIsDevice(handle: LongInt): Boolean;
begin
  Result := handle <= 2;
end;

procedure RtlMkDir(p: PChar);
var
  e: LongInt;
begin
  e := vr_mkdir(PChar(VitaPath(p)));
  if e <> 0 then
    InOutRes := ErrToIO(e);
end;

procedure RtlRmDir(p: PChar);
var
  e: LongInt;
begin
  e := vr_rmdir(PChar(VitaPath(p)));
  if e <> 0 then
    InOutRes := ErrToIO(e);
end;

procedure RtlChDir(p: PChar);
var
  e: LongInt;
begin
  e := vr_chdir(PChar(VitaPath(p)));
  if e <> 0 then
    InOutRes := ErrToIO(e);
end;

procedure RtlGetDir(var dir: RawByteString);
var
  buf: array[0..511] of Char;
begin
  if vr_getcwd(@buf[0], SizeOf(buf)) = 0 then
    dir := StrPas(@buf[0])
  else
    dir := VITA_DATA_DIR;
end;

{ -------------------------------------------------- sysutils hooks ---- }

function HFileOpen(const FileName: RawByteString; Mode: Integer): THandle;
begin
  Result := vr_file_open(PChar(VitaPath(FileName)), Mode);
end;

function HFileCreate(const FileName: RawByteString; ShareMode, Rights: Integer): THandle;
begin
  Result := vr_file_create(PChar(VitaPath(FileName)));
end;

function HFileRead(Handle: THandle; out Buffer; Count: LongInt): LongInt;
begin
  Result := vr_file_read(Handle, @Buffer, Count);
end;

function HFileWrite(Handle: THandle; const Buffer; Count: LongInt): LongInt;
begin
  Result := vr_file_write(Handle, @Buffer, Count);
end;

function HFileSeek(Handle: THandle; FOffset: Int64; Origin: LongInt): Int64;
begin
  Result := vr_file_seek(Handle, FOffset, Origin);
end;

procedure HFileClose(Handle: THandle);
begin
  vr_file_close(Handle);
end;

function HFileTruncate(Handle: THandle; Size: Int64): Boolean;
begin
  Result := vr_file_truncate(Handle, Size) <> 0;
end;

function HFileGetDate(Handle: THandle): TOSTimestamp;
begin
  Result := vr_fd_age(Handle);
end;

function HFileSetDate(Handle: THandle; Age: TOSTimestamp): LongInt;
begin
  Result := 0; { not supported; KaM only reads dates }
end;

function HDeleteFile(const FileName: RawByteString): Boolean;
begin
  Result := vr_file_delete(PChar(VitaPath(FileName))) <> 0;
end;

function HRenameFile(const OldName, NewName: RawByteString): Boolean;
begin
  Result := vr_file_rename(PChar(VitaPath(OldName)), PChar(VitaPath(NewName))) <> 0;
end;

function HFileAge(const FileName: RawByteString): TOSTimestamp;
begin
  Result := vr_file_age(PChar(VitaPath(FileName)));
end;

{ Strip a trailing slash so "ux0:data/kam/" stats like "ux0:data/kam". }
function TrimSlash(const s: RawByteString): RawByteString;
begin
  Result := VitaPath(s);
  while (Length(Result) > 1) and (Result[Length(Result)] = '/') and
        (Result[Length(Result) - 1] <> ':') do
    SetLength(Result, Length(Result) - 1);
end;

function HFileGetAttr(const FileName: RawByteString): LongInt;
begin
  Result := vr_file_attr(PChar(TrimSlash(FileName)));
end;

function HFileSetAttr(const FileName: RawByteString; Attr: LongInt): LongInt;
begin
  Result := 0;
end;

function FillFind(name: PChar; size: Int64; time, attr: LongInt; out Data: TEmbeddedFindData): LongInt;
begin
  Data.Name := StrPas(name);
  Data.Size := size;
  Data.Time := time;
  Data.Attr := attr;
  Result := 0;
end;

function HFindFirst(const Path: RawByteString; out Handle: THandle; out Data: TEmbeddedFindData): LongInt;
var
  name: array[0..511] of Char;
  size: Int64;
  time, attr: LongInt;
  h: Pointer;
begin
  h := vr_find_first(PChar(VitaPath(Path)), @name[0], SizeOf(name), size, time, attr);
  if h = nil then
  begin
    Handle := THandle(-1);
    Exit(-1);
  end;
  Handle := THandle(h);
  Result := FillFind(@name[0], size, time, attr, Data);
end;

function HFindNext(Handle: THandle; out Data: TEmbeddedFindData): LongInt;
var
  name: array[0..511] of Char;
  size: Int64;
  time, attr: LongInt;
begin
  if vr_find_next(Pointer(Handle), @name[0], SizeOf(name), size, time, attr) <> 0 then
    Exit(-1);
  Result := FillFind(@name[0], size, time, attr, Data);
end;

procedure HFindClose(Handle: THandle);
begin
  vr_find_close(Pointer(Handle));
end;

function HDiskFree(Drive: Byte): Int64;
begin
  Result := vr_disk_free(0);
end;

function HDiskSize(Drive: Byte): Int64;
begin
  Result := vr_disk_free(1);
end;

procedure HGetLocalTime(var SystemTime: TSystemTime);
var
  t: array[0..7] of Word;
begin
  vr_local_time(@t[0]);
  SystemTime.Year := t[0];
  SystemTime.Month := t[1];
  SystemTime.DayOfWeek := t[2];
  SystemTime.Day := t[3];
  SystemTime.Hour := t[4];
  SystemTime.Minute := t[5];
  SystemTime.Second := t[6];
  SystemTime.MilliSecond := t[7];
end;

function HGetTickCount64: QWord;
begin
  Result := vr_ticks_ms;
end;

function HGetLastOSError: Integer;
begin
  Result := vr_errno;
end;

function HSysErrorMessage(ErrorCode: Integer): String;
begin
  Result := 'OS error ' + IntToStr(ErrorCode);
end;

function HGetEnvironmentVariable(const EnvVar: String): String;
begin
  Result := '';
end;

procedure HSleep(ms: Cardinal);
begin
  vr_sleep_ms(ms);
end;

procedure InstallHooks;
begin
  rtl_do_close := @RtlClose;
  rtl_do_erase := @RtlErase;
  rtl_do_rename := @RtlRename;
  rtl_do_write := @RtlWrite;
  rtl_do_read := @RtlRead;
  rtl_do_filepos := @RtlFilePos;
  rtl_do_seek := @RtlSeek;
  rtl_do_seekend := @RtlSeekEnd;
  rtl_do_filesize := @RtlFileSize;
  rtl_do_truncate := @RtlTruncate;
  rtl_do_open := @RtlOpen;
  rtl_do_isdevice := @RtlIsDevice;
  rtl_do_mkdir := @RtlMkDir;
  rtl_do_rmdir := @RtlRmDir;
  rtl_do_chdir := @RtlChDir;
  rtl_do_getdir := @RtlGetDir;

  with SysUtilsHooks do
  begin
    FileOpen := @HFileOpen;
    FileCreate := @HFileCreate;
    FileRead := @HFileRead;
    FileWrite := @HFileWrite;
    FileSeek := @HFileSeek;
    FileClose := @HFileClose;
    FileTruncate := @HFileTruncate;
    FileGetDate := @HFileGetDate;
    FileSetDate := @HFileSetDate;
    DeleteFile := @HDeleteFile;
    RenameFile := @HRenameFile;
    FileAge := @HFileAge;
    FileGetAttr := @HFileGetAttr;
    FileSetAttr := @HFileSetAttr;
    FindFirst := @HFindFirst;
    FindNext := @HFindNext;
    FindClose := @HFindClose;
    DiskFree := @HDiskFree;
    DiskSize := @HDiskSize;
    GetLocalTime := @HGetLocalTime;
    GetTickCount64 := @HGetTickCount64;
    GetLastOSError := @HGetLastOSError;
    SysErrorMessage := @HSysErrorMessage;
    GetEnvironmentVariable := @HGetEnvironmentVariable;
  end;
  SleepHandler := @HSleep;
end;

initialization
  InstallHooks;
  LogLine('[vitaos] file/time hooks ready');
end.
