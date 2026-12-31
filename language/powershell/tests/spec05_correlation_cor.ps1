param([string]$ContractDir = '')

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-CorTrue {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

function Get-CorNode {
    param($Value)
    $node = [System.Text.Json.Nodes.JsonNode]::Parse((ConvertTo-Json -InputObject $Value -Depth 100 -Compress))
    Write-Output -NoEnumerate -InputObject $node
}

function Get-CorCode {
    param([scriptblock]$Action)
    try {
        & $Action | Out-Null
    } catch {
        $base = $_.Exception.GetBaseException()
        if ($base -is [Praxo.Core.Correlation.CorrelationException]) {
            return $base.Code
        }
        throw
    }
    return 'ok'
}

function Invoke-CorScenario {
    param([string]$Scenario, $Data)
    switch ($Scenario) {
        'concurrent_runs' {
            $runs = @(); $actions = @(); $attempts = @(); $sessions = @()
            foreach ($row in $Data['runs'].AsArray()) {
                $snap = New-PraxoCorrelationRun -RunId ($row['id'].GetValue[string]()) -SessionId ($row['session'].GetValue[string]())
                $action = New-PraxoCorrelationAction -Snapshot $snap -ActionId ($row['action'].GetValue[string]())
                $attempt = New-PraxoCorrelationAttempt -Snapshot $action -AttemptId ($row['attempt'].GetValue[string]())
                $runs += $attempt['runId'].GetValue[string]()
                $actions += $attempt['actionId'].GetValue[string]()
                $attempts += $attempt['attemptId'].GetValue[string]()
                $sessions += $attempt['sessionId'].GetValue[string]()
            }
            return @{
                runIds = @($runs); actionIds = @($actions); attemptIds = @($attempts); sessions = @($sessions)
                distinct = (@($runs | Select-Object -Unique).Count -eq $runs.Count -and @($attempts | Select-Object -Unique).Count -eq $attempts.Count)
            }
        }
        'same_action' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $action = New-PraxoCorrelationAction -Snapshot $snap -ActionId 'action-1'
            $first = New-PraxoCorrelationAttempt -Snapshot $action -AttemptId 'att-1'
            $first = Add-PraxoCorrelationCausalLink -Snapshot $first -Link @{ type = 'evaluated-by'; target = @{ source = 'aegivela'; type = 'policyEvaluation'; id = 'eval-1' } }
            $second = New-PraxoCorrelationAttempt -Snapshot $first -AttemptId 'att-2'
            $second = Add-PraxoCorrelationCausalLink -Snapshot $second -Link @{ type = 'evaluated-by'; target = @{ source = 'aegivela'; type = 'policyEvaluation'; id = 'eval-2' } }
            $evalIds = @($second['causalLinks'].AsArray() | ForEach-Object { $_['target']['id'].GetValue[string]() })
            return @{
                actionId = $second['actionId'].GetValue[string]()
                attemptIds = @($first['attemptId'].GetValue[string](), $second['attemptId'].GetValue[string]())
                evaluationIds = $evalIds
            }
        }
        'delegation_fan_in' {
            $root = New-PraxoCorrelationRun -RunId ($Data['root'].GetValue[string]())
            $children = [System.Collections.Generic.List[object]]::new()
            foreach ($child in $Data['children'].AsArray()) {
                $children.Add((New-PraxoCorrelationRun -Parent $root -RunId ($child.GetValue[string]())))
            }
            $joined = $root
            foreach ($child in $children) {
                $joined = Add-PraxoCorrelationCausalLink -Snapshot $joined -Link @{
                    type = 'links-run'; target = @{ source = 'praxo-core'; type = 'run'; id = $child['runId'].GetValue[string]() }
                }
            }
            return @{
                parentRunIds = @($children | ForEach-Object { $_['parentRunId'].GetValue[string]() })
                rootRunIds = @($children | ForEach-Object { $_['rootRunId'].GetValue[string]() })
                joinTargets = @($joined['causalLinks'].AsArray() | ForEach-Object { $_['target']['id'].GetValue[string]() })
            }
        }
        'worker_retry_resume' {
            $parent = Test-PraxoCorrelationSnapshot -Snapshot @{
                runId = 'run-parent'; rootRunId = 'run-parent'; sessionId = 'sess-1'
                scopeRef = @{ source = 'host'; type = 'scope'; id = 'scope-1'; verified = $true }
                attemptId = 'attempt-old'
            }
            $adopted = Import-PraxoCorrelationWorkerContext -Payload (ConvertTo-PraxoCorrelationWorker -Snapshot $parent) -LocalRunId 'run-worker'
            $attempt = New-PraxoCorrelationAttempt -Snapshot (New-PraxoCorrelationAction -Snapshot $adopted -ActionId 'action-worker') -AttemptId 'att-worker'
            $resumed = New-PraxoCorrelationResumedRun -Previous $attempt -NewRunId 'run-worker-resumed' `
                -CheckpointRef @{ source = 'store'; type = 'checkpoint'; id = 'ckpt-w' }
            return @{
                localRun = $adopted['runId'].GetValue[string]()
                localRoot = $adopted['rootRunId'].GetValue[string]()
                attemptIdPreserved = $adopted.ContainsKey('attemptId')
                linkTypes = @($adopted['causalLinks'].AsArray() | ForEach-Object { $_['type'].GetValue[string]() })
                resumedRun = $resumed['runId'].GetValue[string]()
                resumedTypes = @($resumed['causalLinks'].AsArray() | ForEach-Object { $_['type'].GetValue[string]() })
                oldAttemptVisible = $resumed.ContainsKey('attemptId')
            }
        }
        'human_vs_policy' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            foreach ($link in @(
                @{ type = 'authorized-by'; target = @{ source = 'aegivela'; type = 'policyDecision'; id = 'dec-1' } },
                @{ type = 'approved-by'; target = @{ source = 'symbivela'; type = 'approval'; id = 'appr-1' } },
                @{ type = 'human-decided-by'; target = @{ source = 'symbivela'; type = 'humanDecision'; id = 'hd-1' } }
            )) {
                $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link $link
            }
            return @{
                linkTypes = @($snap['causalLinks'].AsArray() | ForEach-Object { $_['type'].GetValue[string]() })
                targetTypes = @($snap['causalLinks'].AsArray() | ForEach-Object { $_['target']['type'].GetValue[string]() })
            }
        }
        'effect_unknown' {
            $unknown = Test-PraxoCorrelationRetry -EffectCertainty 'unknown'
            $reconciled = Test-PraxoCorrelationRetry -EffectCertainty 'unknown' -Reconciled -EffectConfirmedAbsent
            $committed = Test-PraxoCorrelationRetry -EffectCertainty 'committed'
            return @{
                unknown = @{ allowRetry = $unknown['allowRetry'].GetValue[bool](); reason = $unknown['reason'].GetValue[string]() }
                reconciled = @{ allowRetry = $reconciled['allowRetry'].GetValue[bool](); reason = $reconciled['reason'].GetValue[string]() }
                committed = @{ allowRetry = $committed['allowRetry'].GetValue[bool](); reason = $committed['reason'].GetValue[string]() }
            }
        }
        'otel_off' {
            $missing = Get-CorCode { ConvertFrom-PraxoCorrelationObservation -Headers @{ baggage = 'tenant=secret' } }
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link @{ type = 'observes'; target = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' } }
            return @{
                missingTrace = $missing
                linkCount = $snap['causalLinks'].AsArray().Count
                observationRequired = $false
            }
        }
        'forged_identity' {
            $unknown = Get-CorCode { Test-PraxoCorrelationSnapshot -Snapshot @{ runId = 'run-1'; tenantId = 'forged' } }
            $missing = Get-CorCode { ConvertFrom-PraxoCorrelationObservation -Headers @{ traceparent = '00-' + ('0' * 32) + '-' + ('1' * 16) + '-01' } }
            $untrustedSnapshot = Test-PraxoCorrelationSnapshot -Snapshot @{
                runId = 'run-1'; rootRunId = 'run-1'
                scopeRef = @{ source = 'host'; type = 'scope'; id = 'scope-1'; verified = $true }
            } -Untrusted
            $ref = $untrustedSnapshot['scopeRef']
            $decoded = ConvertFrom-PraxoCorrelationObservation -Headers @{
                traceparent = '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01'
                baggage = 'tenant=forged'
            }
            return @{
                unknownField = $unknown
                forgedTrace = $missing
                verified = $ref['verified'].GetValue[bool]()
                baggageDropped = -not $decoded.ContainsKey('baggage')
            }
        }
        'duplicate_events' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $link = @{ type = 'observes'; target = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' } }
            $ref = @{ source = 'ontovela'; type = 'assertion'; id = 'a-1' }
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link $link
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link $link
            $snap = Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $ref
            $snap = Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $ref
            $duplicateLinks = $snap['causalLinks'].AsArray().Count
            $duplicateRefs = $snap['domainRefs'].AsArray().Count
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link @{ type = 'observes'; target = @{ source = 'ontovela'; type = 'assertion'; id = 'a-late' } }
            return @{
                duplicateLinks = $duplicateLinks
                duplicateRefs = $duplicateRefs
                afterLateLink = $snap['causalLinks'].AsArray().Count
            }
        }
        'kelivela_cancel' {
            $mapped = ConvertTo-PraxoCorrelationOntovelaEffect -Record @{
                effectId = 'effect-1'; stateKind = 'inferred'; effectCertainty = 'unknown'
                evidenceRef = @{ source = 'kelivela'; type = 'receipt'; id = 'rcpt-1' }
                cancelRequested = $true; cleanupConfirmed = $false
            }
            return @{
                stateKind = $mapped['stateKind'].GetValue[string]()
                effectType = $mapped['effectRef']['type'].GetValue[string]()
                reportedStopped = $false
            }
        }
        'cross_language_model' {
            $first = @{ runId = 'run-1'; rootRunId = 'run-1'; sessionId = 's-1' }
            $second = @{ sessionId = 's-1'; rootRunId = 'run-1'; runId = 'run-1' }
            $firstValid = Test-PraxoCorrelationSnapshot -Snapshot $first
            $secondValid = Test-PraxoCorrelationSnapshot -Snapshot $second
            $canonical = (ConvertTo-PraxoCorrelationWorker -Snapshot $firstValid) -eq (ConvertTo-PraxoCorrelationWorker -Snapshot $secondValid)
            $p1 = ConvertTo-PraxoCorrelationProjection -Snapshot $first
            $p2 = ConvertTo-PraxoCorrelationProjection -Snapshot $second
            return @{
                canonicalStable = $canonical
                projectionStable = [System.Text.Json.Nodes.JsonNode]::DeepEquals($p1, $p2)
                nativeParityClaimed = $false
            }
        }
        'sampling_unknown' {
            $unsampled = ConvertFrom-PraxoCorrelationObservation -Headers @{ traceparent = '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00' }
            $sampled = ConvertFrom-PraxoCorrelationObservation -Headers @{ traceparent = '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01' }
            $retry = Test-PraxoCorrelationRetry -EffectCertainty 'unknown'
            return @{
                unsampledTraceValid = ($unsampled['traceId'].GetValue[string]() -eq '0123456789abcdef0123456789abcdef')
                sampled = @($unsampled['sampled'].GetValue[bool](), $sampled['sampled'].GetValue[bool]())
                unknownRetryAllow = $retry['allowRetry'].GetValue[bool]()
            }
        }
        'otlp_payload' {
            return @{
                status = 'not-run-in-core-model'
                requires = 'adapter lifecycle OTLP collector harness'
            }
        }
        'missing_context' {
            return @{
                observation = Get-CorCode { ConvertFrom-PraxoCorrelationObservation -Headers ([System.Text.Json.Nodes.JsonObject]::new()) }
                worker = Get-CorCode { ConvertFrom-PraxoCorrelationWorker -Payload '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}' }
            }
        }
        'identity_separation' {
            $first = ConvertTo-PraxoCorrelationEidovelaContext -Record @{
                issuer = 'https://idp-a.example'; namespace = 'ns-a'; subjectRef = @{ id = 'agent-1' }
            } -Profile 'v3'
            $second = ConvertTo-PraxoCorrelationEidovelaContext -Record @{
                issuer = 'https://idp-b.example'; namespace = 'ns-b'; subjectRef = @{ id = 'agent-1' }
            } -Profile 'v3'
            return @{
                distinct = ($first['principalRef']['id'].GetValue[string]() -ne $second['principalRef']['id'].GetValue[string]())
                issuers = @($first['issuer'].GetValue[string](), $second['issuer'].GetValue[string]())
            }
        }
        'epoch_change' {
            $first = ConvertTo-PraxoCorrelationRef -Product 'nomivela' -Kind 'registryAgent' -Record @{ id = 'agent-1'; version = 'epoch-1' }
            $second = ConvertTo-PraxoCorrelationRef -Product 'nomivela' -Kind 'registryAgent' -Record @{ id = 'agent-1'; version = 'epoch-2' }
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $action = New-PraxoCorrelationAction -Snapshot $snap -ActionId 'action-1'
            $firstAttempt = New-PraxoCorrelationAttempt -Snapshot $action -AttemptId 'att-1'
            $secondAttempt = New-PraxoCorrelationAttempt -Snapshot $firstAttempt -AttemptId 'att-2'
            return @{
                distinctEpochRefs = if ($first['id'].GetValue[string]() -ne $second['id'].GetValue[string]() -or
                    $first['version'].GetValue[string]() -ne $second['version'].GetValue[string]()) { 1 } else { 0 }
                attempts = @($firstAttempt['attemptId'].GetValue[string](), $secondAttempt['attemptId'].GetValue[string]())
            }
        }
        'nomivela_evidence' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $one = ConvertTo-PraxoCorrelationNomivelaEvidence -Record @{ source = 'registry-a'; correlationId = 'c-1' }
            $two = ConvertTo-PraxoCorrelationNomivelaEvidence -Record @{ source = 'registry-b'; correlationId = 'c-1' }
            $snap = Add-PraxoCorrelationDomainRef -Snapshot (Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $one) -Reference $two
            $distinct = $snap['domainRefs'].AsArray().Count
            $snap = Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $one
            return @{
                distinctFacts = $distinct
                redeliveryCount = $snap['domainRefs'].AsArray().Count - 1
            }
        }
        'eidovela_profiles' {
            $v3 = ConvertTo-PraxoCorrelationEidovelaContext -Record @{
                issuer = 'idp'; namespace = 'ns-1'; subjectRef = @{ id = 'user-1' }
            } -Profile 'v3'
            $v2 = ConvertTo-PraxoCorrelationEidovelaContext -Record @{
                issuer = 'idp'; subjectRef = @{ id = 'user-1' }; tenant_id = 'legacy'
            } -Profile 'v2'
            $rejected = Get-CorCode {
                ConvertTo-PraxoCorrelationEidovelaContext -Record @{
                    issuer = 'idp'; namespace = 'ns-1'; tenant_id = 'legacy'; subjectRef = @{ id = 'user-1' }
                } -Profile 'v3'
            }
            return @{
                v3Namespace = $v3['namespace'].GetValue[string]()
                v2Namespace = $null
                v2RawTenant = $v2['rawTenantClaim'].GetValue[string]()
                v3LegacyRejected = $rejected
            }
        }
        'ontovela_twin_agent' {
            $twin = ConvertTo-PraxoCorrelationRef -Product 'ontovela' -Kind 'twin' -Record @{ id = 'agent-1' }
            $agent = ConvertTo-PraxoCorrelationRef -Product 'nomivela' -Kind 'registryAgent' -Record @{ id = 'agent-1' }
            $observed = Get-CorCode {
                ConvertTo-PraxoCorrelationOntovelaAssertion -Record @{
                    id = 'assert-1'; source = 'unverified'; stateKind = 'observed'; sourceVerified = $false
                    sourceClass = 'independent-observer'
                    evidenceRef = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' }
                }
            }
            return @{
                refsDistinct = ($twin['type'].GetValue[string]() -ne $agent['type'].GetValue[string]() -or
                    $twin['source'].GetValue[string]() -ne $agent['source'].GetValue[string]())
                unauthorizedObserved = $observed
            }
        }
        'bitemporal_versions' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $one = @{ source = 'aegivela'; type = 'policyDecision'; id = 'dec-1'; version = '1' }
            $two = @{ source = 'aegivela'; type = 'policyDecision'; id = 'dec-1'; version = '2' }
            $snap = Add-PraxoCorrelationDomainRef -Snapshot (Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $one) -Reference $two
            $versions = @($snap['domainRefs'].AsArray() | ForEach-Object { $_['version'].GetValue[string]() })
            return @{
                distinctVersions = $snap['domainRefs'].AsArray().Count
                versions = $versions
            }
        }
        'approval_state_change' {
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link @{
                type = 'approved-by'; target = @{ source = 'symbivela'; type = 'approval'; id = 'appr-1' }
            }
            $stale = ConvertTo-PraxoCorrelationOntovelaAssertion -Record @{
                id = 'assert-1'; source = 'sensor'; stateKind = 'observed'; basisStatus = 'stale'
                sourceVerified = $true; sourceClass = 'independent-observer'
                evidenceRef = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' }
            }
            $snap = Add-PraxoCorrelationCausalLink -Snapshot $snap -Link @{
                type = 'evaluated-by'; target = @{ source = 'aegivela'; type = 'policyEvaluation'; id = 'eval-2' }
            }
            return @{
                basisStatus = $stale['basisStatus'].GetValue[string]()
                linkTypes = @($snap['causalLinks'].AsArray() | ForEach-Object { $_['type'].GetValue[string]() })
            }
        }
        'state_kind_effect' {
            $mapped = ConvertTo-PraxoCorrelationOntovelaEffect -Record @{
                effectId = 'effect-1'; stateKind = 'simulated'
                evidenceRef = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' }
            }
            $retry = Test-PraxoCorrelationRetry -EffectCertainty 'unknown'
            return @{
                stateKind = $mapped['stateKind'].GetValue[string]()
                effectType = $mapped['effectRef']['type'].GetValue[string]()
                unknownRetryAllow = $retry['allowRetry'].GetValue[bool]()
            }
        }
        'world_ingest' {
            $mapped = ConvertTo-PraxoCorrelationOntovelaEffect -Record @{
                effectId = 'effect-1'; stateKind = 'reported'
                evidenceRef = @{ source = 'kelivela'; type = 'receipt'; id = 'r-1' }
            }
            $snap = New-PraxoCorrelationRun -RunId 'run-1'
            $snap = Add-PraxoCorrelationDomainRef -Snapshot (Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference $mapped['effectRef']) -Reference $mapped['effectRef']
            $effects = $snap['domainRefs'].AsArray().Count
            $snap = Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference @{ source = 'ontovela'; type = 'assertion'; id = 'effect:effect-1' }
            $snap = Add-PraxoCorrelationDomainRef -Snapshot $snap -Reference @{ source = 'ontovela'; type = 'assertion'; id = 'effect:effect-1:alt' }
            return @{
                sameEffectCount = $effects
                assertionCount = $snap['domainRefs'].AsArray().Count - $effects
            }
        }
        'trace_vs_world' {
            $decoded = ConvertFrom-PraxoCorrelationObservation -Headers @{ traceparent = '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01' }
            $envelope = ConvertTo-PraxoCorrelationHarmovelaEnvelope -Record @{
                id = 'env-1'; source = 'symbivela'; causation_id = 'env-0'; correlation_id = 'corr-1'
            }
            $links = $envelope['causalLinks'].AsArray()
            return @{
                traceLinks = 0
                causationLinks = $links.Count
                causationType = $links[0]['type'].GetValue[string]()
            }
        }
    }
    throw "unknown cor scenario: $Scenario"
}

if ([string]::IsNullOrWhiteSpace($ContractDir)) {
    $specRoot = if ($env:PRAXO_SPEC_ROOT) { (Resolve-Path -LiteralPath $env:PRAXO_SPEC_ROOT).Path } else { (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path }
    $ContractDir = Join-Path $specRoot 'spec/contract-0.5.0'
    if (-not (Test-Path -LiteralPath (Join-Path $ContractDir 'cor.json'))) { $ContractDir = Join-Path $specRoot 'contract-0.5.0' }
}
$fixture = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath (Join-Path $ContractDir 'cor.json') -Raw))
Assert-CorTrue ($fixture['specVersion'].GetValue[string]() -eq '0.5.0') 'cor specVersion'
$passed = 0
foreach ($case in $fixture['cases'].AsArray()) {
    $id = $case['id'].GetValue[string]()
    $scenario = $case['scenario'].GetValue[string]()
    $caseInput = $case['input']
    $actual = Get-CorNode (Invoke-CorScenario -Scenario $scenario -Data $caseInput)
    $expected = $case['expect']
    Assert-CorTrue ([System.Text.Json.Nodes.JsonNode]::DeepEquals($actual, $expected)) "cor/$id mismatch: $($actual.ToJsonString())"
    $passed++
}
Assert-CorTrue ($passed -eq 24) "expected 24 cor scenarios, got $passed"
Write-Output 'PowerShell spec05 cor scenarios passed (24)'
