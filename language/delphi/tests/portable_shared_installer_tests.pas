unit portable_shared_installer_tests;
{$mode objfpc}{$H+}

interface

procedure RunPortableSharedHintsAndInstallerTests(const SpecRoot: UTF8String);

implementation

uses
  SysUtils, fpjson, portable_shared_parse, portable_shared_config,
  portable_shared_test_support;

var
  PlanEvents: UTF8String;
  PlanFailId: UTF8String;
  PlanMismatch: Boolean;
  InstallFail, ActivateFail: Boolean;
  InstallFailId: UTF8String;
  HintsFactoryCalls, ModelFallbackCalls: Integer;
  CapturedHints: TPraxoPortableSharedModelHints;

function RecordingPlan(const Id: UTF8String;
  Config: TJSONObject): TPraxoPortableSharedExtensionPlan;
begin
  PlanEvents := PlanEvents + 'plan:' + Id + ',';
  if Id = PlanFailId then
    raise Exception.Create('plan failed');
  Result.Id := Id;
  if PlanMismatch then
    Result.Id := 'other.extension.v1';
  Result.Version := '1.0.0';
  Result.Digest := 'sha256:test';
  SetLength(Result.Permissions, 0);
end;

function RecordingInstall(const Plan: TPraxoPortableSharedExtensionPlan): Boolean;
begin
  PlanEvents := PlanEvents + 'install:' + Plan.Id + ',';
  Result := (not InstallFail) and (Plan.Id <> InstallFailId);
end;

function RecordingActivate(const Plan: TPraxoPortableSharedExtensionPlan): Boolean;
begin
  PlanEvents := PlanEvents + 'activate:' + Plan.Id + ',';
  Result := not ActivateFail;
end;

function RecordingCleanup(const Plan: TPraxoPortableSharedExtensionPlan): Boolean;
begin
  PlanEvents := PlanEvents + 'cleanup:' + Plan.Id + ',';
  Result := True;
end;

function CapturingModel(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoPortableSharedModelHints): TObject;
begin
  Inc(HintsFactoryCalls);
  CapturedHints := Hints;
  Result := TPortableObject.Create;
end;

function FallbackModel(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoPortableSharedModelHints): TObject;
begin
  Inc(ModelFallbackCalls);
  Result := TPortableObject.Create;
end;

procedure ResetInstaller;
begin
  PlanEvents := '';
  PlanFailId := '';
  PlanMismatch := False;
  InstallFail := False;
  ActivateFail := False;
  InstallFailId := '';
  HintsFactoryCalls := 0;
  ModelFallbackCalls := 0;
  CapturedHints.BaseUrl := '';
  CapturedHints.CredentialEnv := '';
  CapturedHints.TimeoutMs := 0;
  CapturedHints.HasBaseUrl := False;
  CapturedHints.HasCredentialEnv := False;
  CapturedHints.HasTimeout := False;
end;

procedure TestModelHintsForwarded(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'example.catalog-read.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  Bindings.ModelWithHints := @CapturingModel;
  Bindings.Model := @FallbackModel;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'hints load');
  Check(HintsFactoryCalls = 1, 'hints factory called');
  Check(ModelFallbackCalls = 0, 'hints factory replaces fallback');
  Check(CapturedHints.HasBaseUrl and
    (CapturedHints.BaseUrl = 'https://models.example.com/v1'),
    'forwarded base url hint');
  Check(CapturedHints.HasCredentialEnv and
    (CapturedHints.CredentialEnv = 'PRAXO_API_KEY'),
    'forwarded credential env hint');
  Check(CapturedHints.HasTimeout and (CapturedHints.TimeoutMs = 30000),
    'forwarded timeout hint');
  ReleaseLoaded(Loaded);
end;

procedure TestInstallerOrder(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text, Expected: UTF8String;
begin
  Expected := 'plan:middleware.pii-redaction.v1,' +
    'plan:memory.vector.v1,' +
    'install:middleware.pii-redaction.v1,' +
    'activate:middleware.pii-redaction.v1,' +
    'install:memory.vector.v1,' +
    'activate:memory.vector.v1,';
  Text := ReadText(ProposalPath(SpecRoot, 'valid/with-extensions.json'));
  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'installer load');
  Check(Length(Diagnostics) = 0, 'installer diagnostics');
  Check(Length(Loaded.Extensions) = 2, 'installer resolves both');
  Check(PlanEvents = Expected, 'plan install activate order');
  ReleaseLoaded(Loaded);
end;

procedure TestInstallerRequiredOptional(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'valid/with-extensions.json'));

  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  PlanFailId := 'middleware.pii-redaction.v1';
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'required plan failure');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'semantics',
    'CONFIG_EXTENSION_UNSUPPORTED'), 'required plan diagnostic');

  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  PlanFailId := 'memory.vector.v1';
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'optional plan failure');
  Check((Length(Loaded.Extensions) = 1) and
    (Loaded.Extensions[0].Id = 'middleware.pii-redaction.v1'),
    'optional keeps required');
  Check((Length(Loaded.SkippedExtensions) = 1) and
    (Loaded.SkippedExtensions[0].Id = 'memory.vector.v1'),
    'optional records skipped');
  Check(PlanEvents = 'plan:middleware.pii-redaction.v1,' +
    'plan:memory.vector.v1,' +
    'install:middleware.pii-redaction.v1,' +
    'activate:middleware.pii-redaction.v1,', 'optional installs only resolved');
  ReleaseLoaded(Loaded);

  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  PlanMismatch := True;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'plan id mismatch');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'binding',
    'CONFIG_EXTENSION_UNRESOLVED'), 'plan id mismatch diagnostic');

  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  InstallFail := True;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'install failure');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'binding',
    'CONFIG_EXTENSION_UNRESOLVED'), 'install failure diagnostic');

  FillBindings(Bindings, False, 0);
  Bindings.ExtensionPlan := @RecordingPlan;
  Bindings.ExtensionInstall := @RecordingInstall;
  Bindings.ExtensionActivate := @RecordingActivate;
  Bindings.ExtensionCleanup := @RecordingCleanup;
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  ResetInstaller;
  InstallFailId := 'memory.vector.v1';
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'cleanup failure load');
  Check(Pos('cleanup:middleware.pii-redaction.v1,', PlanEvents) > 0,
    'failed extension cleans up activated value');
end;

procedure RunPortableSharedHintsAndInstallerTests(const SpecRoot: UTF8String);
begin
  TestModelHintsForwarded(SpecRoot);
  TestInstallerOrder(SpecRoot);
  TestInstallerRequiredOptional(SpecRoot);
end;

end.
