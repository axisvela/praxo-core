$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-Spec05True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

$specRoot = if ($env:PRAXO_SPEC_ROOT) {
    (Resolve-Path -LiteralPath $env:PRAXO_SPEC_ROOT).Path
} else {
    (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path
}
$contractDir = Join-Path $specRoot 'spec/contract-0.5.0'
if (-not (Test-Path -LiteralPath (Join-Path $contractDir 'profile.json'))) {
    $contractDir = Join-Path $specRoot 'contract-0.5.0'
}
Assert-Spec05True (Test-Path -LiteralPath (Join-Path $contractDir 'profile.json')) 'contract-0.5.0 fixtures'

function Get-Spec05Bool {
    param($Node)
    if ($null -eq $Node) { return $false }
    if ($Node -is [System.Text.Json.Nodes.JsonValue]) {
        try { return $Node.GetValue[bool]() } catch { return $false }
    }
    return [bool]$Node
}

function Get-Spec05Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object -or $Object -isnot [System.Text.Json.Nodes.JsonObject]) { return $null }
    if (-not $Object.ContainsKey($Name)) { return $null }
    $value = $Object[$Name]
    if ($null -eq $value) { return $null }
    Write-Output -NoEnumerate -InputObject $value
}

function Invoke-Spec05Op {
    param([string]$Op, $InputNode)
    switch ($Op) {
        'validate' {
            $untrusted = Get-Spec05Bool (Get-Spec05Prop $InputNode 'untrusted')
            return Test-PraxoCorrelationSnapshot -Snapshot (Get-Spec05Prop $InputNode 'snapshot') -Untrusted:$untrusted
        }
        'start_run' {
            $parameters = @{
                Parent = Get-Spec05Prop $InputNode 'parent'
                RunId = Get-Spec05Prop $InputNode 'run_id'
            }
            $session = Get-Spec05Prop $InputNode 'session_id'
            $hostNode = Get-Spec05Prop $InputNode 'host'
            if ($InputNode.ContainsKey('session_id')) { $parameters.SessionId = $session }
            if ($InputNode.ContainsKey('host')) { $parameters.HostContext = $hostNode }
            return New-PraxoCorrelationRun @parameters
        }
        'start_action' {
            return New-PraxoCorrelationAction -Snapshot (Get-Spec05Prop $InputNode 'snapshot') -ActionId (Get-Spec05Prop $InputNode 'action_id')
        }
        'start_attempt' {
            return New-PraxoCorrelationAttempt -Snapshot (Get-Spec05Prop $InputNode 'snapshot') -AttemptId (Get-Spec05Prop $InputNode 'attempt_id')
        }
        'authorize_retry' {
            return Test-PraxoCorrelationRetry -EffectCertainty (Get-Spec05Prop $InputNode 'effectCertainty') `
                -Idempotent:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'idempotent')) `
                -HasIdempotencyKey:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'hasIdempotencyKey')) `
                -Reconciled:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'reconciled')) `
                -EffectConfirmedAbsent:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'effectConfirmedAbsent'))
        }
        'resume_run' {
            $parameters = @{
                Previous = Get-Spec05Prop $InputNode 'previous'
                NewRunId = Get-Spec05Prop $InputNode 'new_run_id'
            }
            if ($InputNode.ContainsKey('checkpoint_ref')) { $parameters.CheckpointRef = Get-Spec05Prop $InputNode 'checkpoint_ref' }
            if ($InputNode.ContainsKey('relation')) { $parameters.Relation = Get-Spec05Prop $InputNode 'relation' }
            if ($InputNode.ContainsKey('host_scope_ref')) { $parameters.HostScopeRef = Get-Spec05Prop $InputNode 'host_scope_ref' }
            return New-PraxoCorrelationResumedRun @parameters
        }
        'add_causal_link' {
            return Add-PraxoCorrelationCausalLink -Snapshot (Get-Spec05Prop $InputNode 'snapshot') `
                -Link (Get-Spec05Prop $InputNode 'link') `
                -Untrusted:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'untrusted'))
        }
        'add_domain_ref' {
            return Add-PraxoCorrelationDomainRef -Snapshot (Get-Spec05Prop $InputNode 'snapshot') `
                -Reference (Get-Spec05Prop $InputNode 'ref') `
                -Untrusted:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'untrusted'))
        }
        'resolve_context' {
            return Resolve-PraxoCorrelationContext -Explicit (Get-Spec05Prop $InputNode 'explicit') `
                -Ambient (Get-Spec05Prop $InputNode 'ambient') `
                -UntrustedExplicit:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'untrusted_explicit'))
        }
        'project' {
            return ConvertTo-PraxoCorrelationProjection -Snapshot (Get-Spec05Prop $InputNode 'snapshot') `
                -IncludeScopeRef:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'include_scope_ref')) `
                -IncludeDomainRefs:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'include_domain_refs'))
        }
        'validate_traceparent' { return ConvertFrom-PraxoCorrelationTraceParent -TraceParent $InputNode }
        'format_traceparent' {
            $parameters = @{
                TraceId = Get-Spec05Prop $InputNode 'trace_id'
                SpanId = Get-Spec05Prop $InputNode 'span_id'
            }
            if ($InputNode.ContainsKey('flags')) { $parameters.Flags = Get-Spec05Prop $InputNode 'flags' }
            return ConvertTo-PraxoCorrelationTraceParent @parameters
        }
        'validate_tracestate' { return ConvertFrom-PraxoCorrelationTraceState -TraceState $InputNode }
        'encode_observation' {
            $parameters = @{}
            foreach ($pair in @(@('trace_id', 'TraceId'), @('span_id', 'SpanId'), @('flags', 'Flags'), @('tracestate', 'TraceState'), @('traceparent', 'TraceParent'))) {
                if ($InputNode.ContainsKey($pair[0])) { $parameters[$pair[1]] = Get-Spec05Prop $InputNode $pair[0] }
            }
            return ConvertTo-PraxoCorrelationObservation @parameters
        }
        'decode_observation' { return ConvertFrom-PraxoCorrelationObservation -Headers $InputNode }
        'encode_envelope' {
            return ConvertTo-PraxoCorrelationEnvelope -Snapshot (Get-Spec05Prop $InputNode 'snapshot')
        }
        'decode_envelope' { return ConvertFrom-PraxoCorrelationEnvelope -Envelope $InputNode }
        'encode_worker' {
            return ConvertTo-PraxoCorrelationWorker -Snapshot (Get-Spec05Prop $InputNode 'snapshot')
        }
        'decode_worker' {
            return ConvertFrom-PraxoCorrelationWorker -Payload (Get-Spec05Prop $InputNode 'payload')
        }
        'encode_mcp_meta' {
            return ConvertTo-PraxoCorrelationMcpMeta -Snapshot (Get-Spec05Prop $InputNode 'snapshot')
        }
        'decode_mcp_meta' { return ConvertFrom-PraxoCorrelationMcpMeta -Meta $InputNode }
        'adopt_worker_context' {
            $parameters = @{
                Payload = Get-Spec05Prop $InputNode 'payload'
                LocalRunId = Get-Spec05Prop $InputNode 'local_run_id'
            }
            if ($InputNode.ContainsKey('session_id')) { $parameters.SessionId = Get-Spec05Prop $InputNode 'session_id' }
            if ($InputNode.ContainsKey('host_scope_ref')) { $parameters.HostScopeRef = Get-Spec05Prop $InputNode 'host_scope_ref' }
            return Import-PraxoCorrelationWorkerContext @parameters
        }
        'adopt_mcp_context' {
            $parameters = @{
                Meta = Get-Spec05Prop $InputNode 'meta'
                LocalRunId = Get-Spec05Prop $InputNode 'local_run_id'
            }
            if ($InputNode.ContainsKey('session_id')) { $parameters.SessionId = Get-Spec05Prop $InputNode 'session_id' }
            if ($InputNode.ContainsKey('host_scope_ref')) { $parameters.HostScopeRef = Get-Spec05Prop $InputNode 'host_scope_ref' }
            return Import-PraxoCorrelationMcpContext @parameters
        }
        'map_ref' {
            return ConvertTo-PraxoCorrelationRef -Product (Get-Spec05Prop $InputNode 'product') `
                -Kind (Get-Spec05Prop $InputNode 'kind') -Record (Get-Spec05Prop $InputNode 'record') `
                -Trusted:(Get-Spec05Bool (Get-Spec05Prop $InputNode 'trusted'))
        }
        'map_nomivela_evidence' { return ConvertTo-PraxoCorrelationNomivelaEvidence -Record (Get-Spec05Prop $InputNode 'record') }
        'map_eidovela_context' {
            return ConvertTo-PraxoCorrelationEidovelaContext -Record (Get-Spec05Prop $InputNode 'record') -Profile (Get-Spec05Prop $InputNode 'profile')
        }
        'map_symbivela_record' { return ConvertTo-PraxoCorrelationSymbivelaRecord -Record (Get-Spec05Prop $InputNode 'record') }
        'map_rheovela_record' { return ConvertTo-PraxoCorrelationRheovelaRecord -Record (Get-Spec05Prop $InputNode 'record') }
        'map_aegivela_record' { return ConvertTo-PraxoCorrelationAegivelaRecord -Record (Get-Spec05Prop $InputNode 'record') }
        'map_harmovela_envelope' { return ConvertTo-PraxoCorrelationHarmovelaEnvelope -Record (Get-Spec05Prop $InputNode 'record') }
        'map_ontovela_assertion' { return ConvertTo-PraxoCorrelationOntovelaAssertion -Record (Get-Spec05Prop $InputNode 'record') }
        'map_ontovela_effect' { return ConvertTo-PraxoCorrelationOntovelaEffect -Record (Get-Spec05Prop $InputNode 'record') }
        'map_kelivela_record' { return ConvertTo-PraxoCorrelationKelivelaRecord -Record (Get-Spec05Prop $InputNode 'record') }
    }
    throw "unknown vector op: $Op"
}

$total = 0
foreach ($name in @('correlation.json', 'propagation.json', 'mapping.json')) {
    $path = Join-Path $contractDir $name
    $fixture = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $path -Raw))
    Assert-Spec05True ($fixture['specVersion'].GetValue[string]() -eq '0.5.0') "$name specVersion"
    foreach ($case in $fixture['cases'].AsArray()) {
        $id = $case['id'].GetValue[string]()
        $op = $case['op'].GetValue[string]()
        $inputNode = $case['input']
        $expected = $case['expect']
        $expectedOk = $expected['ok'].GetValue[bool]()
        $actual = $null
        $actualCode = $null
        try {
            $actual = Invoke-Spec05Op -Op $op -InputNode $inputNode
        } catch {
            $base = $_.Exception.GetBaseException()
            if ($base -is [Praxo.Core.Correlation.CorrelationException]) {
                $actualCode = $base.Code
            } else {
                throw
            }
        }
        if ($expectedOk) {
            Assert-Spec05True ($null -eq $actualCode) "${name}/${id}: expected success, got $actualCode"
            $expectedResult = $expected['result']
            if ($actual -is [string]) {
                Assert-Spec05True ($expectedResult -is [System.Text.Json.Nodes.JsonValue]) "${name}/${id}: expected result type"
                Assert-Spec05True ($actual -eq $expectedResult.GetValue[string]()) "${name}/${id}: result mismatch"
            } else {
                $actualNode = [System.Text.Json.Nodes.JsonNode]$actual
                Assert-Spec05True ([System.Text.Json.Nodes.JsonNode]::DeepEquals($actualNode, $expectedResult)) "${name}/${id}: result mismatch"
            }
        } else {
            Assert-Spec05True ($null -ne $actualCode) "${name}/${id}: expected failure"
            $expectedCode = $expected['code'].GetValue[string]()
            Assert-Spec05True ($actualCode -eq $expectedCode) "${name}/${id}: code $actualCode != $expectedCode"
        }
        $total++
    }
}
Assert-Spec05True ($total -eq 56) "expected 56 correlation vectors, got $total"

$root = New-PraxoCorrelationRun -RunId 'run-ps' -SessionId 'session-ps'
Assert-Spec05True ($root['runId'].GetValue[string]() -eq 'run-ps') 'typed start run'
$action = New-PraxoCorrelationAction -Snapshot $root -ActionId 'action-ps'
$attempt = New-PraxoCorrelationAttempt -Snapshot $action -AttemptId 'attempt-ps'
Assert-Spec05True ($attempt['attemptId'].GetValue[string]() -eq 'attempt-ps') 'typed attempt'
$conflictCode = $null
try {
    Resolve-PraxoCorrelationContext -Explicit ([System.Text.Json.Nodes.JsonNode]::Parse('{"runId":"run-1","rootRunId":"run-1"}')) `
        -Ambient ([System.Text.Json.Nodes.JsonNode]::Parse('{"runId":"run-2","rootRunId":"run-2"}'))
} catch {
    $base = $_.Exception.GetBaseException()
    if ($base -is [Praxo.Core.Correlation.CorrelationException]) { $conflictCode = $base.Code } else { throw }
}
Assert-Spec05True ($conflictCode -eq 'AGENT_CORRELATION_CONFLICT') 'typed conflict code'
$linked = Add-PraxoCorrelationCausalLink -Snapshot $attempt -Link ([System.Text.Json.Nodes.JsonNode]::Parse('{"type":"authorized-by","target":{"source":"aegivela","type":"policyDecision","id":"dec-1"}}'))
Assert-Spec05True ($linked['causalLinks'].AsArray().Count -eq 1) 'typed causal link'
$worker = ConvertTo-PraxoCorrelationWorker -Snapshot $linked
Assert-Spec05True ($worker -is [string] -and $worker.Contains('praxo/correlation')) 'typed worker encoding'
$adopted = Import-PraxoCorrelationWorkerContext -Payload $worker -LocalRunId 'run-ps-local'
Assert-Spec05True ($adopted['runId'].GetValue[string]() -eq 'run-ps-local') 'typed worker adoption'
$trace = ConvertFrom-PraxoCorrelationTraceParent -TraceParent '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'
Assert-Spec05True ($trace['sampled'].GetValue[bool]()) 'typed traceparent'

& (Join-Path $PSScriptRoot 'spec05_correlation_cor.ps1') -ContractDir $contractDir
Write-Output "PowerShell spec05 correlation tests passed (56 vectors, 24 cor scenarios)"
