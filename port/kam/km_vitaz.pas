unit KM_VitaZ;
// Fast TDecompressionStream for the Vita: C zlib (VitaSDK libz) instead of FPC's pure-Pascal paszlib.
// Sprite (.rxx/.rxa) and font loading only call Read, so this is a forward-only stream.
// Units list it after zstream, so its TDecompressionStream wins.
{$MODE Delphi}
interface
uses
  Classes, SysUtils, zstream;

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

  // Write-only deflate stream; level as zstream's TCompressionLevel
  TCompressionStream = class(TStream)
  private
    fDest: TStream;
    fZ: Pointer;
    fBuf: array of Byte;
    fPos: Int64;
    procedure Pump(aIn: Pointer; aLen: Integer; aFinish: Boolean);
  public
    constructor Create(aLevel: TCompressionLevel; aDest: TStream);
    destructor Destroy; override;
    function Write(const Buffer; Count: Longint): Longint; override;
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
function vr_deflate_new(aLevel: Integer): Pointer; cdecl; external;
function vr_deflate(s: Pointer; aIn: Pointer; aInLen: Integer; out aUsed: Integer;
  aOut: Pointer; aOutLen: Integer; aFinish: Integer; out aStatus: Integer): Integer; cdecl; external;
procedure vr_deflate_free(s: Pointer); cdecl; external;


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
  // Give back input read past the end of the zlib data (like paszlib does): saves keep
  // more data after a compressed block
  if fAvail > 0 then
    fSource.Seek(-fAvail, soCurrent);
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


{ TCompressionStream }
constructor TCompressionStream.Create(aLevel: TCompressionLevel; aDest: TStream);
begin
  inherited Create;
  fDest := aDest;
  SetLength(fBuf, IN_BUF);
  // Lossless either way: level 1 is several times faster than 6 for a few % bigger saves
  if aLevel = clNone then
    fZ := vr_deflate_new(0)
  else
    fZ := vr_deflate_new(1);
  if fZ = nil then
    raise EStreamError.Create('zlib init failed');
end;


destructor TCompressionStream.Destroy;
begin
  if fZ <> nil then
  begin
    Pump(nil, 0, True);
    vr_deflate_free(fZ);
  end;
  inherited;
end;


procedure TCompressionStream.Pump(aIn: Pointer; aLen: Integer; aFinish: Boolean);
var
  p: PByte;
  got, used, st: Integer;
begin
  p := aIn;
  repeat
    got := vr_deflate(fZ, p, aLen, used, @fBuf[0], IN_BUF, Ord(aFinish), st);
    Inc(p, used);
    Dec(aLen, used);
    if got > 0 then
      fDest.WriteBuffer(fBuf[0], got);
    if st < 0 then
      raise EStreamError.Create('zlib deflate failed');
    // Not finishing: done once input is used up and the output buffer had room
  until (st = 1) or (not aFinish and (aLen = 0) and (got < IN_BUF));
end;


function TCompressionStream.Write(const Buffer; Count: Longint): Longint;
begin
  if Count > 0 then
    Pump(@Buffer, Count, False);
  Inc(fPos, Count);
  Result := Count;
end;


function TCompressionStream.Read(var Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('TCompressionStream: read');
end;


function TCompressionStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  if (Offset = 0) and (Origin = soCurrent) then
    Result := fPos
  else
    raise EStreamError.Create('TCompressionStream: seek');
end;

end.
