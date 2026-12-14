unit KMAndroidLog;
{$mode delphi}
// PS Vita replacement for the Android logcat logger: writes to the vitart log
// (sceClibPrintf + ux0:data/kamremake/kam.log).
// SPDX-License-Identifier: AGPL-3.0-or-later
interface

procedure ALog(const aText: string);

implementation

uses
  vitart;

procedure ALog(const aText: string);
begin
  LogLine('[KaM] ' + UTF8Encode(aText));
end;

end.
