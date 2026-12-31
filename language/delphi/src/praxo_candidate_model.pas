unit praxo_candidate_model;
{$mode objfpc}{$H+}

interface

uses fpjson, praxo_agent, praxo_candidate_types;

type
  TModelNode = class
  public
    Hook: TPraxoModelMiddlewareHook;
    Next: TPraxoModelInvoke;
    function Invoke(const Messages: TJSONArray;
      OnDelta: TPraxoAgentDeltaHook): TJSONObject;
  end;

  TModelBase = class
  public
    Host: TPraxoAgentHost;
    function Invoke(const Messages: TJSONArray;
      OnDelta: TPraxoAgentDeltaHook): TJSONObject;
  end;

  TModelChain = class
  private
    FBase: TModelBase;
    FNodes: array of TModelNode;
    FRoot: TPraxoModelInvoke;
  public
    constructor Create(Host: TPraxoAgentHost;
      const Options: TPraxoCandidateOptions);
    destructor Destroy; override;
    function Invoke(const Messages: TJSONArray;
      OnDelta: TPraxoAgentDeltaHook): TJSONObject;
  end;

implementation

uses SysUtils, praxo_lifecycle;

function TModelNode.Invoke(const Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook): TJSONObject;
begin
  Result := Hook(Messages, OnDelta, Next);
end;

function TModelBase.Invoke(const Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook): TJSONObject;
var Scope: TPraxoLifecycleScope;
begin
  Scope := TPraxoLifecycleScope.Create('model.attempt');
  try
  try
  if Assigned(OnDelta) then
    Result := Host.GenerateStream(Messages, OnDelta)
  else
    Result := Host.Generate(Messages);
  except on E: Exception do begin Scope.Fail(E, 'model.generate'); raise end end;
  finally Scope.Free end;
end;

constructor TModelChain.Create(Host: TPraxoAgentHost;
  const Options: TPraxoCandidateOptions);
var
  I: Integer;
  Node: TModelNode;
  Next: TPraxoModelInvoke;
begin
  FBase := TModelBase.Create;
  FBase.Host := Host;
  Next := @FBase.Invoke;
  SetLength(FNodes, Length(Options.ModelMiddleware));
  for I := High(Options.ModelMiddleware) downto Low(Options.ModelMiddleware) do
  begin
    Node := TModelNode.Create;
    Node.Hook := Options.ModelMiddleware[I];
    Node.Next := Next;
    FNodes[I] := Node;
    Next := @Node.Invoke;
  end;
  FRoot := Next;
end;

destructor TModelChain.Destroy;
var
  I: Integer;
begin
  for I := Low(FNodes) to High(FNodes) do
    FNodes[I].Free;
  FBase.Free;
  inherited Destroy;
end;

function TModelChain.Invoke(const Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook): TJSONObject;
begin
  Result := FRoot(Messages, OnDelta);
end;

end.
