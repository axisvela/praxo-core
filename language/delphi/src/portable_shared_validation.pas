unit portable_shared_validation;
{$mode objfpc}{$H+}

interface

uses
  fpjson, portable_shared_parse, portable_shared_schema, portable_shared_semantics;

function PraxoPortableSharedValidateDocument(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
function PraxoPortableSharedValidateText(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;

implementation

function PraxoPortableSharedValidateDocument(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
begin
  SetLength(Diagnostics, 0);
  Result := PraxoPortableSharedValidateSchema(Root, Diagnostics);
  if Result then
    Result := PraxoPortableSharedValidateSemantics(Root, HostAllowNoPolicy, Diagnostics);
end;

function PraxoPortableSharedValidateText(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Root: TJSONObject;
begin
  Result := False;
  if not PraxoPortableSharedParseText(Text, Root, Diagnostics) then
    Exit;
  try
    Result := PraxoPortableSharedValidateDocument(Root, HostAllowNoPolicy, Diagnostics);
  finally
    Root.Free;
  end;
end;

end.
