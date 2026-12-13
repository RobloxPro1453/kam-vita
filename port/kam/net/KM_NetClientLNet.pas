unit KM_NetClientLNet;
{ PS Vita: no networking yet. Same interface as src/net/KM_NetClientLNet.pas,
  every connection attempt fails (the multiplayer UI is hidden anyway).
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$I KaM_Remake.inc}
interface
uses
  Classes, SysUtils, KM_CommonTypes;

const
  MAX_SEND_BUFFER = 1048576; //1 MB

type
  TNotifyDataEvent = procedure(aData: Pointer; aLength: Cardinal) of object;

  TKMNetClientLNet = class
  private
    fOnError: TGetStrProc;
    fOnConnectSucceed: TNotifyEvent;
    fOnConnectFailed: TGetStrProc;
    fOnSessionDisconnected: TNotifyEvent;
    fOnRecieveData: TNotifyDataEvent;
  public
    function MyIPString: string;
    function SendBufferEmpty: Boolean;
    procedure ConnectTo(const aAddress: string; const aPort: Word);
    procedure Disconnect;
    procedure SendData(aData: Pointer; aLength: Cardinal);
    procedure SetHandleBackgrounException;
    procedure UpdateStateIdle;
    property OnError: TGetStrProc write fOnError;
    property OnConnectSucceed: TNotifyEvent write fOnConnectSucceed;
    property OnConnectFailed: TGetStrProc write fOnConnectFailed;
    property OnSessionDisconnected: TNotifyEvent write fOnSessionDisconnected;
    property OnRecieveData: TNotifyDataEvent write fOnRecieveData;
  end;

implementation

function TKMNetClientLNet.MyIPString: string;
begin
  Result := '127.0.0.1';
end;

function TKMNetClientLNet.SendBufferEmpty: Boolean;
begin
  Result := True;
end;

procedure TKMNetClientLNet.ConnectTo(const aAddress: string; const aPort: Word);
begin
  if Assigned(fOnConnectFailed) then
    fOnConnectFailed('Networking is not available on PS Vita');
end;

procedure TKMNetClientLNet.Disconnect;
begin
end;

procedure TKMNetClientLNet.SendData(aData: Pointer; aLength: Cardinal);
begin
end;

procedure TKMNetClientLNet.SetHandleBackgrounException;
begin
end;

procedure TKMNetClientLNet.UpdateStateIdle;
begin
end;

end.
