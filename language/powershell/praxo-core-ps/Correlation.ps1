function ConvertTo-PraxoCorrelationNode {
    param([AllowNull()]$Value)
    Import-PraxoCoreAssembly
    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [System.Text.Json.Nodes.JsonNode]) {
        Write-Output -NoEnumerate -InputObject ($Value.DeepClone())
        return
    }
    if ($Value -is [string]) {
        try {
            $node = [System.Text.Json.Nodes.JsonNode]::Parse($Value)
            Write-Output -NoEnumerate -InputObject $node
            return
        } catch {
            Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonValue]::Create($Value))
            return
        }
    }
    $json = ConvertTo-Json -InputObject $Value -Depth 100 -Compress
    $node = [System.Text.Json.Nodes.JsonNode]::Parse($json)
    Write-Output -NoEnumerate -InputObject $node
}

function ConvertTo-PraxoCorrelationScalar {
    param([AllowNull()]$Value)
    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [System.Text.Json.Nodes.JsonNode]) {
        Write-Output -NoEnumerate -InputObject ($Value.DeepClone())
        return
    }
    if ($Value -is [bool]) {
        Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonValue]::Create([bool]$Value))
        return
    }
    if ($Value -is [string]) {
        Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonValue]::Create([string]$Value))
        return
    }
    if ($Value -is [int] -or $Value -is [long]) {
        Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonValue]::Create([long]$Value))
        return
    }
    if ($Value -is [double] -or $Value -is [float] -or $Value -is [decimal]) {
        Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonValue]::Create([double]$Value))
        return
    }
    ConvertTo-PraxoCorrelationNode $Value
}

function Invoke-PraxoCorrelationOperation {
    param(
        [Parameter(Mandatory = $true)][string]$Operation,
        [AllowNull()]$InputNode
    )
    Import-PraxoCoreAssembly
    $result = [Praxo.Core.Correlation.CorrelationProfile]::Execute($Operation, $InputNode)
    Write-Output -NoEnumerate -InputObject $result
}

function New-PraxoCorrelationInput {
    Write-Output -NoEnumerate -InputObject ([System.Text.Json.Nodes.JsonObject]::new())
}

function Test-PraxoCorrelationSnapshot {
    param(
        [AllowNull()]$Snapshot,
        [switch]$Untrusted
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['untrusted'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Untrusted)
    Invoke-PraxoCorrelationOperation -Operation 'validate' -InputNode $request
}

function New-PraxoCorrelationRun {
    param(
        [AllowNull()]$Parent,
        [AllowNull()]$RunId,
        [AllowNull()]$SessionId,
        [AllowNull()]$HostContext
    )
    $request = New-PraxoCorrelationInput
    $request['parent'] = ConvertTo-PraxoCorrelationNode $Parent
    $request['run_id'] = ConvertTo-PraxoCorrelationScalar $RunId
    if ($PSBoundParameters.ContainsKey('SessionId')) {
        $request['session_id'] = ConvertTo-PraxoCorrelationScalar $SessionId
    }
    if ($PSBoundParameters.ContainsKey('HostContext')) {
        $request['host'] = ConvertTo-PraxoCorrelationNode $HostContext
    }
    Invoke-PraxoCorrelationOperation -Operation 'start_run' -InputNode $request
}

function New-PraxoCorrelationAction {
    param(
        [AllowNull()]$Snapshot,
        [AllowNull()]$ActionId
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['action_id'] = ConvertTo-PraxoCorrelationScalar $ActionId
    Invoke-PraxoCorrelationOperation -Operation 'start_action' -InputNode $request
}

function New-PraxoCorrelationAttempt {
    param(
        [AllowNull()]$Snapshot,
        [AllowNull()]$AttemptId
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['attempt_id'] = ConvertTo-PraxoCorrelationScalar $AttemptId
    Invoke-PraxoCorrelationOperation -Operation 'start_attempt' -InputNode $request
}

function Test-PraxoCorrelationRetry {
    param(
        [AllowNull()]$EffectCertainty,
        [switch]$Idempotent,
        [switch]$HasIdempotencyKey,
        [switch]$Reconciled,
        [switch]$EffectConfirmedAbsent
    )
    $request = New-PraxoCorrelationInput
    $request['effectCertainty'] = ConvertTo-PraxoCorrelationScalar $EffectCertainty
    $request['idempotent'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Idempotent)
    $request['hasIdempotencyKey'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$HasIdempotencyKey)
    $request['reconciled'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Reconciled)
    $request['effectConfirmedAbsent'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$EffectConfirmedAbsent)
    Invoke-PraxoCorrelationOperation -Operation 'authorize_retry' -InputNode $request
}

function New-PraxoCorrelationResumedRun {
    param(
        [AllowNull()]$Previous,
        [AllowNull()]$NewRunId,
        [AllowNull()]$CheckpointRef,
        [AllowNull()]$Relation = 'resume-of',
        [AllowNull()]$HostScopeRef
    )
    $request = New-PraxoCorrelationInput
    $request['previous'] = ConvertTo-PraxoCorrelationNode $Previous
    $request['new_run_id'] = ConvertTo-PraxoCorrelationScalar $NewRunId
    if ($PSBoundParameters.ContainsKey('CheckpointRef')) {
        $request['checkpoint_ref'] = ConvertTo-PraxoCorrelationNode $CheckpointRef
    }
    $request['relation'] = ConvertTo-PraxoCorrelationScalar $Relation
    if ($PSBoundParameters.ContainsKey('HostScopeRef')) {
        $request['host_scope_ref'] = ConvertTo-PraxoCorrelationNode $HostScopeRef
    }
    Invoke-PraxoCorrelationOperation -Operation 'resume_run' -InputNode $request
}

function Add-PraxoCorrelationCausalLink {
    param(
        [AllowNull()]$Snapshot,
        [AllowNull()]$Link,
        [switch]$Untrusted
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['link'] = ConvertTo-PraxoCorrelationNode $Link
    $request['untrusted'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Untrusted)
    Invoke-PraxoCorrelationOperation -Operation 'add_causal_link' -InputNode $request
}

function Add-PraxoCorrelationDomainRef {
    param(
        [AllowNull()]$Snapshot,
        [AllowNull()]$Reference,
        [switch]$Untrusted
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['ref'] = ConvertTo-PraxoCorrelationNode $Reference
    $request['untrusted'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Untrusted)
    Invoke-PraxoCorrelationOperation -Operation 'add_domain_ref' -InputNode $request
}

function Resolve-PraxoCorrelationContext {
    param(
        [AllowNull()]$Explicit,
        [AllowNull()]$Ambient,
        [switch]$UntrustedExplicit
    )
    $request = New-PraxoCorrelationInput
    $request['explicit'] = ConvertTo-PraxoCorrelationNode $Explicit
    $request['ambient'] = ConvertTo-PraxoCorrelationNode $Ambient
    $request['untrusted_explicit'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$UntrustedExplicit)
    Invoke-PraxoCorrelationOperation -Operation 'resolve_context' -InputNode $request
}

function ConvertTo-PraxoCorrelationProjection {
    param(
        [AllowNull()]$Snapshot,
        [switch]$IncludeScopeRef,
        [switch]$IncludeDomainRefs
    )
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $request['include_scope_ref'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$IncludeScopeRef)
    $request['include_domain_refs'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$IncludeDomainRefs)
    Invoke-PraxoCorrelationOperation -Operation 'project' -InputNode $request
}

function ConvertFrom-PraxoCorrelationTraceParent {
    param([AllowNull()]$TraceParent)
    $value = if ($TraceParent -is [System.Text.Json.Nodes.JsonNode]) {
        $TraceParent
    } elseif ($null -eq $TraceParent) {
        $null
    } else {
        [System.Text.Json.Nodes.JsonValue]::Create([string]$TraceParent)
    }
    Invoke-PraxoCorrelationOperation -Operation 'validate_traceparent' -InputNode $value
}

function ConvertTo-PraxoCorrelationTraceParent {
    param(
        [AllowNull()]$TraceId,
        [AllowNull()]$SpanId,
        [AllowNull()]$Flags
    )
    $request = New-PraxoCorrelationInput
    $request['trace_id'] = ConvertTo-PraxoCorrelationScalar $TraceId
    $request['span_id'] = ConvertTo-PraxoCorrelationScalar $SpanId
    if ($PSBoundParameters.ContainsKey('Flags')) {
        $request['flags'] = ConvertTo-PraxoCorrelationScalar $Flags
    }
    $result = [Praxo.Core.Correlation.CorrelationProfile]::Execute('format_traceparent', $request)
    $result.GetValue[string]()
}

function ConvertFrom-PraxoCorrelationTraceState {
    param([AllowNull()]$TraceState)
    $value = if ($null -eq $TraceState) {
        $null
    } elseif ($TraceState -is [System.Text.Json.Nodes.JsonNode]) {
        $TraceState
    } else {
        [System.Text.Json.Nodes.JsonValue]::Create([string]$TraceState)
    }
    Invoke-PraxoCorrelationOperation -Operation 'validate_tracestate' -InputNode $value
}

function ConvertTo-PraxoCorrelationObservation {
    param(
        [AllowNull()]$TraceId,
        [AllowNull()]$SpanId,
        [AllowNull()]$Flags,
        [AllowNull()]$TraceState,
        [AllowNull()]$TraceParent
    )
    $request = New-PraxoCorrelationInput
    if ($PSBoundParameters.ContainsKey('TraceId')) {
        $request['trace_id'] = ConvertTo-PraxoCorrelationScalar $TraceId
    }
    if ($PSBoundParameters.ContainsKey('SpanId')) {
        $request['span_id'] = ConvertTo-PraxoCorrelationScalar $SpanId
    }
    if ($PSBoundParameters.ContainsKey('Flags')) {
        $request['flags'] = ConvertTo-PraxoCorrelationScalar $Flags
    }
    if ($PSBoundParameters.ContainsKey('TraceState')) {
        $request['tracestate'] = ConvertTo-PraxoCorrelationScalar $TraceState
    }
    if ($PSBoundParameters.ContainsKey('TraceParent')) {
        $request['traceparent'] = ConvertTo-PraxoCorrelationScalar $TraceParent
    }
    Invoke-PraxoCorrelationOperation -Operation 'encode_observation' -InputNode $request
}

function ConvertFrom-PraxoCorrelationObservation {
    param([AllowNull()]$Headers)
    Invoke-PraxoCorrelationOperation -Operation 'decode_observation' -InputNode (ConvertTo-PraxoCorrelationNode $Headers)
}

function ConvertTo-PraxoCorrelationEnvelope {
    param([AllowNull()]$Snapshot)
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    Invoke-PraxoCorrelationOperation -Operation 'encode_envelope' -InputNode $request
}

function ConvertFrom-PraxoCorrelationEnvelope {
    param([AllowNull()]$Envelope)
    Invoke-PraxoCorrelationOperation -Operation 'decode_envelope' -InputNode (ConvertTo-PraxoCorrelationNode $Envelope)
}

function ConvertTo-PraxoCorrelationWorker {
    param([AllowNull()]$Snapshot)
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    $result = [Praxo.Core.Correlation.CorrelationProfile]::Execute('encode_worker', $request)
    $result.GetValue[string]()
}

function ConvertFrom-PraxoCorrelationWorker {
    param([AllowNull()]$Payload)
    $request = New-PraxoCorrelationInput
    $request['payload'] = ConvertTo-PraxoCorrelationScalar $Payload
    Invoke-PraxoCorrelationOperation -Operation 'decode_worker' -InputNode $request
}

function ConvertTo-PraxoCorrelationMcpMeta {
    param([AllowNull()]$Snapshot)
    $request = New-PraxoCorrelationInput
    $request['snapshot'] = ConvertTo-PraxoCorrelationNode $Snapshot
    Invoke-PraxoCorrelationOperation -Operation 'encode_mcp_meta' -InputNode $request
}

function ConvertFrom-PraxoCorrelationMcpMeta {
    param([AllowNull()]$Meta)
    Invoke-PraxoCorrelationOperation -Operation 'decode_mcp_meta' -InputNode (ConvertTo-PraxoCorrelationNode $Meta)
}

function Import-PraxoCorrelationContext {
    param(
        [AllowNull()]$Incoming,
        [AllowNull()]$LocalRunId,
        [AllowNull()]$SessionId,
        [AllowNull()]$HostScopeRef
    )
    $request = New-PraxoCorrelationInput
    $request['incoming'] = ConvertTo-PraxoCorrelationNode $Incoming
    $request['local_run_id'] = ConvertTo-PraxoCorrelationScalar $LocalRunId
    if ($PSBoundParameters.ContainsKey('SessionId')) {
        $request['session_id'] = ConvertTo-PraxoCorrelationScalar $SessionId
    }
    if ($PSBoundParameters.ContainsKey('HostScopeRef')) {
        $request['host_scope_ref'] = ConvertTo-PraxoCorrelationNode $HostScopeRef
    }
    Invoke-PraxoCorrelationOperation -Operation 'adopt_context' -InputNode $request
}

function Import-PraxoCorrelationWorkerContext {
    param(
        [AllowNull()]$Payload,
        [AllowNull()]$LocalRunId,
        [AllowNull()]$SessionId,
        [AllowNull()]$HostScopeRef
    )
    $request = New-PraxoCorrelationInput
    $request['payload'] = ConvertTo-PraxoCorrelationScalar $Payload
    $request['local_run_id'] = ConvertTo-PraxoCorrelationScalar $LocalRunId
    if ($PSBoundParameters.ContainsKey('SessionId')) {
        $request['session_id'] = ConvertTo-PraxoCorrelationScalar $SessionId
    }
    if ($PSBoundParameters.ContainsKey('HostScopeRef')) {
        $request['host_scope_ref'] = ConvertTo-PraxoCorrelationNode $HostScopeRef
    }
    Invoke-PraxoCorrelationOperation -Operation 'adopt_worker_context' -InputNode $request
}

function Import-PraxoCorrelationMcpContext {
    param(
        [AllowNull()]$Meta,
        [AllowNull()]$LocalRunId,
        [AllowNull()]$SessionId,
        [AllowNull()]$HostScopeRef
    )
    $request = New-PraxoCorrelationInput
    $request['meta'] = ConvertTo-PraxoCorrelationNode $Meta
    $request['local_run_id'] = ConvertTo-PraxoCorrelationScalar $LocalRunId
    if ($PSBoundParameters.ContainsKey('SessionId')) {
        $request['session_id'] = ConvertTo-PraxoCorrelationScalar $SessionId
    }
    if ($PSBoundParameters.ContainsKey('HostScopeRef')) {
        $request['host_scope_ref'] = ConvertTo-PraxoCorrelationNode $HostScopeRef
    }
    Invoke-PraxoCorrelationOperation -Operation 'adopt_mcp_context' -InputNode $request
}

function ConvertTo-PraxoCorrelationRef {
    param(
        [AllowNull()]$Product,
        [AllowNull()]$Kind,
        [AllowNull()]$Record,
        [switch]$Trusted
    )
    $request = New-PraxoCorrelationInput
    $request['product'] = ConvertTo-PraxoCorrelationScalar $Product
    $request['kind'] = ConvertTo-PraxoCorrelationScalar $Kind
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    $request['trusted'] = [System.Text.Json.Nodes.JsonValue]::Create([bool]$Trusted)
    Invoke-PraxoCorrelationOperation -Operation 'map_ref' -InputNode $request
}

function ConvertTo-PraxoCorrelationNomivelaEvidence {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_nomivela_evidence' -InputNode $request
}

function ConvertTo-PraxoCorrelationEidovelaContext {
    param([AllowNull()]$Record, [AllowNull()]$Profile)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    $request['profile'] = ConvertTo-PraxoCorrelationScalar $Profile
    Invoke-PraxoCorrelationOperation -Operation 'map_eidovela_context' -InputNode $request
}

function ConvertTo-PraxoCorrelationSymbivelaRecord {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_symbivela_record' -InputNode $request
}

function ConvertTo-PraxoCorrelationRheovelaRecord {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_rheovela_record' -InputNode $request
}

function ConvertTo-PraxoCorrelationAegivelaRecord {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_aegivela_record' -InputNode $request
}

function ConvertTo-PraxoCorrelationHarmovelaEnvelope {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_harmovela_envelope' -InputNode $request
}

function ConvertTo-PraxoCorrelationOntovelaAssertion {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_ontovela_assertion' -InputNode $request
}

function ConvertTo-PraxoCorrelationOntovelaEffect {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_ontovela_effect' -InputNode $request
}

function ConvertTo-PraxoCorrelationKelivelaRecord {
    param([AllowNull()]$Record)
    $request = New-PraxoCorrelationInput
    $request['record'] = ConvertTo-PraxoCorrelationNode $Record
    Invoke-PraxoCorrelationOperation -Operation 'map_kelivela_record' -InputNode $request
}
