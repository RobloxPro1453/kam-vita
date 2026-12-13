unit KM_HTTPClientLNet;
{ PS Vita: no networking yet. Same interface as src/net/http/KM_HTTPClientLNet.pas,
  every request reports an error.
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$I KaM_Remake.inc}
interface
uses
  Classes, SysUtils, KM_CommonTypes;

type
  TKMHTTPClientLNet = class
  private
    fOnError: TGetStrProc;
    fOnGetCompleted: TGetStrProc;
  public
    constructor Create;
    procedure GetURL(const aURL: string; aIsUTF8: Boolean);
    procedure UpdateStateIdle;
    property OnError: TGetStrProc write fOnError;
    property OnGetCompleted: TGetStrProc write fOnGetCompleted;
  end;

implementation

constructor TKMHTTPClientLNet.Create;
begin
  inherited Create;
end;

procedure TKMHTTPClientLNet.GetURL(const aURL: string; aIsUTF8: Boolean);
begin
  if Assigned(fOnError) then
    fOnError('Networking is not available on PS Vita');
end;

procedure TKMHTTPClientLNet.UpdateStateIdle;
begin
end;

end.
