$script:PraxoCoreDll = $null
$script:PraxoBridgeDll = $null
. (Join-Path $PSScriptRoot 'PortablePatternState.ps1')
. (Join-Path $PSScriptRoot 'PortablePattern.ps1')
. (Join-Path $PSScriptRoot 'JsonSchema.ps1')
. (Join-Path $PSScriptRoot 'Contract04.ps1')
. (Join-Path $PSScriptRoot 'Correlation.ps1')
. (Join-Path $PSScriptRoot 'Lifecycle.ps1')
$script:PraxoAdapterExports = @(); foreach ($adapter in @('Otel', 'OtelLifecycle', 'Retriever', 'Delegation', 'Kelivela')) { . (Join-Path $PSScriptRoot "adapters/$adapter.ps1") }
function Get-PraxoCoreDllPath {
    if ($env:PRAXO_CORE_DLL) {
        return $env:PRAXO_CORE_DLL
    }
    $candidates = @(
        (Join-Path $PSScriptRoot 'Praxo.Core.dll'),
        (Join-Path $PSScriptRoot '../../../language/csharp/Praxo.Core/bin/Release/net8.0/Praxo.Core.dll'),
        (Join-Path $PSScriptRoot '../../../language/csharp/Praxo.Core/bin/Debug/net8.0/Praxo.Core.dll')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return (Resolve-Path $candidate).Path
        }
    }
    throw 'Praxo.Core.dll not found. Build language/csharp/Praxo.Core or set PRAXO_CORE_DLL.'
}

function Import-PraxoCoreAssembly {
    if ($script:PraxoCoreDll) {
        return
    }
    $path = Get-PraxoCoreDllPath
    Add-Type -Path $path
    $script:PraxoCoreDll = $path
}

function Get-PraxoBridgeDllPath {
    $candidates = @(
        (Join-Path $PSScriptRoot 'Praxo.PowerShell.dll'),
        (Join-Path $PSScriptRoot '../../../language/powershell/Praxo.PowerShell/bin/Release/net8.0/Praxo.PowerShell.dll'),
        (Join-Path $PSScriptRoot '../../../language/powershell/Praxo.PowerShell/bin/Debug/net8.0/Praxo.PowerShell.dll')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            return (Resolve-Path $candidate).Path
        }
    }
    throw 'Praxo.PowerShell.dll not found. Build language/powershell/Praxo.PowerShell.'
}

function Import-PraxoBridgeAssembly {
    if ($script:PraxoBridgeDll) {
        return
    }
    Import-PraxoCoreAssembly
    $loaded = [AppDomain]::CurrentDomain.GetAssemblies() |
        Where-Object { $_.GetName().Name -eq 'Praxo.PowerShell' } |
        Select-Object -First 1
    if ($null -ne $loaded) {
        $script:PraxoBridgeDll = $loaded.Location
        return
    }
    $path = Get-PraxoBridgeDllPath
    Add-Type -Path $path
    $script:PraxoBridgeDll = $path
}

function Initialize-PraxoInterruptInterop {
    if ('Praxo.Core.PowerShellInterruptHandler' -as [type]) {
        return
    }
    Add-Type -TypeDefinition @'
using System;
using Praxo.Core;

namespace Praxo.Core
{
    public sealed class PowerShellInterruptHandler : IInterruptHandler
    {
        private readonly Func<Interrupt, InterruptDecision> _decide;

        public PowerShellInterruptHandler(Func<Interrupt, InterruptDecision> decide)
        {
            _decide = decide;
        }

        public InterruptDecision Decide(Interrupt interrupt) => _decide(interrupt);
    }

    public sealed class PowerShellInterruptApproval : IInterruptApproval
    {
        private readonly Func<Interrupt, bool> _approve;

        public PowerShellInterruptApproval(Func<Interrupt, bool> approve)
        {
            _approve = approve;
        }

        public bool Approve(Interrupt interrupt) => _approve(interrupt);
    }
}
'@ -ReferencedAssemblies $script:PraxoCoreDll -CompilerOptions "/nowarn:1701"
}

function Initialize-PraxoSpecToolInterop {
    if ('Praxo.Core.PowerShellSpecTool' -as [type]) {
        return
    }
    Add-Type -TypeDefinition @'
#nullable enable
using System;
using System.Text.Json.Nodes;
using Praxo.Core;

namespace Praxo.Core
{
    public sealed class PowerShellSpecTool : ITool, IToolSpecProvider
    {
        private readonly Func<JsonObject, JsonNode?> _invoke;
        private readonly ToolSpec _spec;

        public string Name => _spec.Name;

        public string Description => _spec.Description;

        public PowerShellSpecTool(
            string name,
            string description,
            Func<JsonObject, JsonNode?> invoke,
            JsonObject? parameters,
            string? risk)
        {
            _invoke = invoke;
            _spec = new ToolSpec
            {
                Name = name,
                Description = description,
                Parameters = parameters,
                Risk = risk,
            };
        }

        public JsonNode? Invoke(JsonObject arguments) => _invoke(arguments);

        public ToolSpec Spec() => new()
        {
            Name = _spec.Name,
            Description = _spec.Description,
            Parameters = _spec.Parameters,
            Risk = _spec.Risk,
        };
    }
}
'@ -ReferencedAssemblies @($script:PraxoCoreDll, [System.Text.Json.Nodes.JsonNode].Assembly.Location) -CompilerOptions "/nowarn:1701"
}

function Get-PraxoCoreInfo {
    Import-PraxoCoreAssembly
    $versionPath = Join-Path $PSScriptRoot '../VERSION'
    $manifestPath = Join-Path $PSScriptRoot 'praxo-core-ps.psd1'
    $manifest = Import-PowerShellDataFile $manifestPath
    $version = if (Test-Path $versionPath) {
        (Get-Content $versionPath -Raw).Trim()
    } else {
        [string]$manifest.ModuleVersion
    }
    $specVersion = [string]$manifest.PrivateData.PraxoSpecVersion
    if ([string]::IsNullOrWhiteSpace($specVersion)) {
        throw 'module manifest is missing PraxoSpecVersion'
    }
    [pscustomobject]@{
        Name = 'PraxoCore'
        Version = $version
        SpecVersion = $specVersion
        Assembly = $script:PraxoCoreDll
        Runtime = [System.Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
    }
}

function Get-PraxoErrorClass {
    param(
        [Parameter(Mandatory = $true)][System.Exception]$Exception,
        [Parameter(Mandatory = $true)][string]$Operation
    )
    Import-PraxoCoreAssembly
    [Praxo.Core.ErrorClassifier]::Classify($Exception, $Operation)
}

function New-PraxoStaticModel {
    param([Parameter(Mandatory = $true)][string]$Content)
    Import-PraxoCoreAssembly
    [Praxo.Core.StaticModel]::new($Content)
}

function New-PraxoSession {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [object[]]$Messages = @()
    )
    Import-PraxoCoreAssembly
    $session = [Praxo.Core.Session]::new($Id)
    foreach ($message in $Messages) {
        $session.Messages.Add($message)
    }
    $session
}

function New-PraxoToolScope {
    param(
        [ValidateSet('None', 'Named', 'AllRegistered')][string]$Mode = 'None',
        [string[]]$Names = @()
    )
    Import-PraxoCoreAssembly
    switch ($Mode) {
        'None' { [Praxo.Core.ToolScope]::None() }
        'AllRegistered' { [Praxo.Core.ToolScope]::AllRegistered() }
        'Named' { [Praxo.Core.ToolScope]::Named([string[]]$Names) }
    }
}

function New-PraxoAgentOptions {
    param(
        [Parameter(Mandatory = $true)]$Model,
        [switch]$Governed,
        [scriptblock]$OnStream,
        [TimeSpan]$Deadline,
        $OutcomeLedger,
        $Lifecycle
    )
    Import-PraxoCoreAssembly
    if ($PSBoundParameters.ContainsKey('Deadline') -and $Deadline -le [TimeSpan]::Zero) {
        throw [Praxo.Core.PraxoException]::new(
            'AGENT_DEADLINE_EXCEEDED',
            'agent: execution deadline exceeded'
        )
    }
    if ($Governed) {
        $options = [Praxo.Core.AgentOptions]::new($Model)
    } else {
        $options = [Praxo.Core.AgentOptions+Legacy]::new($Model)
    }
    if ($null -ne $OnStream) {
        $options.OnStream = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $OnStream,
            [System.Action[Praxo.Core.StreamPart]]
        )
    }
    if ($PSBoundParameters.ContainsKey('Deadline')) {
        $options.Deadline = $Deadline
    }
    if ($null -ne $OutcomeLedger) {
        $options.OutcomeLedger = $OutcomeLedger
    }
    if ($null -ne $Lifecycle) {
        $options.Lifecycle = $Lifecycle
    }
    $options
}

function New-PraxoInterruptDecision {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('approve', 'edit', 'reject', 'respond')]
        [string]$Action,
        [AllowNull()]$Arguments,
        [string]$Response = '',
        [string]$Reason = ''
    )
    Import-PraxoCoreAssembly
    $decision = [Praxo.Core.InterruptDecision]::new()
    $decision.Action = $Action
    if ($null -ne $Arguments) {
        if ($Arguments -is [System.Text.Json.Nodes.JsonObject]) {
            $decision.Arguments = $Arguments
        } else {
            $json = ConvertTo-Json -InputObject $Arguments -Compress -Depth 20
            $decision.Arguments = [System.Text.Json.Nodes.JsonNode]::Parse($json).AsObject()
        }
    }
    $decision.Response = $Response
    $decision.Reason = $Reason
    $decision
}

function New-PraxoInterruptHandler {
    param([Parameter(Mandatory = $true)][scriptblock]$Handler)
    Import-PraxoCoreAssembly
    Initialize-PraxoInterruptInterop
    $decide = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
        $Handler,
        [System.Func[Praxo.Core.Interrupt, Praxo.Core.InterruptDecision]]
    )
    [Praxo.Core.PowerShellInterruptHandler]::new($decide)
}

function New-PraxoInterruptApproval {
    param([Parameter(Mandatory = $true)][scriptblock]$Handler)
    Import-PraxoCoreAssembly
    Initialize-PraxoInterruptInterop
    $approve = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
        $Handler,
        [System.Func[Praxo.Core.Interrupt, bool]]
    )
    [Praxo.Core.PowerShellInterruptApproval]::new($approve)
}

function Add-PraxoInterruptTool {
    param(
        [Parameter(Mandatory = $true)]$Options,
        [Parameter(Mandatory = $true, ValueFromPipeline = $true)][string[]]$Name
    )
    process {
        foreach ($tool in $Name) {
            $Options.InterruptOn.Add($tool)
        }
    }
}

function New-PraxoAgent {
    param([Parameter(Mandatory = $true)]$Options)
    Import-PraxoCoreAssembly
    [Praxo.Core.Agent]::new($Options)
}

function Invoke-PraxoAgent {
    param(
        [Parameter(Mandatory = $true)]$Agent,
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Prompt
    )
    $Agent.Run($Session, $Prompt)
}

function Invoke-PraxoAgentStream {
    param(
        [Parameter(Mandatory = $true)]$Agent,
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Prompt,
        [Parameter(Mandatory = $true)][scriptblock]$OnDelta
    )
    $action = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
        $OnDelta,
        [System.Action[string]]
    )
    $Agent.RunStream($Session, $Prompt, $action)
}

function New-PraxoToolRegistry {
    Import-PraxoCoreAssembly
    [Praxo.Core.ToolRegistry]::new()
}

function New-PraxoFuncTool {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Description = '',
        [Parameter(Mandatory = $true)][scriptblock]$Invoke,
        [AllowNull()]$Parameters,
        [string]$Risk = ''
    )
    Import-PraxoCoreAssembly
    Initialize-PraxoSpecToolInterop
    $function = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
        $Invoke,
        [System.Func[System.Text.Json.Nodes.JsonObject, System.Text.Json.Nodes.JsonNode]]
    )
    $parametersNode = $null
    if ($null -ne $Parameters) {
        if ($Parameters -is [System.Text.Json.Nodes.JsonObject]) {
            $parametersNode = $Parameters
        } elseif ($Parameters -is [string]) {
            $parametersNode = [System.Text.Json.Nodes.JsonNode]::Parse($Parameters).AsObject()
        } else {
            $json = ConvertTo-Json -InputObject $Parameters -Compress -Depth 20
            $parametersNode = [System.Text.Json.Nodes.JsonNode]::Parse($json).AsObject()
        }
    }
    $riskValue = if ([string]::IsNullOrEmpty($Risk)) { $null } else { $Risk }
    [Praxo.Core.PowerShellSpecTool]::new($Name, $Description, $function, $parametersNode, $riskValue)
}

function Register-PraxoTool {
    param(
        [Parameter(Mandatory = $true)]$Registry,
        [Parameter(Mandatory = $true)]$Tool
    )
    $Registry.Register($Tool)
    $Tool
}

function ConvertFrom-PraxoJson {
    param([Parameter(Mandatory = $true)][string]$Text)
    Import-PraxoCoreAssembly
    Write-Output -NoEnumerate -InputObject ([Praxo.Core.Json]::Parse($Text))
}

function ConvertTo-PraxoJson {
    param([Parameter(Mandatory = $true)]$Node)
    Import-PraxoCoreAssembly
    [Praxo.Core.Json]::Stringify($Node)
}

function Test-PraxoJsonSchema {
    param(
        [Parameter(Mandatory = $true)]$Schema,
        [AllowNull()]$Data
    )
    Invoke-PraxoJsonSchemaValidation -Schema $Schema -Data $Data
}

function Get-PraxoToolCall {
    param([Parameter(Mandatory = $true)][string]$Content)
    Import-PraxoCoreAssembly
    [Praxo.Core.ToolCallParser]::Parse($Content)
}

function Remove-PraxoToolCallMarkup {
    param([Parameter(Mandatory = $true)][string]$Content)
    Import-PraxoCoreAssembly
    [Praxo.Core.ToolCallParser]::StripMarkup($Content)
}

function Get-PraxoPluginManifest {
    param([Parameter(Mandatory = $true)][string]$Raw)
    Import-PraxoCoreAssembly
    [Praxo.Core.Plugin]::ParseManifest($Raw)
}

function New-PraxoMemoryRecord {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Content,
        [string]$Frame = '',
        [string]$CreatedAt = ''
    )
    Import-PraxoCoreAssembly
    $record = [Praxo.Core.MemoryRecord]::new()
    $record.Id = $Id
    $record.Content = $Content
    $record.Frame = $Frame
    if ($CreatedAt) {
        $record.CreatedAt = $CreatedAt
    }
    $record
}

function New-PraxoMemoryStore {
    Import-PraxoCoreAssembly
    [Praxo.Core.InMemoryMemoryStore]::new()
}

function Add-PraxoMemoryRecord {
    param(
        [Parameter(Mandatory = $true)]$Store,
        [Parameter(Mandatory = $true)][string]$SessionId,
        [Parameter(Mandatory = $true)]$Record
    )
    $Store.Put($SessionId, $Record)
}

function Find-PraxoMemory {
    param(
        [Parameter(Mandatory = $true)]$Store,
        [Parameter(Mandatory = $true)][string]$SessionId,
        [string]$Query = '',
        [int]$Limit = 10
    )
    $Store.Search($SessionId, $Query, $Limit)
}

function New-PraxoPathGrant {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [ValidateSet('read', 'write', 'readwrite')][string]$Access = 'read'
    )
    Import-PraxoCoreAssembly
    $grant = [Praxo.Core.PathGrant]::new()
    $grant.Root = $Root
    $grant.Access = $Access
    $grant
}

function New-PraxoPathChecker {
    param([Parameter(Mandatory = $true)][object[]]$Grants)
    Import-PraxoCoreAssembly
    $list = [System.Collections.Generic.List[Praxo.Core.PathGrant]]::new()
    foreach ($grant in $Grants) { $list.Add($grant) }
    [Praxo.Core.PathChecker]::new($list)
}

function Test-PraxoPath {
    param(
        [Parameter(Mandatory = $true)]$Checker,
        [Parameter(Mandatory = $true)][string]$Target,
        [ValidateSet('read', 'write', 'readwrite')][string]$Access = 'read'
    )
    $Checker.Check($Target, $Access)
}

function New-PraxoCheckpointAllowlist {
    Import-PraxoCoreAssembly
    [Praxo.Core.CheckpointAllowlist]::new()
}

function Register-PraxoCheckpointType {
    param(
        [Parameter(Mandatory = $true)]$Allowlist,
        [Parameter(Mandatory = $true)][string]$TypeName
    )
    $Allowlist.Register($TypeName)
}

function ConvertTo-PraxoCheckpoint {
    param(
        [Parameter(Mandatory = $true)]$Allowlist,
        [Parameter(Mandatory = $true)][string]$TypeName,
        [AllowNull()]$Value
    )
    $Allowlist.Marshal($TypeName, $Value)
}

function ConvertFrom-PraxoCheckpoint {
    param(
        [Parameter(Mandatory = $true)]$Allowlist,
        [Parameter(Mandatory = $true)][string]$Data
    )
    Write-Output -NoEnumerate ($Allowlist.Unmarshal($Data))
}

function New-PraxoContextBudget {
    param(
        [Parameter(Mandatory = $true)][int]$MaxTokens,
        [int]$KeepRecent = 0
    )
    Import-PraxoCoreAssembly
    [Praxo.Core.ContextBudget]::new($MaxTokens, $KeepRecent)
}

function Get-PraxoTokenEstimate {
    param([Parameter(Mandatory = $true)][object[]]$Messages)
    Import-PraxoCoreAssembly
    $list = [System.Collections.Generic.List[Praxo.Core.Message]]::new()
    foreach ($message in $Messages) { $list.Add($message) }
    [Praxo.Core.ContextEstimator]::EstimateTokens($list)
}

function Invoke-PraxoContextCompact {
    param(
        [Parameter(Mandatory = $true)]$Budget,
        [Parameter(Mandatory = $true)][object[]]$Messages
    )
    $list = [System.Collections.Generic.List[Praxo.Core.Message]]::new()
    foreach ($message in $Messages) { $list.Add($message) }
    $result = $Budget.Compact($list)
    [pscustomobject]@{
        Messages = $result.Item1
        Ok = $result.Item2
    }
}

function New-PraxoPiiRedactor {
    Import-PraxoCoreAssembly
    [Praxo.Core.PiiRedactor]::Defaults()
}

function Invoke-PraxoPiiRedaction {
    param(
        [Parameter(Mandatory = $true)]$Redactor,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $Redactor.Redact($Text)
}

function New-PraxoPiiRedactedSink {
    param(
        [Parameter(Mandatory = $true)]$Sink,
        $Redactor
    )
    Import-PraxoCoreAssembly
    if ($null -eq $Redactor) {
        $Redactor = [Praxo.Core.PiiRedactor]::Defaults()
    }
    [Praxo.Core.PiiRedactedSink]::new($Sink, $Redactor)
}

function Get-PraxoStreamKinds {
    Import-PraxoCoreAssembly
    [Praxo.Core.StreamKinds]::All
}

function New-PraxoHarmovelaSinkOptions {
    param(
        [Parameter(Mandatory = $true)][string]$BaseUrl,
        [string]$Source = 'praxo-core',
        [string]$SpecVersion = '0.2',
        [int]$TimeoutSeconds = 30
    )
    Import-PraxoCoreAssembly
    $options = [Praxo.Core.HarmovelaSinkOptions]::new()
    $options.BaseUrl = $BaseUrl
    $options.Source = $Source
    $options.SpecVersion = $SpecVersion
    $options.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    $options
}

function New-PraxoHarmovelaSink {
    param(
        [Parameter(Mandatory = $true)]$Options,
        [scriptblock]$Transport
    )
    Import-PraxoCoreAssembly
    if ($Transport) {
        $delegate = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Transport,
            [Praxo.Core.HarmovelaTransport]
        )
        [Praxo.Core.HarmovelaSink]::new($Options, $delegate)
    } else {
        [Praxo.Core.HarmovelaSink]::new($Options)
    }
}

function Send-PraxoHarmovelaEvent {
    param(
        [Parameter(Mandatory = $true)]$Sink,
        [Parameter(Mandatory = $true)]$Event
    )
    $Sink.Emit($Event)
}

function New-PraxoMcpServerOptions {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [string[]]$Arguments = @(),
        [hashtable]$Environment = @{},
        [string]$WorkingDirectory
    )
    Import-PraxoCoreAssembly
    $options = [Praxo.Core.McpServerOptions]::new()
    $options.Command = $Command
    foreach ($argument in $Arguments) {
        $options.Args.Add($argument)
    }
    if ($Environment.Count -gt 0) {
        $options.Env = @{}
        foreach ($key in $Environment.Keys) {
            $options.Env[$key] = [string]$Environment[$key]
        }
    }
    if ($WorkingDirectory) {
        $options.WorkingDirectory = $WorkingDirectory
    }
    $options
}

function New-PraxoMcpStdioTransport {
    param([Parameter(Mandatory = $true)]$Options)
    Import-PraxoCoreAssembly
    [Praxo.Core.McpStdioTransport]::new($Options)
}

function New-PraxoMcpHttpOptions {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [hashtable]$Headers = @{},
        [string]$ProtocolVersion = '2025-03-26'
    )
    Import-PraxoCoreAssembly
    $options = [Praxo.Core.McpStreamableHttpOptions]::new()
    $options.Endpoint = $Endpoint
    $options.ProtocolVersion = $ProtocolVersion
    if ($Headers.Count -gt 0) {
        $options.Headers = @{}
        foreach ($key in $Headers.Keys) {
            $options.Headers[$key] = [string]$Headers[$key]
        }
    }
    $options
}

function New-PraxoMcpHttpTransport {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [hashtable]$Headers = @{},
        [string]$ProtocolVersion = '2025-03-26'
    )
    Import-PraxoCoreAssembly
    $options = New-PraxoMcpHttpOptions -Endpoint $Endpoint -Headers $Headers `
        -ProtocolVersion $ProtocolVersion
    [Praxo.Core.McpStreamableHttpTransport]::new($options)
}

function Connect-PraxoMcp {
    param(
        [Parameter(Mandatory = $true)]$Transport,
        [int]$TimeoutSeconds = 30,
        [string]$ClientName = 'praxo-core',
        [string]$ClientVersion = '0.6.0',
        [string]$ProtocolVersion = '2024-11-05'
    )
    Import-PraxoCoreAssembly
    $client = [Praxo.Core.McpClient]::new(
        $Transport,
        [TimeSpan]::FromSeconds($TimeoutSeconds),
        $ClientName,
        $ClientVersion,
        $ProtocolVersion
    )
    $null = $client.Connect()
    $client
}

function New-PraxoEffectAssessment {
    param(
        [switch]$EffectVerified,
        [switch]$PreEffectVerified,
        [switch]$RetrySafe
    )
    Import-PraxoCoreAssembly
    [Praxo.Core.ExecutionEffects]::Assess(
        [bool]$EffectVerified,
        [bool]$PreEffectVerified,
        [bool]$RetrySafe
    )
}

function New-PraxoExecutionOutcome {
    param(
        [Parameter(Mandatory = $true)][string]$State,
        [Parameter(Mandatory = $true)][string]$Reason,
        [switch]$EffectVerified,
        [switch]$PreEffectVerified,
        [switch]$RetrySafe
    )
    Import-PraxoCoreAssembly
    [Praxo.Core.ExecutionOutcome]::FromEvidence(
        $State,
        $Reason,
        [bool]$EffectVerified,
        [bool]$PreEffectVerified,
        [bool]$RetrySafe
    )
}

function Get-PraxoMetricLabels {
    param(
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Labels
    )
    Import-PraxoCoreAssembly
    $dictionary = [System.Collections.Generic.Dictionary[string, string]]::new(
        [System.StringComparer]::Ordinal
    )
    foreach ($key in $Labels.Keys) {
        $dictionary[[string]$key] = [string]$Labels[$key]
    }
    [Praxo.Core.ExecutionMetricLabels]::Project($dictionary)
}

function New-PraxoMemoryOutcomeLedger {
    Import-PraxoCoreAssembly
    [Praxo.Core.MemoryOutcomeLedger]::new()
}

function New-PraxoOutcomeRecord {
    param(
        [Parameter(Mandatory = $true)][string]$RunId,
        [string]$SessionId = '',
        [Parameter(Mandatory = $true)][string]$State,
        [Parameter(Mandatory = $true)][string]$Reason,
        [ValidateSet('committed', 'no-effect', 'unknown', 'NoEffect')]
        [string]$EffectCertainty = 'unknown',
        [switch]$RetryAuthorized
    )
    Import-PraxoCoreAssembly
    $certainty = [Praxo.Core.EffectCertainty]::Unknown
    switch ($EffectCertainty.ToLowerInvariant()) {
        'committed' { $certainty = [Praxo.Core.EffectCertainty]::Committed }
        'no-effect' { $certainty = [Praxo.Core.EffectCertainty]::NoEffect }
        'noeffect' { $certainty = [Praxo.Core.EffectCertainty]::NoEffect }
        'unknown' { $certainty = [Praxo.Core.EffectCertainty]::Unknown }
    }
    [Praxo.Core.OutcomeRecord]::new(
        $RunId,
        $SessionId,
        $State,
        $Reason,
        $certainty,
        [bool]$RetryAuthorized
    )
}

function Get-PraxoExecutionDeadline {
    Import-PraxoCoreAssembly
    [pscustomobject]@{
        Active = [Praxo.Core.ExecutionDeadline]::Active
        Expired = [Praxo.Core.ExecutionDeadline]::Expired
        Owned = [Praxo.Core.ExecutionDeadline]::Owned
        Remaining = [Praxo.Core.ExecutionDeadline]::Remaining
    }
}

function Get-PraxoExecutionCorrelation {
    Import-PraxoCoreAssembly
    $current = [Praxo.Core.ExecutionCorrelation]::Current
    if ($null -eq $current) {
        return $null
    }
    [pscustomobject]@{
        RunId = $current.RunId
        RootRunId = $current.RootRunId
        ParentRunId = $current.ParentRunId
        SessionId = $current.SessionId
    }
}

function Get-PraxoSecondaryErrors {
    param([AllowNull()][System.Exception]$Exception)
    Import-PraxoCoreAssembly
    if ($null -eq $Exception) {
        return @()
    }
    [Praxo.Core.MemoryOutcomeLedger]::SecondaryErrors($Exception)
}

function Get-PraxoMcpTools {
    param([Parameter(Mandatory = $true)]$Client)
    $Client.ListTools()
}

function Invoke-PraxoMcpTool {
    param(
        [Parameter(Mandatory = $true)]$Client,
        [Parameter(Mandatory = $true)][string]$Name,
        [hashtable]$Arguments = @{}
    )
    $json = ConvertTo-Json -InputObject $Arguments -Compress -Depth 20
    $object = [System.Text.Json.Nodes.JsonNode]::Parse($json).AsObject()
    $Client.CallTool($Name, $object)
}

function Close-PraxoMcp {
    param([Parameter(Mandatory = $true)]$Client)
    $Client.Dispose()
}

Export-ModuleMember -Function (@(
    'Get-PraxoCoreInfo',
    'Get-PraxoErrorClass',
    'New-PraxoEffectAssessment',
    'New-PraxoExecutionOutcome',
    'Get-PraxoMetricLabels',
    'New-PraxoMemoryOutcomeLedger',
    'New-PraxoOutcomeRecord',
    'Get-PraxoExecutionDeadline',
    'Get-PraxoExecutionCorrelation',
    'Get-PraxoSecondaryErrors',
    'New-PraxoStaticModel',
    'New-PraxoSession',
    'New-PraxoToolScope',
    'New-PraxoAgentOptions',
    'New-PraxoLifecycleObserver',
    'New-PraxoInterruptDecision',
    'New-PraxoInterruptHandler',
    'New-PraxoInterruptApproval',
    'Add-PraxoInterruptTool',
    'New-PraxoAgent',
    'Invoke-PraxoAgent',
    'Invoke-PraxoAgentStream',
    'New-PraxoToolRegistry',
    'New-PraxoFuncTool',
    'Register-PraxoTool',
    'ConvertFrom-PraxoJson',
    'ConvertTo-PraxoJson',
    'Test-PraxoJsonSchema',
    'Get-PraxoToolCall',
    'Remove-PraxoToolCallMarkup',
    'Get-PraxoPluginManifest',
    'New-PraxoMemoryRecord',
    'New-PraxoMemoryStore',
    'Add-PraxoMemoryRecord',
    'Find-PraxoMemory',
    'New-PraxoPathGrant',
    'New-PraxoPathChecker',
    'Test-PraxoPath',
    'New-PraxoCheckpointAllowlist',
    'Register-PraxoCheckpointType',
    'ConvertTo-PraxoCheckpoint',
    'ConvertFrom-PraxoCheckpoint',
    'New-PraxoContextBudget',
    'Get-PraxoTokenEstimate',
    'Invoke-PraxoContextCompact',
    'New-PraxoPiiRedactor',
    'Invoke-PraxoPiiRedaction',
    'New-PraxoPiiRedactedSink',
    'Get-PraxoStreamKinds',
    'New-PraxoHarmovelaSinkOptions',
    'New-PraxoHarmovelaSink',
    'Send-PraxoHarmovelaEvent',
    'New-PraxoMcpServerOptions',
    'New-PraxoMcpStdioTransport',
    'New-PraxoMcpHttpOptions',
    'New-PraxoMcpHttpTransport',
    'Connect-PraxoMcp',
    'Get-PraxoMcpTools',
    'Invoke-PraxoMcpTool',
    'Close-PraxoMcp',
    'New-PraxoConfigBindings',
    'Test-PraxoConfigDocument',
    'Import-PraxoConfigAssembly',
    'Close-PraxoConfigAssembly',
    'New-PraxoDelegationLimits',
    'ConvertFrom-PraxoDelegationLimits',
    'New-PraxoGovernedDelegation',
    'Invoke-PraxoDelegationLaunch',
    'Invoke-PraxoDelegationCancel',
    'Get-PraxoDelegationTask',
    'Get-PraxoDelegationNode',
    'New-PraxoDelegationCall',
    'Invoke-PraxoDelegationDispatch',
    'Invoke-PraxoDelegationRelease',
    'Get-PraxoDelegationUsage',
    'Close-PraxoGovernedDelegation',
    'Test-PraxoCorrelationSnapshot',
    'New-PraxoCorrelationRun',
    'New-PraxoCorrelationAction',
    'New-PraxoCorrelationAttempt',
    'Test-PraxoCorrelationRetry',
    'New-PraxoCorrelationResumedRun',
    'Add-PraxoCorrelationCausalLink',
    'Add-PraxoCorrelationDomainRef',
    'Resolve-PraxoCorrelationContext',
    'ConvertTo-PraxoCorrelationProjection',
    'ConvertFrom-PraxoCorrelationTraceParent',
    'ConvertTo-PraxoCorrelationTraceParent',
    'ConvertFrom-PraxoCorrelationTraceState',
    'ConvertTo-PraxoCorrelationObservation',
    'ConvertFrom-PraxoCorrelationObservation',
    'ConvertTo-PraxoCorrelationEnvelope',
    'ConvertFrom-PraxoCorrelationEnvelope',
    'ConvertTo-PraxoCorrelationWorker',
    'ConvertFrom-PraxoCorrelationWorker',
    'ConvertTo-PraxoCorrelationMcpMeta',
    'ConvertFrom-PraxoCorrelationMcpMeta',
    'Import-PraxoCorrelationContext',
    'Import-PraxoCorrelationWorkerContext',
    'Import-PraxoCorrelationMcpContext',
    'ConvertTo-PraxoCorrelationRef',
    'ConvertTo-PraxoCorrelationNomivelaEvidence',
    'ConvertTo-PraxoCorrelationEidovelaContext',
    'ConvertTo-PraxoCorrelationSymbivelaRecord',
    'ConvertTo-PraxoCorrelationRheovelaRecord',
    'ConvertTo-PraxoCorrelationAegivelaRecord',
    'ConvertTo-PraxoCorrelationHarmovelaEnvelope',
    'ConvertTo-PraxoCorrelationOntovelaAssertion',
    'ConvertTo-PraxoCorrelationOntovelaEffect',
    'ConvertTo-PraxoCorrelationKelivelaRecord'
) + $script:PraxoAdapterExports)
