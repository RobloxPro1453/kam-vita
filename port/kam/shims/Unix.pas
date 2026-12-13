unit Unix;
{ PS Vita: the part of FPC's Unix unit that LazUtils and the engine need.
  The Vita file systems have no symbolic links, so FpReadLink always fails ('').
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$mode objfpc}{$H+}

interface

uses
  BaseUnix;

var
  { local time offset from UTC in seconds, like FPC's Unix.Tzseconds }
  Tzseconds: Int64;

function FpReadLink(const Name: RawByteString): RawByteString;
function fpGetTimeOfDay(tp: PTimeVal; tzp: PTimeZone): cint;

implementation

function vr_tz_seconds: LongInt; cdecl; external name 'vr_tz_seconds';
function c_gettimeofday(tp: PTimeVal; tzp: Pointer): LongInt; cdecl; external name 'gettimeofday';

function FpReadLink(const Name: RawByteString): RawByteString;
begin
  Result := '';
end;

function fpGetTimeOfDay(tp: PTimeVal; tzp: PTimeZone): cint;
begin
  Result := c_gettimeofday(tp, nil);
end;

initialization
  Tzseconds := vr_tz_seconds;
end.
