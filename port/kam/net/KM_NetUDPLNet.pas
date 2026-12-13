unit KM_NetUDPLNet;
{ PS Vita: no networking yet. Same interface as src/net/KM_NetUDPLNet.pas,
  packets go nowhere and nothing is ever received.
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$I KaM_Remake.inc}
interface
uses
  Classes, SysUtils, KM_CommonTypes;

type
  TNotifyAddressDataEvent = procedure(const aAddress: string; aData: Pointer; aLength: Cardinal) of object;

  TKMNetUDPLNet = class
  private
    fOnError: TGetStrProc;
    fOnRecieveData: TNotifyAddressDataEvent;
  public
    constructor Create;
    procedure SendPacket(const aAddress: string; const aPort: Word; aData: Pointer; aLength: Cardinal);
    procedure Listen(const aPort: Word);
    procedure StopListening;
    procedure UpdateStateIdle;
    property OnError: TGetStrProc write fOnError;
    property OnRecieveData: TNotifyAddressDataEvent write fOnRecieveData;
  end;

implementation

constructor TKMNetUDPLNet.Create;
begin
  inherited Create;
end;

procedure TKMNetUDPLNet.SendPacket(const aAddress: string; const aPort: Word; aData: Pointer; aLength: Cardinal);
begin
end;

procedure TKMNetUDPLNet.Listen(const aPort: Word);
begin
end;

procedure TKMNetUDPLNet.StopListening;
begin
end;

procedure TKMNetUDPLNet.UpdateStateIdle;
begin
end;

end.
