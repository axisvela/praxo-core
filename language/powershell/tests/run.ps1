$ErrorActionPreference = 'Stop'

$dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue).Source
if (-not $dotnet) { $dotnet = 'C:\Program Files\dotnet\dotnet.exe' }
& $dotnet build (Join-Path $PSScriptRoot '../../csharp/Praxo.Core/Praxo.Core.csproj') -c Release --nologo -v quiet | Out-Null
& $dotnet build (Join-Path $PSScriptRoot '../Praxo.PowerShell/Praxo.PowerShell.csproj') -c Release --nologo -v quiet | Out-Null

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw "assertion failed: $Message"
    }
}

Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

$expectedVersion = (Get-Content (Join-Path $PSScriptRoot '../VERSION') -Raw).Trim()
$info = Get-PraxoCoreInfo
Assert-True ($info.Version -eq $expectedVersion) 'core version'
Assert-True ($info.SpecVersion -eq '0.5.0') 'spec version'

$specRegistry = New-PraxoToolRegistry
$specParameters = ConvertFrom-PraxoJson '{"type":"object","required":["value"]}'
$specTool = New-PraxoFuncTool -Name 'custom' -Description 'Custom tool' `
    -Parameters $specParameters -Risk 'read' -Invoke { param($arguments) $arguments['value'] }
Register-PraxoTool -Registry $specRegistry -Tool $specTool | Out-Null
$specs = $specRegistry.Specs()
Assert-True ($specs.Count -eq 1) 'tool spec provider count'
Assert-True ($specs[0].Name -eq 'custom' -and $specs[0].Risk -eq 'read') 'tool spec provider metadata'
Assert-True ($specs[0].Parameters['required'][0].ToString() -eq 'value') 'tool spec provider parameters'

$call = Get-PraxoToolCall '{"name":"echo","input":{"text":"hi"}}'
Assert-True ($call.Name -eq 'echo') 'toolcall name'
Assert-True ($call.Input['text'].ToString() -eq 'hi') 'toolcall input'
Assert-True ((Remove-PraxoToolCallMarkup 'a<tool_call name="echo">{"x":1}</tool_call>b') -eq 'ab') 'toolcall strip'

$schema = ConvertFrom-PraxoJson '{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}'
$errors = Test-PraxoJsonSchema -Schema $schema -Data ([System.Text.Json.Nodes.JsonObject]::new())
Assert-True ($errors.Count -eq 1) 'schema error count'
Assert-True ($errors[0].Path -eq '$.name') 'schema path'
$untypedSchema = [Praxo.Core.Json]::Parse('{"enum":["a",null,{"x":1},[1]]}')
Assert-True ((Test-PraxoJsonSchema -Schema $untypedSchema -Data ([Praxo.Core.Json]::Parse('"a"'))).Count -eq 0) 'schema untyped enum string'
Assert-True ((Test-PraxoJsonSchema -Schema $untypedSchema -Data ($null)).Count -eq 0) 'schema untyped enum null'
Assert-True ((Test-PraxoJsonSchema -Schema $untypedSchema -Data ([Praxo.Core.Json]::Parse('{"x":1.0}'))).Count -eq 0) 'schema untyped enum object'
Assert-True ((Test-PraxoJsonSchema -Schema $untypedSchema -Data ([Praxo.Core.Json]::Parse('[1.0]'))).Count -eq 0) 'schema untyped enum array'
Assert-True ((Test-PraxoJsonSchema -Schema $untypedSchema -Data ([Praxo.Core.Json]::Parse('"b"'))).Count -eq 1) 'schema untyped enum reject'
$numberEnumSchema = [Praxo.Core.Json]::Parse('{"type":"number","enum":[1]}')
Assert-True ((Test-PraxoJsonSchema -Schema $numberEnumSchema -Data ([Praxo.Core.Json]::Parse('1.0'))).Count -eq 0) 'schema numeric enum'
Assert-True ((Test-PraxoJsonSchema -Schema $numberEnumSchema -Data ([Praxo.Core.Json]::Parse('true'))).Count -eq 1) 'schema boolean enum reject'

$manifest = Get-PraxoPluginManifest '{"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":[],"permissions":{},"limits":{},"health":{},"isolation":"process"}'
Assert-True ($manifest.Id -eq 'com.example.echo') 'plugin manifest'

$store = New-PraxoMemoryStore
$record = New-PraxoMemoryRecord -Id 'm1' -Content 'Alpha' -CreatedAt '2026-01-01T00:00:00Z'
Add-PraxoMemoryRecord -Store $store -SessionId 's1' -Record $record
$found = Find-PraxoMemory -Store $store -SessionId 's1' -Query 'alpha' -Limit 10
Assert-True ($found.Count -eq 1) 'memory search'

Assert-True ((Get-PraxoStreamKinds).Count -eq 6) 'stream kinds'

$allowlist = New-PraxoCheckpointAllowlist
Register-PraxoCheckpointType -Allowlist $allowlist -TypeName 'spec.payload'
$payload = ConvertFrom-PraxoJson '{"value":"x"}'
$encoded = ConvertTo-PraxoCheckpoint -Allowlist $allowlist -TypeName 'spec.payload' -Value $payload
$decoded = ConvertFrom-PraxoCheckpoint -Allowlist $allowlist -Data $encoded
Assert-True ($decoded.AsObject()['value'].ToString() -eq 'x') 'checkpoint roundtrip'

$root = Join-Path ([System.IO.Path]::GetTempPath()) 'praxo-powershell-policy'
$grant = New-PraxoPathGrant -Root $root -Access 'readwrite'
$checker = New-PraxoPathChecker -Grants @($grant)
$decision = Test-PraxoPath -Checker $checker -Target (Join-Path $root 'a.txt') -Access 'read'
Assert-True ($decision.Allowed) 'path policy'

$messages = @(
    [Praxo.Core.Message]::Text('system', 'sys'),
    [Praxo.Core.Message]::Text('user', 'hello')
)
Assert-True ((Get-PraxoTokenEstimate -Messages $messages) -gt 0) 'token estimate'
$budget = New-PraxoContextBudget -MaxTokens 20 -KeepRecent 1
$compacted = Invoke-PraxoContextCompact -Budget $budget -Messages $messages
Assert-True ($compacted.Ok) 'context compact ok'

$redactor = New-PraxoPiiRedactor
$redacted = Invoke-PraxoPiiRedaction -Redactor $redactor -Text 'mail me at a@example.com'
Assert-True ($redacted -match '\[REDACTED:email\]') 'pii redaction'

$model = New-PraxoStaticModel -Content 'hello'
$options = New-PraxoAgentOptions -Model $model
$agent = New-PraxoAgent -Options $options
$session = New-PraxoSession -Id 'demo'
$result = Invoke-PraxoAgent -Agent $agent -Session $session -Prompt 'hello'
Assert-True ($result.Output -eq 'hello') 'agent output'
Assert-True ($result.Steps -eq 1) 'agent steps'

$defaultOptions = New-PraxoAgentOptions -Model $model
Assert-True (-not $defaultOptions.RequirePolicy) 'require policy default false'
Assert-True (-not $defaultOptions.RequireToolScope) 'require tool scope default false'

$guardedOptions = New-PraxoAgentOptions -Model $model
$guardedOptions.RequirePolicy = $true
$requirePolicyThrown = $false
try {
    New-PraxoAgent -Options $guardedOptions | Out-Null
} catch {
    $requirePolicyThrown = $true
    Assert-True ($_.Exception.Message -match 'require policy') 'require policy guard message'
}
Assert-True $requirePolicyThrown 'require policy guard'

$guardedOptions = New-PraxoAgentOptions -Model $model
$guardedOptions.RequireToolScope = $true
$requireScopeThrown = $false
try {
    New-PraxoAgent -Options $guardedOptions | Out-Null
} catch {
    $requireScopeThrown = $true
    Assert-True ($_.Exception.Message -match 'require tool scope') 'require tool scope guard message'
}
Assert-True $requireScopeThrown 'require tool scope guard'

$assembly = (Get-PraxoCoreInfo).Assembly
Add-Type -TypeDefinition @'
#nullable enable
using Praxo.Core;
public sealed class PraxoAllowAllPolicy : IPolicyHook
{
    public Decision Authorize(Action action) => Decision.Allow("ok");
}
public sealed class PraxoNullDecisionPolicy : IPolicyHook
{
    public Decision Authorize(Action action) => null!;
}
public sealed class PraxoThrowingPolicy : IPolicyHook
{
    public Decision Authorize(Action action) => throw new System.InvalidOperationException("backend unavailable");
}
'@ -ReferencedAssemblies $assembly -CompilerOptions "/nowarn:1701"

$policyOptions = New-PraxoAgentOptions -Model $model
$policyOptions.RequirePolicy = $true
$policyOptions.Policy = [PraxoAllowAllPolicy]::new()
$policyAgent = New-PraxoAgent -Options $policyOptions
$policySession = New-PraxoSession -Id 'guarded-policy'
$policyResult = Invoke-PraxoAgent -Agent $policyAgent -Session $policySession -Prompt 'hello'
Assert-True ($policyResult.Output -eq 'hello') 'require policy accepts configured policy'

foreach ($case in @(
    @{ Name = 'null'; Policy = [PraxoNullDecisionPolicy]::new() },
    @{ Name = 'throw'; Policy = [PraxoThrowingPolicy]::new() }
)) {
    $malformedOptions = New-PraxoAgentOptions -Model $model
    $malformedOptions.RequirePolicy = $true
    $malformedOptions.Policy = $case.Policy
    $malformedAgent = New-PraxoAgent -Options $malformedOptions
    $malformedCode = ''
    try {
        Invoke-PraxoAgent -Agent $malformedAgent -Session (New-PraxoSession -Id "malformed-$($case.Name)") -Prompt 'hello' | Out-Null
    } catch {
        $base = $_.Exception.GetBaseException()
        if ($base -is [Praxo.Core.PraxoException]) { $malformedCode = $base.Code }
    }
    Assert-True ($malformedCode -eq 'POLICY_ERROR') "$($case.Name) policy decision classified"
}

$scopeOptions = New-PraxoAgentOptions -Model $model
$scopeOptions.RequireToolScope = $true
$scopeOptions.AllowedTools.Add('echo')
$scopeAgent = New-PraxoAgent -Options $scopeOptions
$scopeSession = New-PraxoSession -Id 'guarded-scope'
$scopeResult = Invoke-PraxoAgent -Agent $scopeAgent -Session $scopeSession -Prompt 'hello'
Assert-True ($scopeResult.Output -eq 'hello') 'require tool scope accepts configured scope'

$references = @(
    $assembly,
    [System.Text.Json.Nodes.JsonNode].Assembly.Location,
    [System.Collections.Generic.List[object]].Assembly.Location,
    'System.Collections'
)
Add-Type -TypeDefinition @'
#nullable enable
using System.Text.Json.Nodes;
using Praxo.Core;

public sealed class PraxoHitlFixtureModel : IModel
{
    public bool EchoTool { get; set; }

    public Response Generate(Request request)
    {
        var last = request.Messages[request.Messages.Count - 1];
        if (last.Role == Roles.Tool)
        {
            return new Response
            {
                Message = Message.Assistant(EchoTool ? (last.Content ?? "") : "done"),
            };
        }
        return new Response
        {
            Message = Message.Assistant("", new[]
            {
                new ToolCall
                {
                    Id = "write-note-1",
                    Name = "write_note",
                    Arguments = new JsonObject
                    {
                        ["text"] = "hello",
                        ["visibility"] = "public",
                    },
                },
            }),
        };
    }
}

public sealed class PraxoHitlWriteTool : ITool
{
    public int Calls { get; private set; }

    public string Name => "write_note";

    public string Description => "Write a short note with the requested visibility.";

    public JsonNode? Invoke(JsonObject arguments)
    {
        Calls += 1;
        return JsonValue.Create("written");
    }
}

public sealed class PraxoHitlFixedDecision : IInterruptHandler
{
    private readonly InterruptDecision _decision;

    public PraxoHitlFixedDecision(InterruptDecision decision)
    {
        _decision = decision;
    }

    public InterruptDecision Decide(Interrupt interrupt) => _decision;
}

public sealed class PraxoHitlPolicy : IPolicyHook
{
    public int AuthorizeCalls { get; private set; }

    public string LastVisibility { get; private set; } = "";

    public Decision Authorize(Action action)
    {
        if (action.Kind == "model.generate")
        {
            return Decision.Allow("model generation");
        }
        if (action.Kind == "tool.invoke")
        {
            var visibility = action.Arguments?["visibility"]?.GetValue<string>();
            AuthorizeCalls += 1;
            LastVisibility = visibility ?? "";
            return action.ToolName == "write_note" && visibility == "public"
                ? Decision.Allow("only public notes are permitted")
                : Decision.Deny("only public notes are permitted");
        }
        return Decision.Deny("unsupported action");
    }
}
'@ -ReferencedAssemblies $references -CompilerOptions "/nowarn:1701"

function Invoke-HitlScenario {
    param(
        $Decision,
        [scriptblock]$Approve,
        [switch]$EchoTool
    )
    $tool = [PraxoHitlWriteTool]::new()
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool $tool | Out-Null
    $model = [PraxoHitlFixtureModel]::new()
    $model.EchoTool = $EchoTool.IsPresent
    $options = New-PraxoAgentOptions -Model $model
    $options.Tools = $registry
    $options.MaxSteps = 3
    $options.AllowedTools.Add('write_note')
    $policy = [PraxoHitlPolicy]::new()
    $options.Policy = $policy
    Add-PraxoInterruptTool -Options $options -Name 'write_note' | Out-Null
    if ($null -ne $Decision) {
        $options.OnInterruptDecision = [PraxoHitlFixedDecision]::new($Decision)
    }
    if ($Approve) {
        $options.OnInterrupt = New-PraxoInterruptApproval -Handler $Approve
    }
    $agent = New-PraxoAgent -Options $options
    $session = New-PraxoSession -Id 'hitl'
    try {
        $result = Invoke-PraxoAgent -Agent $agent -Session $session -Prompt 'Write a note.'
        [pscustomobject]@{
            Output = $result.Output
            Code = ''
            Effects = $tool.Calls
            Message = ''
            AuthCalls = $policy.AuthorizeCalls
            LastVisibility = $policy.LastVisibility
        }
    }
    catch [Praxo.Core.PraxoException] {
        $cause = $_.Exception.GetBaseException()
        [pscustomobject]@{
            Output = ''
            Code = $cause.Code
            Effects = $tool.Calls
            Message = $cause.Message
            AuthCalls = $policy.AuthorizeCalls
            LastVisibility = $policy.LastVisibility
        }
    }
}

$approve = Invoke-HitlScenario -Decision (New-PraxoInterruptDecision -Action 'approve')
Assert-True ($approve.Code -eq '' -and $approve.Output -eq 'done' -and $approve.Effects -eq 1) 'hitl approve'

$edit = Invoke-HitlScenario -Decision (New-PraxoInterruptDecision -Action 'edit' -Arguments @{
    text = 'hello'
    visibility = 'private'
})
Assert-True ($edit.Code -eq 'AGENT_POLICY_DENIED') 'hitl edit reauthorization'
Assert-True ($edit.Effects -eq 0) 'hitl edit effects'

$reject = Invoke-HitlScenario -Decision (New-PraxoInterruptDecision -Action 'reject' -Reason 'denied by reviewer')
Assert-True ($reject.Code -eq 'AGENT_APPROVAL_DENIED') 'hitl reject'
Assert-True ($reject.Message -match 'denied by reviewer') 'hitl reject reason'
Assert-True ($reject.Effects -eq 0) 'hitl reject effects'

$respond = Invoke-HitlScenario -EchoTool -Decision (New-PraxoInterruptDecision -Action 'respond' -Response 'cached')
Assert-True ($respond.Code -eq '' -and $respond.Output -eq '"cached"') 'hitl respond'
Assert-True ($respond.Effects -eq 0) 'hitl respond effects'

$unhandled = Invoke-HitlScenario
Assert-True ($unhandled.Code -eq 'AGENT_INTERRUPT_UNHANDLED') 'hitl unhandled'
Assert-True ($unhandled.Effects -eq 0) 'hitl unhandled effects'

$invalid = Invoke-HitlScenario -Decision (New-PraxoInterruptDecision -Action 'edit')
Assert-True ($invalid.Code -eq 'AGENT_INTERRUPT_DECISION_INVALID') 'hitl invalid edit'
Assert-True ($invalid.Effects -eq 0) 'hitl invalid effects'

$invalidAction = [Praxo.Core.InterruptDecision]::new()
$invalidAction.Action = 'bogus'
$invalidDecision = Invoke-HitlScenario -Decision $invalidAction
Assert-True ($invalidDecision.Code -eq 'AGENT_INTERRUPT_DECISION_INVALID') 'hitl invalid action'

$denied = Invoke-HitlScenario -Approve { param($interrupt) $false }
Assert-True ($denied.Code -eq 'AGENT_APPROVAL_DENIED') 'hitl approval denied'
Assert-True ($denied.Effects -eq 0) 'hitl approval denied effects'

$approved = Invoke-HitlScenario -Approve { param($interrupt) $true }
Assert-True ($approved.Code -eq '' -and $approved.Output -eq 'done' -and $approved.Effects -eq 1) 'hitl approval'

$script:harmovelaCalls = [System.Collections.Generic.List[object]]::new()
$harmovelaTransport = {
    param($request)
    $script:harmovelaCalls.Add($request)
    $response = [Praxo.Core.HarmovelaHttpResponse]::new()
    $response.StatusCode = 201
    $response.Body = ''
    $response
}
$harmovelaOptions = New-PraxoHarmovelaSinkOptions -BaseUrl 'http://harmovela.test/aep/api/'
$harmovelaSink = New-PraxoHarmovelaSink -Options $harmovelaOptions -Transport $harmovelaTransport
$harmovelaEvent = [Praxo.Core.Event]::new('tool.call', 's1')
$harmovelaEvent.RunId = 'run-123'
$harmovelaEvent.At = '2026-11-10T07:00:00Z'
$harmovelaEvent.Data = [System.Text.Json.Nodes.JsonObject]::new()
$harmovelaEvent.Data['name'] = 'echo'
Send-PraxoHarmovelaEvent -Sink $harmovelaSink -Event $harmovelaEvent
Assert-True ($script:harmovelaCalls.Count -eq 1) 'harmovela single request'
$request = $script:harmovelaCalls[0]
Assert-True ($request.Method -eq 'POST') 'harmovela method'
Assert-True ($request.Url -eq 'http://harmovela.test/aep/api/events') 'harmovela path'
Assert-True ($request.Headers['content-type'] -eq 'application/json') 'harmovela content type'
$envelope = ConvertFrom-PraxoJson $request.Body
Assert-True ($envelope['spec_version'].ToString() -eq '0.2') 'harmovela spec'
Assert-True ($envelope['id'].ToString() -eq 'run-123-1794294000000000000') 'harmovela id'
Assert-True ($envelope['type'].ToString() -eq 'tool.call') 'harmovela type'
Assert-True ($envelope['source'].ToString() -eq 'praxo-core') 'harmovela source'
Assert-True ($envelope['created_at'].ToString() -eq '2026-11-10T07:00:00.000000000Z') 'harmovela created_at'
Assert-True ($envelope['payload']['name'].ToString() -eq 'echo') 'harmovela payload data'
Assert-True ($envelope['payload']['session_id'].ToString() -eq 's1') 'harmovela payload session'
Assert-True ($envelope['payload']['run_id'].ToString() -eq 'run-123') 'harmovela payload run'

$script:harmovelaCalls.Clear()
$customOptions = New-PraxoHarmovelaSinkOptions -BaseUrl 'http://harmovela.test' -Source 'custom' -SpecVersion '0.3'
$customSink = New-PraxoHarmovelaSink -Options $customOptions -Transport $harmovelaTransport
$mergedEvent = [Praxo.Core.Event]::new('tool.call', 's1')
$mergedEvent.At = '2026-11-10T07:00:00Z'
$mergedData = [System.Text.Json.Nodes.JsonObject]::new()
$mergedData['name'] = 'echo'
$mergedData['session_id'] = 'event-side'
$mergedData['run_id'] = 'old'
$mergedEvent.Data = $mergedData
Send-PraxoHarmovelaEvent -Sink $customSink -Event $mergedEvent
$mergedEnvelope = ConvertFrom-PraxoJson $script:harmovelaCalls[0].Body
Assert-True ($mergedEnvelope['source'].ToString() -eq 'custom') 'harmovela custom source'
Assert-True ($mergedEnvelope['spec_version'].ToString() -eq '0.3') 'harmovela custom spec'
Assert-True ($mergedEnvelope['id'].ToString().StartsWith('s1-')) 'harmovela session id'
Assert-True ($mergedEnvelope['payload']['session_id'].ToString() -eq 's1') 'harmovela session override'
Assert-True ($mergedEnvelope['payload']['run_id'].ToString() -eq 'old') 'harmovela data run retained'

foreach ($status in @(200, 201, 204, 299)) {
    $acceptedTransport = {
        param($request)
        $response = [Praxo.Core.HarmovelaHttpResponse]::new()
        $response.StatusCode = $status
        $response
    }.GetNewClosure()
    $acceptedSink = New-PraxoHarmovelaSink -Options $harmovelaOptions -Transport $acceptedTransport
    Send-PraxoHarmovelaEvent -Sink $acceptedSink -Event $harmovelaEvent
}

$failingBody = 'service down ' * 100
$failingTransport = {
    param($request)
    $response = [Praxo.Core.HarmovelaHttpResponse]::new()
    $response.StatusCode = 503
    $response.Body = $failingBody
    $response
}.GetNewClosure()
$failingSink = New-PraxoHarmovelaSink -Options $harmovelaOptions -Transport $failingTransport
$thrown = $false
try {
    Send-PraxoHarmovelaEvent -Sink $failingSink -Event $harmovelaEvent
} catch {
    $thrown = $true
    $message = $_.Exception.Message
    Assert-True ($message -match '503') 'harmovela error status'
    Assert-True ($message -match 'service down') 'harmovela error body'
    Assert-True ($message.Length -le 600) 'harmovela bounded error'
}
Assert-True $thrown 'harmovela non-2xx fails'

$mcpRejected = $false
try {
    New-PraxoMcpHttpTransport -Endpoint 'http://example.com/mcp' | Out-Null
} catch {
    $mcpRejected = $true
}
Assert-True $mcpRejected 'mcp remote plain HTTP rejected'

$script:otelCalls = [System.Collections.Generic.List[object]]::new()
$otelTransport = {
    param($request)
    $script:otelCalls.Add($request)
    $response = [Praxo.Core.OtelHttpResponse]::new()
    $response.StatusCode = 200
    $response.Body = ''
    $response
}
$otelOptions = New-PraxoOtelSinkOptions -Endpoint 'http://otel.test/v1/traces' `
    -ServiceName 'praxo-test' -AllowedDataKeys @('name') -IncludeCorrelationIds
$otelSink = New-PraxoOtelSink -Options $otelOptions -Transport $otelTransport
$otelEvent = [Praxo.Core.Event]::new('tool.call', 's1')
$otelEvent.RunId = 'run-123'
$otelEvent.At = '2026-11-10T07:00:00Z'
$otelData = [System.Text.Json.Nodes.JsonObject]::new()
$otelData['name'] = 'echo'
$otelData['secret'] = 'hidden'
$otelEvent.Data = $otelData
Send-PraxoOtelEvent -Sink $otelSink -Event $otelEvent
Assert-True ($script:otelCalls.Count -eq 1) 'otel single request'
$otelRequest = $script:otelCalls[0]
Assert-True ($otelRequest.Method -eq 'POST') 'otel method'
Assert-True ($otelRequest.Url -eq 'http://otel.test/v1/traces') 'otel url'
Assert-True ($otelRequest.Headers['content-type'] -eq 'application/json') 'otel content type'
$otelPayload = ConvertFrom-PraxoJson $otelRequest.Body
$otelResourceSpan = $otelPayload['resourceSpans'][0]
$otelResourceAttributes = $otelResourceSpan['resource']['attributes']
Assert-True ($otelResourceAttributes[0]['key'].ToString() -eq 'service.name') 'otel service key'
Assert-True ($otelResourceAttributes[0]['value']['stringValue'].ToString() -eq 'praxo-test') 'otel service name'
$otelSpan = $otelResourceSpan['scopeSpans'][0]['spans'][0]
Assert-True ($otelSpan['name'].ToString() -eq 'praxo.tool.call') 'otel span name'
Assert-True ($otelSpan['traceId'].ToString().Length -eq 32) 'otel trace id'
Assert-True ($otelSpan['spanId'].ToString().Length -eq 16) 'otel span id'
$otelSpanAttributes = @{}
foreach ($attribute in $otelSpan['attributes']) {
    $otelSpanAttributes[$attribute['key'].ToString()] =
        $attribute['value']['stringValue'].ToString()
}
Assert-True ($otelSpanAttributes['praxo.event.type'] -eq 'tool.call') 'otel event type'
Assert-True ($otelSpanAttributes['praxo.session.id'] -eq 's1') 'otel session'
Assert-True ($otelSpanAttributes['praxo.run.id'] -eq 'run-123') 'otel run'
Assert-True ($otelSpanAttributes['praxo.event.data.name'] -eq 'echo') 'otel allowed data'
Assert-True (-not $otelSpanAttributes.ContainsKey('praxo.event.data.secret')) 'otel data excluded'
$defaultOtelOptions = New-PraxoOtelSinkOptions -Endpoint 'http://otel.test/v1/traces' -AllowedDataKeys @('name')
$defaultOtelSink = New-PraxoOtelSink -Options $defaultOtelOptions -Transport $otelTransport
Send-PraxoOtelEvent -Sink $defaultOtelSink -Event $otelEvent
$defaultOtelPayload = ConvertFrom-PraxoJson $script:otelCalls[$script:otelCalls.Count - 1].Body
$defaultOtelSpan = $defaultOtelPayload['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
$defaultKeys = @($defaultOtelSpan['attributes'] | ForEach-Object { $_['key'].ToString() })
Assert-True (-not ($defaultKeys -contains 'praxo.session.id') -and -not ($defaultKeys -contains 'praxo.run.id')) 'otel correlation ids omitted by default'

$otelFailingSink = New-PraxoOtelSink -Options $otelOptions -Transport {
    param($request)
    $response = [Praxo.Core.OtelHttpResponse]::new()
    $response.StatusCode = 503
    $response.Body = 'down'
    $response
}
$otelThrown = $false
try {
    Send-PraxoOtelEvent -Sink $otelFailingSink -Event $otelEvent
} catch {
    $otelThrown = $true
    Assert-True ($_.Exception.Message -match '503') 'otel error status'
}
Assert-True $otelThrown 'otel non-2xx fails'

$script:otelMetricCalls = [System.Collections.Generic.List[object]]::new()
$otelMetricTransport = {
    param($request)
    $script:otelMetricCalls.Add($request)
    $response = [Praxo.Core.OtelHttpResponse]::new()
    $response.StatusCode = 200
    $response.Body = ''
    $response
}
$defaultOtelMetricsOptions = New-PraxoOtelMetricsOptions
Assert-True ($defaultOtelMetricsOptions.Endpoint -eq 'http://127.0.0.1:4318/v1/metrics') 'otel metrics default endpoint'
$otelMetricsOptions = New-PraxoOtelMetricsOptions -Endpoint 'http://otel.test/v1/metrics' `
    -ServiceName 'praxo-test'
$otelMetrics = New-PraxoOtelMetrics -Options $otelMetricsOptions -Transport $otelMetricTransport
Send-PraxoOtelFailureMetric -Metrics $otelMetrics -Labels @{
    code = 'AGENT_MAX_STEPS'
    category = 'resource'
    operation = 'run.execute'
}
Assert-True ($script:otelMetricCalls.Count -eq 1) 'otel metrics single request'
$otelMetricRequest = $script:otelMetricCalls[0]
Assert-True ($otelMetricRequest.Method -eq 'POST') 'otel metrics method'
Assert-True ($otelMetricRequest.Url -eq 'http://otel.test/v1/metrics') 'otel metrics url'
Assert-True ($otelMetricRequest.Headers['content-type'] -eq 'application/json') 'otel metrics content type'
$otelMetricPayload = ConvertFrom-PraxoJson $otelMetricRequest.Body
$otelMetric = $otelMetricPayload['resourceMetrics'][0]['scopeMetrics'][0]['metrics'][0]
Assert-True ($otelMetric['name'].ToString() -eq 'praxo.execution.failures') 'otel metrics name'
Assert-True ($otelMetric['unit'].ToString() -eq '{failure}') 'otel metrics unit'
Assert-True ($otelMetric['sum']['aggregationTemporality'].ToString() -eq '2') 'otel metrics temporality'
Assert-True ($otelMetric['sum']['isMonotonic'].ToJsonString() -eq 'true') 'otel metrics monotonic'
$otelMetricPoint = $otelMetric['sum']['dataPoints'][0]
Assert-True ($otelMetricPoint['asInt'].ToString() -eq '1') 'otel metrics asInt'
Assert-True ($otelMetricPoint['startTimeUnixNano'].ToString().Length -eq 19) 'otel metrics start time'
Assert-True ($otelMetricPoint['timeUnixNano'].ToString().Length -eq 19) 'otel metrics time'
$otelMetricLabels = @{}
foreach ($attribute in $otelMetricPoint['attributes']) {
    $otelMetricLabels[$attribute['key'].ToString()] = $attribute['value']['stringValue'].ToString()
}
Assert-True ($otelMetricLabels.Count -eq 3) 'otel metrics bounded labels'
Assert-True ($otelMetricLabels['code'] -eq 'AGENT_MAX_STEPS') 'otel metrics code label'
Assert-True ($otelMetricLabels['category'] -eq 'resource') 'otel metrics category label'
Assert-True ($otelMetricLabels['operation'] -eq 'run.execute') 'otel metrics operation label'
$metricCallsBefore = $script:otelMetricCalls.Count
$metricLabelsRejected = $false
try {
    Send-PraxoOtelFailureMetric -Metrics $otelMetrics -Labels @{
        code = 'AGENT_MAX_STEPS'
        category = 'resource'
        operation = 'run.execute'
        run_id = 'run-123'
    }
} catch {
    $metricLabelsRejected = $true
    $metricError = $_.Exception.GetBaseException()
    Assert-True ($metricError.Code -eq 'AGENT_INVALID_OPTIONS') 'otel metrics rejects extra labels'
}
Assert-True $metricLabelsRejected 'otel metrics invalid labels fail'
Assert-True ($script:otelMetricCalls.Count -eq $metricCallsBefore) 'otel metrics rejected before transport'
$otelFailingMetrics = New-PraxoOtelMetrics -Options $otelMetricsOptions -Transport {
    param($request)
    $response = [Praxo.Core.OtelHttpResponse]::new()
    $response.StatusCode = 503
    $response.Body = 'down'
    $response
}
$metricHttpRejected = $false
try {
    Send-PraxoOtelFailureMetric -Metrics $otelFailingMetrics -Labels @{
        code = 'AGENT_MAX_STEPS'
        category = 'resource'
        operation = 'run.execute'
    }
} catch {
    $metricHttpRejected = $true
    $metricHttpError = $_.Exception.GetBaseException()
    Assert-True ($metricHttpError.Code -eq 'OTEL_HTTP') 'otel metrics non-2xx fails'
    Assert-True ($metricHttpError.Message -match '503') 'otel metrics error status'
}
Assert-True $metricHttpRejected 'otel metrics non-2xx throws'

$document = New-PraxoDocument -Id 'doc-1' -Content 'hello:3' `
    -Metadata @{ source = 'test' } -Score 0.5
Assert-True ($document.Id -eq 'doc-1') 'retriever document id'
Assert-True ($document.Metadata['source'] -eq 'test') 'retriever document metadata'
$retriever = New-PraxoFuncRetriever -Retrieve {
    param($query, $limit)
    @(New-PraxoDocument -Id 'doc-1' -Content "${query}:${limit}" `
        -Metadata @{ source = 'test' } -Score 0.5)
}
$documents = Invoke-PraxoRetrieve -Retriever $retriever -Query 'hello' -Limit 3
Assert-True ($documents.Count -eq 1) 'retriever count'
Assert-True ($documents[0].Id -eq 'doc-1') 'retriever id'
Assert-True ($documents[0].Content -eq 'hello:3') 'retriever content'
Assert-True ($documents[0].Metadata['source'] -eq 'test') 'retriever metadata'
Assert-True ($documents[0].Score -eq 0.5) 'retriever score'

$subagentRequest = New-PraxoSubagentRequest -ParentSessionId 'parent' `
    -AgentId 'child' -Prompt 'do work' -Mode 'fork' `
    -Context @{ key = 'value' } `
    -History @([Praxo.Core.Message]::Text('user', 'go'))
Assert-True ($subagentRequest.Context['key'] -eq 'value') 'delegation context'
Assert-True ($subagentRequest.History.Count -eq 1) 'delegation history'
$subagentTask = Invoke-PraxoSubagent -Request $subagentRequest -Runner {
    param($request)
    $result = [Praxo.Core.Delegation.SubagentResult]::new()
    $result.TaskId = 'task-1'
    $result.AgentId = $request.AgentId
    $result.Output = 'done'
    $result
}
Assert-True ($subagentTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'delegation completed'
Assert-True ($subagentTask.Output -eq 'done') 'delegation output'
Assert-True ($subagentTask.ParentSessionId -eq 'parent') 'delegation parent'
Assert-True ($subagentTask.AgentId -eq 'child') 'delegation agent'
Assert-True ($subagentTask.Mode -eq [Praxo.Core.Delegation.SubagentMode]::Fork) 'delegation mode'

$subagentFailed = Invoke-PraxoSubagent -Request $subagentRequest -Runner {
    param($request)
    throw 'boom'
}
Assert-True ($subagentFailed.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) 'delegation failed'
Assert-True ($subagentFailed.Error -match 'boom') 'delegation failure detail'

$invalidRequest = [Praxo.Core.Delegation.SubagentRequest]::new()
$invalidRequest.AgentId = 'child'
$invalidThrown = $false
try {
    Invoke-PraxoSubagent -Request $invalidRequest -Runner {
        param($request)
        'never'
    }
} catch {
    $invalidThrown = $true
}
Assert-True $invalidThrown 'delegation rejects missing parent session'

Add-Type -TypeDefinition @'
#nullable enable
using System;
using System.Collections.Generic;
using System.Text.Json.Nodes;
using System.Threading;
using Praxo.Core;

public sealed class PraxoCaptureToolsModel : IModel
{
    public List<string> Tools { get; } = new();
    public List<Message> Messages { get; } = new();

    public Response Generate(Request request)
    {
        Tools.Clear();
        foreach (var tool in request.Tools)
        {
            Tools.Add(tool.Name);
        }
        Messages.Clear();
        foreach (var message in request.Messages)
        {
            Messages.Add(message);
        }
        return new Response { Message = Message.Assistant("done") };
    }
}

public sealed class PraxoExecModel : IModel
{
    private int _step;

    public JsonObject? ObservedArguments { get; private set; }

    public string? ObservedToolId { get; private set; }

    public Response Generate(Request request)
    {
        _step++;
        if (_step == 1)
        {
            return new Response
            {
                Message = Message.Assistant("", new ToolCall[]
                {
                    new ToolCall
                    {
                        Id = "call-1",
                        Name = "echo",
                        Arguments = new JsonObject { ["value"] = "original" },
                    },
                }),
            };
        }
        foreach (var message in request.Messages)
        {
            if (message.Role == Roles.Assistant && message.ToolCalls.Count > 0)
            {
                ObservedArguments = (JsonObject)message.ToolCalls[0].Arguments.DeepClone();
            }
            if (message.Role == Roles.Tool)
            {
                ObservedToolId = message.ToolId;
            }
        }
        return new Response { Message = Message.Assistant("final") };
    }
}

public sealed class PraxoStreamModel : IModel, IStreamingModel
{
    public List<string> Order { get; } = new();

    public Response Generate(Request request)
    {
        Order.Add("model");
        return new Response { Message = Message.Assistant("nonstream") };
    }

    public Response GenerateStream(Request request, Action<string> onDelta)
    {
        Order.Add("model");
        onDelta("he");
        onDelta("llo");
        return new Response { Message = Message.Assistant("streamed") };
    }
}

public static class PraxoModelMiddlewareFixtures
{
    public static ModelMiddleware Outer(List<string> order)
    {
        return next => request =>
        {
            order.Add("outer-before");
            var response = next(request);
            order.Add("outer-after");
            return response;
        };
    }

    public static ModelMiddleware Inner(List<string> order)
    {
        return next => request =>
        {
            order.Add("inner-before");
            var response = next(request);
            order.Add("inner-after");
            return response;
        };
    }
}

public sealed class PraxoTwoCallModel : IModel
{
    private int _step;

    public Response Generate(Request request)
    {
        _step++;
        if (_step == 1)
        {
            return new Response
            {
                Message = Message.Assistant("", new ToolCall[]
                {
                    new ToolCall { Id = "c1", Name = "boom", Arguments = new JsonObject() },
                    new ToolCall { Id = "c2", Name = "ok", Arguments = new JsonObject() },
                }),
            };
        }
        return new Response { Message = Message.Assistant("final") };
    }
}

public sealed class PraxoCancelToolModel : IModel
{
    private int _step;

    public Response Generate(Request request)
    {
        _step++;
        if (_step == 1)
        {
            return new Response
            {
                Message = Message.Assistant("", new ToolCall[]
                {
                    new ToolCall { Id = "c1", Name = "cancel", Arguments = new JsonObject() },
                    new ToolCall { Id = "c2", Name = "effect", Arguments = new JsonObject() },
                }),
            };
        }
        return new Response { Message = Message.Assistant("done") };
    }
}

public sealed class PraxoAcceptTool : ITool
{
    public PraxoAcceptTool(string name)
    {
        Name = name;
    }

    public string Name { get; }
    public string Description => Name;
    public int Calls { get; private set; }
    public bool Throw { get; set; }
    public JsonObject? LastArguments { get; private set; }

    public JsonNode? Invoke(JsonObject arguments)
    {
        Calls++;
        LastArguments = (JsonObject)arguments.DeepClone();
        if (Throw)
        {
            throw new InvalidOperationException("tool failed");
        }
        return JsonValue.Create(Name);
    }
}

public sealed class PraxoVersionedTool : ITool
{
    public PraxoVersionedTool(string name, string description)
    {
        Name = name;
        Description = description;
    }

    public string Name { get; }
    public string Description { get; }
    public int Calls { get; private set; }

    public JsonNode? Invoke(JsonObject arguments)
    {
        Calls++;
        return JsonValue.Create(Description);
    }
}

public sealed class PraxoBindingCheckModel : IModel
{
    private int _step;

    public List<string> Advertised { get; } = new();

    public Response Generate(Request request)
    {
        _step++;
        if (_step > 1)
        {
            return new Response { Message = Message.Assistant("done") };
        }
        Advertised.Clear();
        foreach (var tool in request.Tools)
        {
            Advertised.Add($"{tool.Name}:{tool.Description}");
        }
        return new Response
        {
            Message = Message.Assistant("", new ToolCall[]
            {
                new ToolCall { Id = "bind-1", Name = "echo", Arguments = new JsonObject() },
            }),
        };
    }
}

public sealed class PraxoCancelTool : ITool
{
    private readonly CancellationTokenSource _source;

    public PraxoCancelTool(CancellationTokenSource source)
    {
        _source = source;
    }

    public string Name => "cancel";

    public string Description => "cancel";

    public JsonNode? Invoke(JsonObject arguments)
    {
        _source.Cancel();
        return new JsonObject();
    }
}

public sealed class PraxoPatchMiddleware : IMiddleware
{
    public void BeforeTool(MiddlewareToolCall call)
    {
        call.Call.Arguments = new JsonObject { ["value"] = "edited" };
    }
}

public sealed class PraxoAfterToolRecorder : IMiddleware
{
    public List<string> Names { get; } = new();

    public void AfterTool(MiddlewareToolCall call, ToolResult result)
    {
        Names.Add(call.Call.Name);
    }
}

public sealed class PraxoRecordingSink : IEventSink
{
    public List<string> Types { get; } = new();

    public void Emit(Event @event)
    {
        Types.Add(@event.Type);
    }
}

public sealed class PraxoPiiRecordingSink : IEventSink
{
    public Event? Last { get; private set; }

    public void Emit(Event @event)
    {
        Last = @event;
    }
}

public sealed class PraxoFailTerminalSink : IEventSink
{
    public List<string> Types { get; } = new();

    public void Emit(Event @event)
    {
        Types.Add(@event.Type);
        if (@event.Type == "run.completed")
        {
            throw new InvalidOperationException("sink unavailable");
        }
    }
}

public sealed class PraxoCancelAfterRun : IMiddleware
{
    private readonly CancellationTokenSource _source;

    public PraxoCancelAfterRun(CancellationTokenSource source)
    {
        _source = source;
    }

    public void AfterRun(RunResult? result, PraxoException? error)
    {
        _source.Cancel();
    }
}

public sealed class PraxoThrowAfterRun : IMiddleware
{
    public void AfterRun(RunResult? result, PraxoException? error)
    {
        throw new InvalidOperationException("cleanup failed");
    }
}

public sealed class PraxoCountingAfterRun : IMiddleware
{
    public int Calls { get; private set; }

    public void AfterRun(RunResult? result, PraxoException? error)
    {
        Calls++;
    }
}

public sealed class PraxoFailingModel : IModel
{
    private readonly string _code;
    private readonly string _message;

    public PraxoFailingModel(string code, string message)
    {
        _code = code;
        _message = message;
    }

    public Response Generate(Request request)
    {
        throw new PraxoException(_code, _message);
    }
}

public sealed class PraxoDeadlineModel : IModel
{
    private readonly string _content;
    private readonly int _delayMilliseconds;

    public TimeSpan? Remaining { get; private set; }
    public bool Owned { get; private set; }
    public bool Active { get; private set; }

    public PraxoDeadlineModel(string content, int delayMilliseconds)
    {
        _content = content;
        _delayMilliseconds = delayMilliseconds;
    }

    public Response Generate(Request request)
    {
        Remaining = ExecutionDeadline.Remaining;
        Owned = ExecutionDeadline.Owned;
        Active = ExecutionDeadline.Active;
        if (_delayMilliseconds > 0)
        {
            var until = DateTime.UtcNow.AddMilliseconds(_delayMilliseconds);
            while (DateTime.UtcNow < until)
            {
            }
        }
        return new Response { Message = Message.Assistant(_content) };
    }
}

public sealed class PraxoFailingOutcomeLedger : OutcomeLedger
{
    public void RecordOutcome(OutcomeRecord record)
    {
        throw new InvalidOperationException("ledger failed");
    }
}

public sealed class PraxoDenyToolPolicy : IPolicyHook
{
    public Decision Authorize(Praxo.Core.Action action)
    {
        if (action.Kind == "model.generate")
        {
            return Decision.Allow("model generation");
        }
        return Decision.Deny("tool denied");
    }
}
'@ -ReferencedAssemblies $references -CompilerOptions "/nowarn:1701"

$piiTarget = [PraxoPiiRecordingSink]::new()
$piiSink = New-PraxoPiiRedactedSink -Sink $piiTarget
$piiData = [System.Text.Json.Nodes.JsonObject]::new()
$piiData['email'] = 'a@b.com'
$piiData['nested'] = [System.Text.Json.Nodes.JsonObject]::new()
$piiData['nested']['ssn'] = '123-45-6789'
$piiEvent = [Praxo.Core.Event]::new('tool.call', 's1').WithRun('r1')
$piiEvent = $piiEvent.WithData($piiData)
$piiSink.Emit($piiEvent)
Assert-True ($piiTarget.Last.Type -eq 'tool.call' -and $piiTarget.Last.SessionId -eq 's1' -and $piiTarget.Last.RunId -eq 'r1') 'pii sink metadata'
Assert-True ($piiTarget.Last.Data['email'].ToString() -eq '[REDACTED:email]' -and $piiTarget.Last.Data['nested']['ssn'].ToString() -eq '[REDACTED:ssn]') 'pii sink redaction'
Assert-True ($piiData['email'].ToString() -eq 'a@b.com') 'pii sink preserves original'
$deepPiiData = [System.Text.Json.Nodes.JsonObject]::new()
$deepPiiData['email'] = 'a@b.com'
for ($index = 0; $index -lt 34; $index++) {
    $deepWrapper = [System.Text.Json.Nodes.JsonObject]::new()
    $deepWrapper['nested'] = $deepPiiData
    $deepPiiData = $deepWrapper
}
$manyPiiItems = [System.Text.Json.Nodes.JsonArray]::new()
for ($index = 0; $index -lt 4096; $index++) {
    $manyPiiItems.Add('x')
}
$manyPiiData = [System.Text.Json.Nodes.JsonObject]::new()
$manyPiiData['items'] = $manyPiiItems
$largePiiData = [System.Text.Json.Nodes.JsonObject]::new()
$largePiiData['value'] = 'x' * 1048577
foreach ($boundedPiiData in @($deepPiiData, $manyPiiData, $largePiiData)) {
    $boundedPiiTarget = [PraxoPiiRecordingSink]::new()
    $boundedPiiSink = New-PraxoPiiRedactedSink -Sink $boundedPiiTarget
    $boundedPiiEvent = [Praxo.Core.Event]::new('tool.call', 's1').WithData($boundedPiiData)
    $boundedPiiRejected = $false
    try {
        $boundedPiiSink.Emit($boundedPiiEvent)
    } catch {
        $boundedPiiRejected = $true
        $boundedPiiError = $_.Exception.GetBaseException()
        Assert-True ($boundedPiiError.Code -eq 'POLICY_ERROR') 'pii sink bounded policy error'
    }
    Assert-True $boundedPiiRejected 'pii sink bounded rejection'
    Assert-True ($null -eq $boundedPiiTarget.Last) 'pii sink skipped after rejection'
}

function Get-BaseError {
    param($ErrorRecord)
    $ErrorRecord.Exception.GetBaseException()
}

function Test-Gov01MissingPolicy {
    $model = New-PraxoStaticModel -Content 'done'
    $options = New-PraxoAgentOptions -Model $model -Governed
    $options.Scope = New-PraxoToolScope -Mode None
    $thrown = $false
    try {
        New-PraxoAgent -Options $options | Out-Null
    } catch {
        $thrown = $true
        Assert-True ((Get-BaseError $_).Message -match 'policy') 'GOV-01 rejection message'
    }
    Assert-True $thrown 'GOV-01 missing policy rejected'

    $optOut = New-PraxoAgentOptions -Model $model -Governed
    $optOut.AllowNoPolicy = $true
    $optOut.Scope = New-PraxoToolScope -Mode None
    $agent = New-PraxoAgent -Options $optOut
    $result = Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov01') -Prompt 'go'
    Assert-True ($result.Output -eq 'done') 'GOV-01 explicit opt-out allows run'
    Write-Output 'GOV-01 partial: governed rejection delegated to C#; AGENT_POLICY_REQUIRED is not surfaced because C# raises InvalidOperationException'
}

function Test-Gov02ScopeRequired {
    $model = New-PraxoStaticModel -Content 'done'
    $options = New-PraxoAgentOptions -Model $model -Governed
    $options.AllowNoPolicy = $true
    $thrown = $false
    try {
        New-PraxoAgent -Options $options | Out-Null
    } catch {
        $thrown = $true
        Assert-True ((Get-BaseError $_).Message -match 'tool scope') 'GOV-02 rejection message'
    }
    Assert-True $thrown 'GOV-02 omitted scope rejected'

    $capture = [PraxoCaptureToolsModel]::new()
    $scopeOptions = New-PraxoAgentOptions -Model $capture -Governed
    $scopeOptions.AllowNoPolicy = $true
    $scopeOptions.Scope = New-PraxoToolScope -Mode None
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool ([PraxoAcceptTool]::new('echo')) | Out-Null
    $scopeOptions.Tools = $registry
    $agent = New-PraxoAgent -Options $scopeOptions
    Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov02') -Prompt 'go' | Out-Null
    Assert-True ($capture.Tools.Count -eq 0) 'GOV-02 explicit empty scope exposes zero tools'
    Write-Output 'GOV-02 partial: governed rejection delegated to C#; AGENT_TOOL_SCOPE_REQUIRED is not surfaced because C# raises InvalidOperationException'
}

function Test-Gov03AllRegisteredSnapshot {
    $capture = [PraxoCaptureToolsModel]::new()
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool ([PraxoAcceptTool]::new('echo')) | Out-Null
    $options = New-PraxoAgentOptions -Model $capture -Governed
    $options.AllowNoPolicy = $true
    $options.Tools = $registry
    $options.Scope = New-PraxoToolScope -Mode AllRegistered
    $agent = New-PraxoAgent -Options $options
    Register-PraxoTool -Registry $registry -Tool ([PraxoAcceptTool]::new('later')) | Out-Null
    Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov03') -Prompt 'go' | Out-Null
    Assert-True ($capture.Tools.Count -eq 1 -and $capture.Tools[0] -eq 'echo') 'GOV-03 all-registered snapshot'
}

function Test-Gov04RunEntryFreeze {
    $capture = [PraxoCaptureToolsModel]::new()
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool ([PraxoAcceptTool]::new('echo')) | Out-Null
    $options = New-PraxoAgentOptions -Model $capture -Governed
    $options.AllowNoPolicy = $true
    $options.Tools = $registry
    $options.Scope = New-PraxoToolScope -Mode Named -Names @('echo')
    $agent = New-PraxoAgent -Options $options
    Register-PraxoTool -Registry $registry -Tool ([PraxoAcceptTool]::new('later')) | Out-Null
    $options.Scope = New-PraxoToolScope -Mode AllRegistered
    Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov04') -Prompt 'go' | Out-Null
    Assert-True ($capture.Tools.Count -eq 1 -and $capture.Tools[0] -eq 'echo') 'GOV-04 frozen effective scope'

    $model = New-PraxoStaticModel -Content 'done'
    $missing = New-PraxoAgentOptions -Model $model -Governed
    $missing.AllowNoPolicy = $true
    $thrown = $false
    try {
        New-PraxoAgent -Options $missing | Out-Null
    } catch {
        $thrown = $true
        Assert-True ((Get-BaseError $_).Message -match 'tool scope') 'GOV-04 direct entry control'
    }
    Assert-True $thrown 'GOV-04 direct run entry revalidates controls'
}

function Test-Gov05IndependentOptOuts {
    $model = New-PraxoStaticModel -Content 'done'
    $policyFirst = New-PraxoAgentOptions -Model $model -Governed
    $policyFirst.AllowNoPolicy = $true
    $thrown = $false
    try {
        New-PraxoAgent -Options $policyFirst | Out-Null
    } catch {
        $thrown = $true
        Assert-True ((Get-BaseError $_).Message -match 'tool scope') 'GOV-05 policy opt-out keeps scope requirement'
    }
    Assert-True $thrown 'GOV-05 independent policy opt-out'

    $tool = [PraxoAcceptTool]::new('echo')
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool $tool | Out-Null
    $options = New-PraxoAgentOptions -Model ([PraxoExecModel]::new()) -Governed
    $options.AllowNoPolicy = $true
    $options.Tools = $registry
    $options.Scope = New-PraxoToolScope -Mode AllRegistered
    $options.Policy = [PraxoDenyToolPolicy]::new()
    $agent = New-PraxoAgent -Options $options
    $denied = $false
    try {
        Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov05') -Prompt 'go' | Out-Null
    } catch {
        $error = Get-BaseError $_
        if ($error -is [Praxo.Core.PraxoException]) {
            $denied = $true
            Assert-True ($error.Code -eq 'AGENT_POLICY_DENIED') 'GOV-05 policy denial code'
        } else {
            throw
        }
    }
    Assert-True $denied 'GOV-05 policy denial blocks all-registered scope'
    Assert-True ($tool.Calls -eq 0) 'GOV-05 policy denial prevents effects'
}

function Test-Gov06ToolInstanceBinding {
    foreach ($mode in @('Named', 'AllRegistered')) {
        $model = [PraxoBindingCheckModel]::new()
        $original = [PraxoVersionedTool]::new('echo', 'original')
        $replacement = [PraxoVersionedTool]::new('echo', 'replacement')
        $registry = New-PraxoToolRegistry
        Register-PraxoTool -Registry $registry -Tool $original | Out-Null
        $options = New-PraxoAgentOptions -Model $model -Governed
        $options.AllowNoPolicy = $true
        $options.Tools = $registry
        if ($mode -eq 'Named') {
            $options.Scope = New-PraxoToolScope -Mode Named -Names @('echo')
        } else {
            $options.Scope = New-PraxoToolScope -Mode AllRegistered
        }
        $agent = New-PraxoAgent -Options $options
        Register-PraxoTool -Registry $registry -Tool $replacement | Out-Null
        $result = Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id "gov06-$mode") -Prompt 'go'
        Assert-True ($result.Output -eq 'done') "GOV-06 $mode run output"
        Assert-True ($model.Advertised.Count -eq 1 -and $model.Advertised[0] -eq 'echo:original') "GOV-06 $mode advertised spec stays original"
        Assert-True ($original.Calls -eq 1 -and $replacement.Calls -eq 0) "GOV-06 $mode invocation hits original tool"
    }
}

function Test-Gov07OnStreamProjections {
    $parts = [System.Collections.ArrayList]::new()
    $options = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -OnStream {
        param($part)
        [void]$parts.Add($part)
    }
    $agent = New-PraxoAgent -Options $options
    $result = Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'gov07') -Prompt 'go'
    Assert-True ($result.Output -eq 'done') 'GOV-07 stream result'
    $kinds = ($parts | ForEach-Object { $_.Kind }) -join ','
    Assert-True ($kinds -eq 'values,messages,checkpoint') "GOV-07 stream kinds $kinds"
    Assert-True ([Praxo.Core.Json]::GetString($parts[0].Data, 'prompt') -eq 'go') 'GOV-07 values prompt'
    Assert-True ([Praxo.Core.Json]::GetString($parts[2].Data, 'output') -eq 'done') 'GOV-07 checkpoint output'
}

function Test-Exec01FinalAuthorizedHistory {
    $model = [PraxoExecModel]::new()
    $tool = [PraxoAcceptTool]::new('echo')
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool $tool | Out-Null
    $options = New-PraxoAgentOptions -Model $model
    $options.Tools = $registry
    $options.MaxSteps = 3
    $options.Middleware.Add([PraxoPatchMiddleware]::new())
    $agent = New-PraxoAgent -Options $options
    $result = Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'exec01') -Prompt 'go'
    Assert-True ($result.Output -eq 'final') 'EXEC-01 result'
    Assert-True ($tool.Calls -eq 1) 'EXEC-01 effect'
    Assert-True ($tool.LastArguments['value'].ToString() -eq 'edited') 'EXEC-01 effective arguments invoked'
    Assert-True ($model.ObservedArguments['value'].ToString() -eq 'edited') 'EXEC-01 history effective arguments'
    Assert-True ($model.ObservedToolId -eq 'call-1') 'EXEC-01 result id'
}

function Test-Exec02SharedModelMiddleware {
    $streamModel = [PraxoStreamModel]::new()
    $options = New-PraxoAgentOptions -Model $streamModel
    $options.ModelMiddleware.Add([PraxoModelMiddlewareFixtures]::Outer($streamModel.Order))
    $options.ModelMiddleware.Add([PraxoModelMiddlewareFixtures]::Inner($streamModel.Order))
    $agent = New-PraxoAgent -Options $options
    $script:streamDeltas = [System.Collections.Generic.List[string]]::new()
    $result = Invoke-PraxoAgentStream -Agent $agent -Session (New-PraxoSession -Id 'exec02-stream') `
        -Prompt 'go' -OnDelta { param($delta) $script:streamDeltas.Add($delta) }
    Assert-True ($result.Output -eq 'streamed') 'EXEC-02 stream output'
    Assert-True (($streamModel.Order -join ',') -eq 'outer-before,inner-before,model,inner-after,outer-after') 'EXEC-02 stream middleware ordering'
    Assert-True (($script:streamDeltas -join ',') -eq 'he,llo') 'EXEC-02 stream deltas'

    $nonStreamModel = [PraxoStreamModel]::new()
    $nonStreamOptions = New-PraxoAgentOptions -Model $nonStreamModel
    $nonStreamOptions.ModelMiddleware.Add([PraxoModelMiddlewareFixtures]::Outer($nonStreamModel.Order))
    $nonStreamOptions.ModelMiddleware.Add([PraxoModelMiddlewareFixtures]::Inner($nonStreamModel.Order))
    $nonStreamAgent = New-PraxoAgent -Options $nonStreamOptions
    Invoke-PraxoAgent -Agent $nonStreamAgent -Session (New-PraxoSession -Id 'exec02-nonstream') -Prompt 'go' | Out-Null
    Assert-True (($nonStreamModel.Order -join ',') -eq 'outer-before,inner-before,model,inner-after,outer-after') 'EXEC-02 same non-stream ordering'
}

function Test-Exec03BatchOutcomeObservation {
    $boom = [PraxoAcceptTool]::new('boom')
    $boom.Throw = $true
    $ok = [PraxoAcceptTool]::new('ok')
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool $boom | Out-Null
    Register-PraxoTool -Registry $registry -Tool $ok | Out-Null
    $recorder = [PraxoAfterToolRecorder]::new()
    $options = New-PraxoAgentOptions -Model ([PraxoTwoCallModel]::new())
    $options.Tools = $registry
    $options.MaxParallelTools = 2
    $options.Middleware.Add($recorder)
    $agent = New-PraxoAgent -Options $options
    $failed = $false
    try {
        Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'exec03') -Prompt 'go' | Out-Null
    } catch {
        $failed = $true
    }
    Assert-True $failed 'EXEC-03 first failure surfaces'
    Assert-True ($boom.Calls -eq 1 -and $ok.Calls -eq 1) 'EXEC-03 both started tools executed'
    Assert-True (($recorder.Names -join ',') -eq 'boom,ok') 'EXEC-03 later outcome observed'
}

function Test-Exec04CancellationTerminalOrdering {
    $cts = [System.Threading.CancellationTokenSource]::new()
    $sink = [PraxoRecordingSink]::new()
    $streamParts = [System.Collections.ArrayList]::new()
    $options = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -OnStream {
        param($part)
        [void]$streamParts.Add($part)
    }
    $options.Events = $sink
    $options.CancellationToken = $cts.Token
    $options.Middleware.Add([PraxoCancelAfterRun]::new($cts))
    $agent = New-PraxoAgent -Options $options
    $cancelled = $false
    try {
        Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'exec04') -Prompt 'go' | Out-Null
    } catch {
        if ((Get-BaseError $_) -is [System.OperationCanceledException]) {
            $cancelled = $true
        } else {
            throw
        }
    }
    Assert-True $cancelled 'EXEC-04 cancellation surfaces'
    Assert-True (($sink.Types -join ',') -eq 'run.started,run.failed') 'EXEC-04 single terminal event'
    $projections = @($streamParts | Where-Object {
        $_.Kind -eq 'values' -and $_.Step -eq 0 -and
        ($_.Data -is [System.Text.Json.Nodes.JsonObject]) -and
        [Praxo.Core.Json]::GetString($_.Data, 'status') -eq 'cancelled'
    })
    Assert-True ($projections.Count -eq 1) 'EXEC-04 cancellation stream projection count'
    Assert-True ([Praxo.Core.Json]::GetString($projections[0].Data, 'reason') -eq 'AGENT_CANCELLED') 'EXEC-04 cancellation stream projection reason'

    $toolCts = [System.Threading.CancellationTokenSource]::new()
    $toolSink = [PraxoRecordingSink]::new()
    $effect = [PraxoAcceptTool]::new('effect')
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool ([PraxoCancelTool]::new($toolCts)) | Out-Null
    Register-PraxoTool -Registry $registry -Tool $effect | Out-Null
    $toolOptions = New-PraxoAgentOptions -Model ([PraxoCancelToolModel]::new())
    $toolOptions.Tools = $registry
    $toolOptions.MaxParallelTools = 1
    $toolOptions.Events = $toolSink
    $toolOptions.CancellationToken = $toolCts.Token
    $toolAgent = New-PraxoAgent -Options $toolOptions
    $toolCancelled = $false
    try {
        Invoke-PraxoAgent -Agent $toolAgent -Session (New-PraxoSession -Id 'exec04-tool') -Prompt 'go' | Out-Null
    } catch {
        if ((Get-BaseError $_) -is [System.OperationCanceledException]) {
            $toolCancelled = $true
        } else {
            throw
        }
    }
    Assert-True $toolCancelled 'EXEC-04 tool cancellation surfaces'
    Assert-True ($effect.Calls -eq 0) 'EXEC-04 cancellation stops later effects'
    Assert-True (($toolSink.Types -join ',') -eq 'run.started,tool.call,run.failed') 'EXEC-04 tool terminal ordering'

    $throwingCts = [System.Threading.CancellationTokenSource]::new()
    $throwingSink = [PraxoRecordingSink]::new()
    $throwingOptions = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -OnStream {
        param($part)
        if ($part.Kind -eq 'values' -and
            ($part.Data -is [System.Text.Json.Nodes.JsonObject]) -and
            [Praxo.Core.Json]::GetString($part.Data, 'status') -eq 'cancelled') {
            throw 'stream failed'
        }
    }
    $throwingOptions.Events = $throwingSink
    $throwingOptions.CancellationToken = $throwingCts.Token
    $throwingOptions.Middleware.Add([PraxoCancelAfterRun]::new($throwingCts))
    $throwingAgent = New-PraxoAgent -Options $throwingOptions
    $throwingCancelled = $false
    try {
        Invoke-PraxoAgent -Agent $throwingAgent -Session (New-PraxoSession -Id 'exec04-stream') -Prompt 'go' | Out-Null
    } catch {
        if ((Get-BaseError $_) -is [System.OperationCanceledException]) {
            $throwingCancelled = $true
        } else {
            throw
        }
    }
    Assert-True $throwingCancelled 'EXEC-04 stream failure preserves cancellation'
    Assert-True (($throwingSink.Types -join ',') -eq 'run.started,run.failed') 'EXEC-04 stream failure terminal event'
}

function Test-Exec05PrimaryErrorPrecedence {
    $sink = [PraxoRecordingSink]::new()
    $options = New-PraxoAgentOptions -Model ([PraxoFailingModel]::new('PRIMARY', 'primary failed'))
    $options.Events = $sink
    $options.Middleware.Add([PraxoThrowAfterRun]::new())
    $agent = New-PraxoAgent -Options $options
    $code = ''
    try {
        Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'exec05') -Prompt 'go' | Out-Null
    } catch {
        $error = Get-BaseError $_
        if ($error -is [Praxo.Core.PraxoException]) {
            $code = $error.Code
        } else {
            throw
        }
    }
    Assert-True ($code -eq 'PRIMARY') 'EXEC-05 primary error preserved'
    Assert-True (($sink.Types -join ',') -eq 'run.started,run.failed') 'EXEC-05 failure terminal event'
}

function Test-Exec06CompletionDeliveryFailure {
    $sink = [PraxoFailTerminalSink]::new()
    $middleware = [PraxoCountingAfterRun]::new()
    $options = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done')
    $options.Events = $sink
    $options.Middleware.Add($middleware)
    $agent = New-PraxoAgent -Options $options
    $failed = $false
    try {
        Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 'exec06') -Prompt 'go' | Out-Null
    } catch {
        $failed = $true
    }
    Assert-True $failed 'EXEC-06 completion delivery failure surfaces'
    Assert-True (($sink.Types -join ',') -eq 'run.started,run.completed') 'EXEC-06 no opposite terminal event'
    Assert-True ($middleware.Calls -eq 1) 'EXEC-06 cleanup delivery once'
}

function Test-Err03EffectCertaintyBlocked {
    $class = Get-PraxoErrorClass -Exception ([Praxo.Core.PraxoException]::new('AGENT_CANCELLED', 'cancelled')) -Operation 'run.execute'
    Assert-True ($class.Code -eq 'AGENT_CANCELLED') 'ERR-03 cancellation code'
    Assert-True ($class.Category -eq 'lifecycle') 'ERR-03 cancellation category'
    $unknown = New-PraxoEffectAssessment
    Assert-True ($unknown.EffectCertainty.ToString() -eq 'Unknown' -and -not $unknown.RetryAuthorized) 'ERR-03 unknown effect certainty'
    $committed = New-PraxoEffectAssessment -EffectVerified -RetrySafe
    Assert-True ($committed.EffectCertainty.ToString() -eq 'Committed' -and $committed.RetryAuthorized) 'ERR-03 committed effect'
    $noEffect = New-PraxoEffectAssessment -PreEffectVerified
    Assert-True ($noEffect.EffectCertainty.ToString() -eq 'NoEffect' -and -not $noEffect.RetryAuthorized) 'ERR-03 no-effect certainty'
    $outcome = New-PraxoExecutionOutcome -State 'failed' -Reason 'AGENT_DEADLINE_EXCEEDED' -EffectVerified -RetrySafe
    Assert-True ($outcome.State -eq 'failed' -and $outcome.Reason -eq 'AGENT_DEADLINE_EXCEEDED' -and $outcome.EffectCertainty.ToString() -eq 'Committed' -and $outcome.RetryAuthorized) 'ERR-03 execution outcome independent fields'
}

function Test-Obs01BoundedMetricLabels {
    $class = Get-PraxoErrorClass -Exception ([Praxo.Core.PraxoException]::new('AGENT_POLICY_DENIED', 'message one')) -Operation 'policy.authorize'
    $other = Get-PraxoErrorClass -Exception ([Praxo.Core.PraxoException]::new('AGENT_POLICY_DENIED', 'message two')) -Operation 'policy.authorize'
    Assert-True ($class.Code -eq 'AGENT_POLICY_DENIED') 'OBS-01 code'
    Assert-True ($class.Category -eq 'governance') 'OBS-01 category'
    Assert-True ($class.Operation -eq 'policy.authorize') 'OBS-01 operation'
    $names = @($class.PSObject.Properties.Name)
    Assert-True ($names.Count -eq 3 -and $names -contains 'Code' -and $names -contains 'Category' -and $names -contains 'Operation') 'OBS-01 bounded label set'
    $labels = Get-PraxoMetricLabels -Labels @{ code = $class.Code; category = $class.Category; operation = $class.Operation }
    Assert-True ($labels['code'] -eq 'AGENT_POLICY_DENIED' -and $labels['category'] -eq 'governance' -and $labels['operation'] -eq 'policy.authorize' -and $labels.Count -eq 3) 'OBS-01 projected labels'
    $rejected = $false
    try {
        Get-PraxoMetricLabels -Labels @{ code = $class.Code; category = $class.Category; operation = $class.Operation; run_id = 'run-1' } | Out-Null
    } catch {
        $rejected = $true
    }
    Assert-True $rejected 'OBS-01 rejects correlation label'
    Assert-True ($class.Code -eq $other.Code -and $class.Category -eq $other.Category -and $class.Operation -eq $other.Operation) 'OBS-01 messages do not create labels'
}

function Test-ExecutionRuntimeDeadlineOutcome {
    $ledger = New-PraxoMemoryOutcomeLedger
    $model = [PraxoDeadlineModel]::new('done', 0)
    $script:executionDeadlineSnapshot = $null
    $options = New-PraxoAgentOptions -Model $model `
        -Deadline ([TimeSpan]::FromSeconds(5)) -OutcomeLedger $ledger -OnStream {
        param($part)
        if ($part.Kind -eq 'values' -and $part.Step -eq 0) {
            $script:executionDeadlineSnapshot = Get-PraxoExecutionDeadline
        }
    }
    $result = Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $options) `
        -Session (New-PraxoSession -Id 'runtime-success') -Prompt 'go'
    Assert-True ($result.Output -eq 'done') 'runtime deadline success output'
    Assert-True ($null -ne $model.Remaining -and $model.Remaining -gt [TimeSpan]::Zero) 'runtime deadline remaining propagated'
    Assert-True ($model.Owned -and $model.Active) 'runtime deadline owned propagated'
    Assert-True ($null -ne $script:executionDeadlineSnapshot -and $script:executionDeadlineSnapshot.Active -and $script:executionDeadlineSnapshot.Owned -and -not $script:executionDeadlineSnapshot.Expired -and $script:executionDeadlineSnapshot.Remaining -gt [TimeSpan]::Zero) 'runtime wrapper deadline helper inside run'
    $records = @($ledger.AllRecords())
    Assert-True ($records.Count -eq 1) 'runtime success ledger count'
    Assert-True ($records[0].State -eq 'succeeded' -and $records[0].Reason -eq 'OK' -and $records[0].EffectCertainty.ToString() -eq 'Unknown' -and -not $records[0].RetryAuthorized) 'runtime success ledger record'
    $after = Get-PraxoExecutionDeadline
    Assert-True (-not $after.Active -and -not $after.Owned -and -not $after.Expired -and $null -eq $after.Remaining) 'runtime deadline helper cleared'

    $deadlineLedger = New-PraxoMemoryOutcomeLedger
    $expiredOptions = New-PraxoAgentOptions -Model ([PraxoDeadlineModel]::new('late', 80)) `
        -Deadline ([TimeSpan]::FromMilliseconds(15)) -OutcomeLedger $deadlineLedger
    $expiredError = $null
    try {
        Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $expiredOptions) `
            -Session (New-PraxoSession -Id 'runtime-expired') -Prompt 'go' | Out-Null
    } catch {
        $expiredError = Get-BaseError $_
    }
    Assert-True ($expiredError -is [Praxo.Core.PraxoException] -and $expiredError.Code -eq 'AGENT_DEADLINE_EXCEEDED') 'runtime expired deadline maps to code'
    $classification = Get-PraxoErrorClass -Exception $expiredError -Operation 'run.execute'
    Assert-True ($classification.Code -eq 'AGENT_DEADLINE_EXCEEDED' -and $classification.Category -eq 'lifecycle' -and $classification.Operation -eq 'run.execute') 'runtime expired deadline classification'
    $expiredRecords = @($deadlineLedger.AllRecords())
    Assert-True ($expiredRecords.Count -eq 1 -and $expiredRecords[0].State -eq 'failed' -and $expiredRecords[0].Reason -eq 'AGENT_DEADLINE_EXCEEDED' -and $expiredRecords[0].EffectCertainty.ToString() -eq 'Unknown' -and -not $expiredRecords[0].RetryAuthorized) 'runtime deadline ledger failure'

    $rejectedDeadline = $false
    try {
        New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -Deadline ([TimeSpan]::Zero) | Out-Null
    } catch {
        $base = Get-BaseError $_
        if ($base -is [Praxo.Core.PraxoException] -and $base.Code -eq 'AGENT_DEADLINE_EXCEEDED') {
            $rejectedDeadline = $true
        }
    }
    Assert-True $rejectedDeadline 'runtime non-positive deadline rejected'

    $cts = [System.Threading.CancellationTokenSource]::new()
    $cancelLedger = New-PraxoMemoryOutcomeLedger
    $cancelOptions = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -OutcomeLedger $cancelLedger
    $cancelOptions.CancellationToken = $cts.Token
    $cancelOptions.Middleware.Add([PraxoCancelAfterRun]::new($cts))
    $cancelError = $null
    try {
        Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $cancelOptions) `
            -Session (New-PraxoSession -Id 'runtime-cancel') -Prompt 'go' | Out-Null
    } catch {
        $cancelError = Get-BaseError $_
    }
    Assert-True ($cancelError -is [System.OperationCanceledException]) 'runtime cancellation propagated'
    $cancelRecords = @($cancelLedger.AllRecords())
    Assert-True ($cancelRecords.Count -eq 1 -and $cancelRecords[0].State -eq 'cancelled' -and $cancelRecords[0].Reason -eq 'AGENT_CANCELLED') 'runtime cancellation ledger'

    $ledgerOptions = New-PraxoAgentOptions -Model ([PraxoFailingModel]::new('PRIMARY', 'primary failed')) `
        -OutcomeLedger ([PraxoFailingOutcomeLedger]::new())
    $ledgerError = $null
    try {
        Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $ledgerOptions) `
            -Session (New-PraxoSession -Id 'runtime-ledger') -Prompt 'go' | Out-Null
    } catch {
        $ledgerError = Get-BaseError $_
    }
    Assert-True ($ledgerError -is [Praxo.Core.PraxoException] -and $ledgerError.Code -eq 'PRIMARY') 'runtime ledger failure preserves primary'
    $ledgerSecondary = @(Get-PraxoSecondaryErrors -Exception $ledgerError)
    Assert-True ($ledgerSecondary.Count -eq 1 -and $ledgerSecondary[0].Message -match 'ledger failed') 'runtime ledger failure retained as secondary'

    $afterRunOptions = New-PraxoAgentOptions -Model ([PraxoFailingModel]::new('PRIMARY', 'primary failed'))
    $afterRunOptions.Middleware.Add([PraxoThrowAfterRun]::new())
    $afterRunError = $null
    try {
        Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $afterRunOptions) `
            -Session (New-PraxoSession -Id 'runtime-after-run') -Prompt 'go' | Out-Null
    } catch {
        $afterRunError = Get-BaseError $_
    }
    Assert-True ($afterRunError -is [Praxo.Core.PraxoException] -and $afterRunError.Code -eq 'PRIMARY') 'runtime after-run failure preserves primary'
    $afterRunSecondary = @(Get-PraxoSecondaryErrors -Exception $afterRunError)
    Assert-True ($afterRunSecondary.Count -eq 1 -and $afterRunSecondary[0].Message -match 'cleanup failed') 'runtime after-run failure retained as secondary'

    $recordLedger = New-PraxoMemoryOutcomeLedger
    $recordLedger.RecordOutcome((New-PraxoOutcomeRecord -RunId 'r1' -SessionId 's1' -State 'succeeded' -Reason 'OK'))
    $recordLedger.RecordOutcome((New-PraxoOutcomeRecord -RunId 'r2' -SessionId 's1' -State 'failed' -Reason 'AGENT_DEADLINE_EXCEEDED' -EffectCertainty committed -RetryAuthorized))
    $recordLedger.RecordOutcome((New-PraxoOutcomeRecord -RunId 'r1' -SessionId 's1' -State 'cancelled' -Reason 'AGENT_CANCELLED' -EffectCertainty no-effect))
    $recordLedgerResult = @($recordLedger.AllRecords())
    Assert-True ($recordLedgerResult.Count -eq 2 -and $recordLedgerResult[0].RunId -eq 'r1' -and $recordLedgerResult[1].RunId -eq 'r2') 'runtime outcome ledger order'
    Assert-True ($recordLedgerResult[0].State -eq 'cancelled' -and $recordLedgerResult[0].EffectCertainty.ToString() -eq 'NoEffect') 'runtime outcome ledger replacement'
    Assert-True ($recordLedger.LoadOutcome('r2').Reason -eq 'AGENT_DEADLINE_EXCEEDED') 'runtime outcome ledger load'

    $invalidRecords = @(
        [Praxo.Core.OutcomeRecord]::new('', 's1', 'failed', 'X', [Praxo.Core.EffectCertainty]::Unknown, $false),
        [Praxo.Core.OutcomeRecord]::new('r3', 's1', 'invalid', 'X', [Praxo.Core.EffectCertainty]::Unknown, $false),
        [Praxo.Core.OutcomeRecord]::new('r3', 's1', 'failed', '', [Praxo.Core.EffectCertainty]::Unknown, $false),
        [Praxo.Core.OutcomeRecord]::new('r3', 's1', 'failed', 'X', [Praxo.Core.EffectCertainty]::Unknown, $true)
    )
    foreach ($invalidRecord in $invalidRecords) {
        $rejectedRecord = $false
        try {
            $recordLedger.RecordOutcome($invalidRecord)
        } catch {
            if ((Get-BaseError $_).Code -eq 'AGENT_INVALID_OPTIONS') {
                $rejectedRecord = $true
            }
        }
        Assert-True $rejectedRecord 'runtime invalid outcome record rejected'
    }
    Assert-True ((New-PraxoOutcomeRecord -RunId 'r4' -State 'failed' -Reason 'X' -EffectCertainty committed -RetryAuthorized).RetryAuthorized) 'runtime outcome retry with known certainty'
}

Test-Gov01MissingPolicy
Test-Gov02ScopeRequired
Test-Gov03AllRegisteredSnapshot
Test-Gov04RunEntryFreeze
Test-Gov05IndependentOptOuts
Test-Gov06ToolInstanceBinding
Test-Gov07OnStreamProjections
Test-Exec01FinalAuthorizedHistory
Test-Exec02SharedModelMiddleware
Test-Exec03BatchOutcomeObservation
Test-Exec04CancellationTerminalOrdering
Test-Exec05PrimaryErrorPrecedence
Test-Exec06CompletionDeliveryFailure
Test-Err03EffectCertaintyBlocked
Test-Obs01BoundedMetricLabels
Add-Type -TypeDefinition @'
#nullable enable
using System.Text.Json.Nodes;
using Praxo.Core;

public sealed class PraxoCorrelationModel : IModel
{
    private int _step;

    public ExecutionCorrelation? Seen { get; private set; }

    public Response Generate(Request request)
    {
        Seen = ExecutionCorrelation.Current;
        _step++;
        if (_step == 1)
        {
            return new Response
            {
                Message = Message.Assistant("", new[]
                {
                    new ToolCall { Id = "c1", Name = "echo", Arguments = new JsonObject() },
                }),
            };
        }
        return new Response { Message = Message.Assistant("done") };
    }
}

public sealed class PraxoCorrelationStreamModel : IModel, IStreamingModel
{
    public ExecutionCorrelation? Seen { get; private set; }

    public Response Generate(Request request)
    {
        Seen = ExecutionCorrelation.Current;
        return new Response { Message = Message.Assistant("stream-done") };
    }

    public Response GenerateStream(Request request, System.Action<string> onDelta)
    {
        Seen = ExecutionCorrelation.Current;
        onDelta("delta");
        return new Response { Message = Message.Assistant("stream-done") };
    }
}
'@ -ReferencedAssemblies @($assembly, [System.Text.Json.Nodes.JsonNode].Assembly.Location) -CompilerOptions "/nowarn:1701"

function Test-ExecutionCorrelation {
    Assert-True ($null -eq (Get-PraxoExecutionCorrelation)) 'execution correlation absent outside run'
    $model = [PraxoCorrelationModel]::new()
    $registry = New-PraxoToolRegistry
    $script:PraxoCorrelationToolSeen = $null
    $tool = New-PraxoFuncTool -Name 'echo' -Description 'echo' -Invoke {
        param($arguments)
        $script:PraxoCorrelationToolSeen = Get-PraxoExecutionCorrelation
        return $arguments
    }
    Register-PraxoTool -Registry $registry -Tool $tool | Out-Null
    $options = New-PraxoAgentOptions -Model $model
    $options.Tools = $registry
    $result = Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $options) `
        -Session (New-PraxoSession -Id 'ps-correlation') -Prompt 'go'
    Assert-True ($result.Output -eq 'done' -and $result.Steps -eq 2) 'execution correlation tool loop'
    Assert-True ($null -eq (Get-PraxoExecutionCorrelation)) 'execution correlation restored after run'
    Assert-True ($null -ne $model.Seen) 'execution correlation visible to model'
    Assert-True ($model.Seen.RunId -eq $result.RunId -and $model.Seen.RootRunId -eq $result.RunId -and
        $model.Seen.ParentRunId -eq '' -and $model.Seen.SessionId -eq 'ps-correlation') 'execution correlation model fields'
    $toolCorrelation = $script:PraxoCorrelationToolSeen
    Assert-True ($null -ne $toolCorrelation -and $toolCorrelation.RunId -eq $result.RunId -and
        $toolCorrelation.RootRunId -eq $result.RunId -and $toolCorrelation.ParentRunId -eq '' -and
        $toolCorrelation.SessionId -eq 'ps-correlation') 'execution correlation tool fields'
    $failed = $false
    try {
        $failOptions = New-PraxoAgentOptions -Model ([PraxoFailingModel]::new('RUN_FAILED', 'boom'))
        Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $failOptions) `
            -Session (New-PraxoSession -Id 'ps-failure') -Prompt 'go' | Out-Null
    } catch {
        $failed = $true
    }
    Assert-True ($failed -and $null -eq (Get-PraxoExecutionCorrelation)) 'execution correlation restored after error'

    $streamModel = [PraxoCorrelationStreamModel]::new()
    $streamDeltas = [System.Collections.Generic.List[string]]::new()
    $streamOptions = New-PraxoAgentOptions -Model $streamModel
    $streamResult = Invoke-PraxoAgentStream -Agent (New-PraxoAgent -Options $streamOptions) `
        -Session (New-PraxoSession -Id 'ps-correlation-stream') -Prompt 'go' `
        -OnDelta { param($delta) $streamDeltas.Add($delta) }
    Assert-True ($streamResult.Output -eq 'stream-done' -and $streamDeltas.Count -eq 1) 'stream execution correlation loop'
    Assert-True ($null -eq (Get-PraxoExecutionCorrelation)) 'stream execution correlation restored'
    Assert-True ($null -ne $streamModel.Seen -and $streamModel.Seen.RunId -eq $streamResult.RunId -and
        $streamModel.Seen.RootRunId -eq $streamResult.RunId -and $streamModel.Seen.ParentRunId -eq '' -and
        $streamModel.Seen.SessionId -eq 'ps-correlation-stream') 'stream execution correlation fields'
}

Test-ExecutionRuntimeDeadlineOutcome
Test-ExecutionCorrelation
Write-Output 'PowerShell execution contract 0.3.0 acceptance tests passed'

& (Join-Path $PSScriptRoot 'delegation.ps1')
& (Join-Path $PSScriptRoot 'kelivela.ps1')
& (Join-Path $PSScriptRoot 'portable_config.ps1')
& (Join-Path $PSScriptRoot 'schema_pattern.ps1')
& (Join-Path $PSScriptRoot 'run_spec04_suite.ps1')
& (Join-Path $PSScriptRoot 'spec05_correlation.ps1')
& (Join-Path $PSScriptRoot 'lifecycle_otel.ps1')
Write-Output 'PowerShell core tests passed'
