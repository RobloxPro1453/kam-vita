{ Self-test for the KaM Vita runtime (port/rt). Results go to the Vita3K log
  and to ux0:data/kamremake/kam.log.
  SPDX-License-Identifier: AGPL-3.0-or-later }
program rttest;

{$mode delphi}
{$H+}

uses
  vitart, vitaos, SysUtils, Classes, SyncObjs;

var
  Passed, Failed: Integer;

procedure Check(const AName: string; AOk: Boolean; const ADetail: string = '');
begin
  if AOk then
  begin
    Inc(Passed);
    WriteLn('[PASS] ', AName, ' ', ADetail);
  end
  else
  begin
    Inc(Failed);
    WriteLn('[FAIL] ', AName, ' ', ADetail);
  end;
end;

{ ---- threads ---- }

threadvar
  TV: Integer;

var
  Counter: Integer;
  CS: TCriticalSection;
  ThreadTVOk: Boolean;

type
  TWorker = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TWorker.Execute;
var
  i: Integer;
begin
  WriteLn('[dbg] worker start');
  TV := 1234;                    { must not leak into the main thread }
  for i := 1 to 10000 do
  begin
    CS.Enter;
    try
      Inc(Counter);
    finally
      CS.Leave;
    end;
  end;
  ThreadTVOk := TV = 1234;
end;

procedure TestThreads;
var
  w: array[0..3] of TWorker;
  i: Integer;
begin
  WriteLn('[dbg] TestThreads');
  CS := TCriticalSection.Create;
  WriteLn('[dbg] CS ok');
  TV := 7;
  WriteLn('[dbg] main=', MainThreadID, ' cur=', GetCurrentThreadID);
  for i := 0 to High(w) do
  begin
    w[i] := TWorker.Create(False);
    WriteLn('[dbg] created ', i);
  end;
  for i := 0 to High(w) do
  begin
    WriteLn('[dbg] waitfor ', i, ' finished=', w[i].Finished);
    w[i].WaitFor;
    WriteLn('[dbg] joined ', i);
    w[i].Free;
  end;
  CS.Free;
  Check('TThread x4 + TCriticalSection', Counter = 40000, IntToStr(Counter));
  Check('threadvar per thread', (TV = 7) and ThreadTVOk, IntToStr(TV));
end;

var
  Ev: TEvent;
  EvSeen: Boolean;

type
  TSignaler = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TSignaler.Execute;
begin
  Sleep(50);
  EvSeen := True;
  Ev.SetEvent;
end;

procedure TestEvent;
var
  s: TSignaler;
  r: TWaitResult;
begin
  Ev := TEvent.Create(nil, False, False, '');
  s := TSignaler.Create(False);
  r := Ev.WaitFor(5000);
  s.WaitFor;
  s.Free;
  Check('TEvent signalled from thread', (r = wrSignaled) and EvSeen);
  Check('TEvent timeout', Ev.WaitFor(20) = wrTimeout);
  Ev.Free;
end;

{ ---- strings ---- }

procedure TestStrings;
var
  u: UnicodeString;
  a: UTF8String;
  sl: TStringList;
begin
  u := 'Kale ' + UnicodeString(#$015F#$00FC#$0107);   { s-cedilla, u-umlaut, c-acute }
  a := UTF8Encode(u);
  Check('UTF-8 encode', Length(a) = 11, IntToStr(Length(a)));
  Check('UTF-8 round trip', UTF8Decode(a) = u);
  Check('UnicodeString -> string', string(u) = string(a));
  Check('UpperCase', UpperCase('knights') = 'KNIGHTS');
  Check('Format', Format('%d-%s-%.2f', [42, 'x', 1.5]) = '42-x-1.50');
  Check('FloatToStr', FloatToStr(0.25) = '0.25', FloatToStr(0.25));
  sl := TStringList.Create;
  sl.Add('pike');
  sl.Add('Axe');
  sl.Add('bow');
  sl.Sort;
  Check('TStringList.Sort', sl.CommaText = 'Axe,bow,pike', sl.CommaText);
  sl.Free;
end;

{ ---- files ---- }

procedure TestFiles;
const
  D = VITA_DATA_DIR + '/rttest';
var
  fs: TFileStream;
  sl: TStringList;
  sr: TSearchRec;
  n: Integer;
  t: TextFile;
  line: string;
begin
  ForceDirectories(D + '/sub');
  Check('ForceDirectories', DirectoryExists(D + '/sub'));

  fs := TFileStream.Create(D + '/a.bin', fmCreate);
  n := $4D614B;
  fs.WriteBuffer(n, 4);
  fs.Free;
  Check('FileExists', FileExists(D + '/a.bin'));

  fs := TFileStream.Create(D + '/a.bin', fmOpenRead);
  n := 0;
  fs.ReadBuffer(n, 4);
  Check('TFileStream read back', (n = $4D614B) and (fs.Size = 4));
  fs.Free;

  sl := TStringList.Create;
  sl.Text := 'one'#10'two'#10'three';
  sl.SaveToFile(D + '/b.txt');
  sl.Clear;
  sl.LoadFromFile(D + '/b.txt');
  Check('TStringList Save/Load', sl.Count = 3, IntToStr(sl.Count));
  sl.Free;

  AssignFile(t, D + '/c.txt');
  Rewrite(t);
  WriteLn(t, 'hello vita');
  CloseFile(t);
  AssignFile(t, D + '/c.txt');
  Reset(t);
  ReadLn(t, line);
  CloseFile(t);
  Check('TextFile Rewrite/Reset', line = 'hello vita', line);

  n := 0;
  if FindFirst(D + '/*.*', faAnyFile, sr) = 0 then
  begin
    repeat
      Inc(n);
    until FindNext(sr) <> 0;
    FindClose(sr);
  end;
  Check('FindFirst/FindNext', n = 4, IntToStr(n) + ' entries');   { a.bin b.txt c.txt sub }

  n := 0;
  if FindFirst(D + '/*.txt', faAnyFile, sr) = 0 then
  begin
    repeat
      Inc(n);
    until FindNext(sr) <> 0;
    FindClose(sr);
  end;
  Check('FindFirst mask *.txt', n = 2, IntToStr(n));

  Check('FileAge', FileAge(D + '/a.bin') > 0);
  Check('RenameFile', RenameFile(D + '/c.txt', D + '/d.txt') and FileExists(D + '/d.txt'));
  Check('DeleteFile', DeleteFile(D + '/d.txt') and not FileExists(D + '/d.txt'));
end;

{ ---- misc ---- }

procedure TestMisc;
var
  t0: QWord;
  ok: Boolean;
  y, m, d: Word;
begin
  t0 := GetTickCount64;
  Sleep(100);
  Check('Sleep/GetTickCount64', GetTickCount64 - t0 >= 90, IntToStr(GetTickCount64 - t0) + ' ms');
  DecodeDate(Now, y, m, d);
  Check('Now', y >= 2024, DateTimeToStr(Now));
  ok := False;
  try
    raise Exception.Create('boom');
  except
    on E: Exception do
      ok := E.Message = 'boom';
  end;
  Check('exceptions', ok);
  ok := False;
  try
    StrToInt('xyz');
  except
    on E: EConvertError do
      ok := True;
  end;
  Check('EConvertError', ok);
end;

begin
  WriteLn('[rttest] start');
  TestStrings;
  TestFiles;
  TestMisc;
  TestThreads;
  TestEvent;
  WriteLn(Format('[rttest] %d passed, %d failed', [Passed, Failed]));
end.
