unit BaseUnix;
{ PS Vita: the small part of FPC's BaseUnix that LazUtils (LazFileUtils,
  FileUtil) needs, implemented on newlib/sceIo through port/rt/vitahost.c.
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$mode objfpc}{$H+}

interface

type
  cint = LongInt;
  mode_t = LongWord;
  nlink_t = LongWord;
  off_t = Int64;
  time_t = Int64;

  Stat = record
    st_mode: mode_t;
    st_nlink: nlink_t;
    st_size: off_t;
    st_mtime: time_t;
  end;
  TStat = Stat;
  PStat = ^Stat;

  { VitaSDK newlib layout: 32-bit time_t (_USE_LONG_TIME_T) and long }
  TTimeVal = record
    tv_sec: LongInt;
    tv_usec: LongInt;
  end;
  PTimeVal = ^TTimeVal;
  timeval = TTimeVal;

  TTimeSpec = record
    tv_sec: LongInt;
    tv_nsec: LongInt;
  end;
  PTimeSpec = ^TTimeSpec;
  timespec = TTimeSpec;

  TTimeZone = record
    tz_minuteswest: LongInt;
    tz_dsttime: LongInt;
  end;
  PTimeZone = ^TTimeZone;

const
  F_OK = 0;
  X_OK = 1;
  W_OK = 2;
  R_OK = 4;

  { newlib errno values }
  ESysENoEnt  = 2;
  ESysENoMem  = 12;
  ESysEAcces  = 13;
  ESysENotDir = 20;
  ESysELoop   = 92;

  S_IFMT   = &0170000;
  S_IFDIR  = &0040000;
  S_IFCHR  = &0020000;
  S_IFBLK  = &0060000;
  S_IFREG  = &0100000;
  S_IFLNK  = &0120000;

  STAT_IFMT  = S_IFMT;
  STAT_IFDIR = S_IFDIR;
  STAT_IFCHR = S_IFCHR;
  STAT_IFBLK = S_IFBLK;
  STAT_IFREG = S_IFREG;
  STAT_IFLNK = S_IFLNK;
  STAT_IRUSR = &0400;
  STAT_IWUSR = &0200;
  STAT_IXUSR = &0100;
  STAT_IRGRP = &0040;
  STAT_IWGRP = &0020;
  STAT_IXGRP = &0010;
  STAT_IROTH = &0004;
  STAT_IWOTH = &0002;
  STAT_IXOTH = &0001;

type
  SignalHandler = procedure(sig: cint); cdecl;

const
  SIGPIPE = 13;
  SIG_IGN = PtrInt(1);

{ No POSIX signals on the Vita (sockets don't raise SIGPIPE): accepted and ignored. }
function fpSignal(signum: cint; handler: SignalHandler): SignalHandler;

function FpStat(path: PChar; var buf: Stat): cint; overload;
function FpStat(const path: RawByteString; var buf: Stat): cint; overload;
function FpFStat(fd: cint; var buf: Stat): cint;
function FpAccess(path: PChar; mode: cint): cint; overload;
function FpAccess(const path: RawByteString; mode: cint): cint; overload;
function FpGetErrno: cint;
function FPS_ISDIR(m: mode_t): Boolean;
function FPS_ISREG(m: mode_t): Boolean;
function FPS_ISLNK(m: mode_t): Boolean;

implementation

type
  TVrStat = record
    mode: LongWord;
    nlink: LongWord;
    size: Int64;
    mtime: Int64;
  end;

function vr_stat(path: PChar; out st: TVrStat): LongInt; cdecl; external name 'vr_stat';
function vr_fstat(fd: LongInt; out st: TVrStat): LongInt; cdecl; external name 'vr_fstat';
function vr_errno: LongInt; cdecl; external name 'vr_errno';

function fpSignal(signum: cint; handler: SignalHandler): SignalHandler;
begin
  Result := nil;
end;

function Fill(r: LongInt; const v: TVrStat; var buf: Stat): cint;
begin
  Result := r;
  if r <> 0 then
    Exit;
  buf.st_mode := v.mode;
  buf.st_nlink := v.nlink;
  buf.st_size := v.size;
  buf.st_mtime := v.mtime;
end;

function FpStat(path: PChar; var buf: Stat): cint;
var
  v: TVrStat;
begin
  Result := Fill(vr_stat(path, v), v, buf);
end;

function FpStat(const path: RawByteString; var buf: Stat): cint;
begin
  Result := FpStat(PChar(path), buf);
end;

function FpFStat(fd: cint; var buf: Stat): cint;
var
  v: TVrStat;
begin
  Result := Fill(vr_fstat(fd, v), v, buf);
end;

{ No permissions on the Vita: an existing path is readable, writable and "executable". }
function FpAccess(path: PChar; mode: cint): cint;
var
  v: TVrStat;
begin
  Result := vr_stat(path, v);
end;

function FpAccess(const path: RawByteString; mode: cint): cint;
begin
  Result := FpAccess(PChar(path), mode);
end;

function FpGetErrno: cint;
begin
  Result := vr_errno;
end;

function FPS_ISDIR(m: mode_t): Boolean;
begin
  Result := (m and S_IFMT) = S_IFDIR;
end;

function FPS_ISREG(m: mode_t): Boolean;
begin
  Result := (m and S_IFMT) = S_IFREG;
end;

function FPS_ISLNK(m: mode_t): Boolean;
begin
  Result := (m and S_IFMT) = S_IFLNK;
end;

end.
