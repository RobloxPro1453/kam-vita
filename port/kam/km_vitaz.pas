unit KM_VitaZ;
// Fast TDecompressionStream for the Vita: C zlib (VitaSDK libz) instead of FPC's pure-Pascal paszlib.
// Sprite (.rxx/.rxa) and font loading only call Read, so this is a forward-only stream.
// Units list it after zstream, so its TDecompressionStream wins.
{$MODE Delphi}
interface
uses
  Classes, SysUtils;

type
  TDecompressionStream = class(TStream)
  private
    fSource: TStream;
    fZ: Pointer;
    fBuf: array of Byte;
    fOff, fAvail: Integer;
    fPos: Int64;
    fEnd: Boolean;
  public
    constructor Create(aSource: TStream);
    destructor Destroy; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

implementation

const
  IN_BUF = 256 * 1024;

function vr_inflate_new: Pointer; cdecl; external;
function vr_inflate(s: Pointer; aIn: Pointer; aInLen: Integer; out aUsed: Integer;
  aOut: Pointer; aOutLen: Integer; out aStatus: Integer): Integer; cdecl; external;
procedure vr_inflate_free(s: Pointer); cdecl; external;


constructor TDecompressionStream.Create(aSource: TStream);
begin
  inherited Create;
  fSource := aSource;
  SetLength(fBuf, IN_BUF);
  fZ := vr_inflate_new;
  if fZ = nil then
    raise EStreamError.Create('zlib init failed');
end;


destructor TDecompressionStream.Destroy;
begin
  if fZ <> nil then
    vr_inflate_free(fZ);
  inherited;
end;


function TDecompressionStream.Read(var Buffer; Count: Longint): Longint;
var
  p: PByte;
  got, used, st: Integer;
begin
  Result := 0;
  p := @Buffer;
  while (Count > 0) and not fEnd do
  begin
    if fAvail = 0 then
    begin
      fAvail := fSource.Read(fBuf[0], IN_BUF);
      fOff := 0;
      if fAvail <= 0 then
      begin
        fAvail := 0;
        Break;
      end;
    end;
    got := vr_inflate(fZ, @fBuf[fOff], fAvail, used, p, Count, st);
    Inc(fOff, used);
    Dec(fAvail, used);
    Inc(p, got);
    Dec(Count, got);
    Inc(Result, got);
    if st <> 0 then
      fEnd := True // stream end or data error
    else
    if (got = 0) and (used = 0) then
      Break;
  end;
  Inc(fPos, Result);
end;


function TDecompressionStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
var
  skip: array [0..4095] of Byte;
  n: Int64;
begin
  if (Origin = soCurrent) and (Offset >= 0) then
    n := Offset
  else
  if (Origin = soBeginning) and (Offset >= fPos) then
    n := Offset - fPos
  else
    raise EStreamError.Create('TDecompressionStream: backward seek');
  while n > 0 do
  begin
    if n > SizeOf(skip) then
      n := n - Read(skip, SizeOf(skip))
    else
      n := n - Read(skip, n);
    if fEnd and (n > 0) then
      Break;
  end;
  Result := fPos;
end;

end.
