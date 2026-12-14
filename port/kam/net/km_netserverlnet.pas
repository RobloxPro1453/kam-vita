unit KM_NetServerLNet;
{ PS Vita: no networking yet. Same interface as src/net/KM_NetServerLNet.pas,
  the server never starts listening.
  SPDX-License-Identifier: AGPL-3.0-or-later }
{$I KaM_Remake.inc}
interface
uses
  Classes, SysUtils, KM_CommonTypes;

const
  MAX_SEND_BUFFER = 1048576; //1 MB

type
  THandleEvent = procedure (aHandle: SmallInt) of object;
  TNotifyDataEvent = procedure(aHandle: SmallInt; aData:pointer; aLength:cardinal)of object;

  TKMNetServerLNet = class
  private
    fOnError: TGetStrProc;
    fOnClientConnect: THandleEvent;
    fOnClientDisconnect: THandleEvent;
    fOnDataAvailable: TNotifyDataEvent;
  public
    constructor Create;
    procedure StartListening(aPort: Word);
    procedure StopListening;
    procedure SendData(aHandle: SmallInt; aData:pointer; aLength:cardinal);
    procedure Kick(aHandle: SmallInt);
    procedure UpdateStateIdle;
    function IsValidHandle(aHandle: Integer): Boolean;
    function GetIP(aHandle: Integer): string;
    property OnError: TGetStrProc write fOnError;
    property OnClientConnect: THandleEvent write fOnClientConnect;
    property OnClientDisconnect: THandleEvent write fOnClientDisconnect;
    property OnDataAvailable: TNotifyDataEvent write fOnDataAvailable;
  end;

implementation

constructor TKMNetServerLNet.Create;
begin
  inherited Create;
end;

procedure TKMNetServerLNet.StartListening(aPort: Word);
begin
  raise Exception.Create('Networking is not available on PS Vita');
end;

procedure TKMNetServerLNet.StopListening;
begin
end;

procedure TKMNetServerLNet.SendData(aHandle: SmallInt; aData: pointer; aLength: cardinal);
begin
end;

procedure TKMNetServerLNet.Kick(aHandle: SmallInt);
begin
end;

procedure TKMNetServerLNet.UpdateStateIdle;
begin
end;

function TKMNetServerLNet.IsValidHandle(aHandle: Integer): Boolean;
begin
  Result := False;
end;

function TKMNetServerLNet.GetIP(aHandle: Integer): string;
begin
  Result := '';
end;

end.
