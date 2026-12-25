. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
Initialize-Spec04Fixtures
Assert-Spec04IsolatedOrigin

$info = Get-PraxoCoreInfo
Assert-Spec04True ($info.SpecVersion -eq '0.4.0') 'SPEC_VERSION 0.4.0'
Assert-Spec04True ($info.Version -eq $script:Spec04ExpectedVersion) 'wrapper version matches VERSION'

function Get-Spec04JsonStringArray {
    param($Node)
    if ($null -eq $Node -or $Node -isnot [System.Text.Json.Nodes.JsonArray]) {
        return ,([string[]]@())
    }
    $values = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Node.AsArray()) {
        $values.Add($item.GetValue[string]())
    }
    return ,([string[]]$values.ToArray())
}

function Assert-Spec04DelegationInputDenied {
    param([scriptblock]$Action, [string]$Context)
    $reason = ''
    try {
        $null = & $Action
    } catch {
        $base = Get-Spec04BaseError $_
        if ($base -is [Praxo.Core.Delegation.DelegationException04]) {
            $reason = $base.Reason
        } else {
            throw
        }
    }
    Assert-Spec04True ($reason -eq 'input-denied') "${Context}: expected input-denied, got '$reason'"
}

$validLimitsJson = '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3}'
$parsedLimits = ConvertFrom-PraxoDelegationLimits -Json $validLimitsJson
Assert-Spec04True ($parsedLimits.ChildRuns -eq 0 -and $parsedLimits.ModelCalls -eq 1 -and
    $parsedLimits.ToolCalls -eq 2 -and $parsedLimits.MaxDepth -eq 3) 'valid limits parse'
$typedLimits = New-PraxoDelegationLimits -ChildRuns 0 -ModelCalls 1 -ToolCalls 2 -MaxDepth 3
Assert-Spec04True ($typedLimits.MaxDepth -eq 3) 'typed limits'
Assert-Spec04DelegationInputDenied {
    New-PraxoDelegationLimits -ChildRuns -1 -ModelCalls 1 -ToolCalls 2 -MaxDepth 3
} 'negative typed childRuns'
Assert-Spec04DelegationInputDenied {
    New-PraxoDelegationLimits -ChildRuns 2147483648 -ModelCalls 1 -ToolCalls 2 -MaxDepth 3
} 'overflow typed childRuns'

foreach ($invalid in @(
    '{"childRuns":true,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":1.5,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":1.0,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":-1,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":2147483648,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2}',
    '{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}',
    'null',
    '[]'
)) {
    Assert-Spec04DelegationInputDenied {
        ConvertFrom-PraxoDelegationLimits -Json $invalid
    } "limits $invalid"
}
Assert-Spec04DelegationInputDenied {
    ConvertFrom-PraxoDelegationLimits -Json $validLimitsJson -Root
} 'root limits missing wrapper'
$rootLimits = ConvertFrom-PraxoDelegationLimits -Json '{"limits":{"childRuns":1,"modelCalls":2,"toolCalls":3},"maxDepth":4}' -Root
Assert-Spec04True ($rootLimits.ChildRuns -eq 1 -and $rootLimits.MaxDepth -eq 4) 'root limits parse'
$invalidUtf8Reason = ''
try {
    $null = ConvertFrom-PraxoDelegationLimits -Json ([Text.Encoding]::UTF8.GetString([byte[]]@(0xff)))
} catch {
    $base = Get-Spec04BaseError $_
    if ($base -is [Praxo.Core.Delegation.DelegationException04]) { $invalidUtf8Reason = $base.Reason } else { throw }
}
Assert-Spec04True ($invalidUtf8Reason -eq 'input-denied') 'limits invalid utf8'
Write-Output 'spec04 delegation strict input passed'

$delegationFixturePath = Get-Spec04FixturePath 'contract-0.4.0/delegation.json'
$fixture = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $delegationFixturePath -Raw))
Assert-Spec04True ($fixture['targetSpecVersion'].GetValue[string]() -eq '0.4.0') 'delegation target contract'
$cases = $fixture['cases'].AsArray()
Assert-Spec04True ($cases.Count -eq 17) "expected 17 delegation traces, got $($cases.Count)"

$tracePassed = 0
foreach ($case in $cases) {
    $caseId = $case['id'].GetValue[string]()
    $root = $fixture['root'].DeepClone()
    if ($case.ContainsKey('root') -and $case['root'] -is [System.Text.Json.Nodes.JsonObject]) {
        foreach ($property in $case['root'].AsObject()) {
            $root[$property.Key] = $property.Value.DeepClone()
        }
    }
    $limitsJson = '{"limits":' + $root['limits'].ToJsonString() +
        ',"maxDepth":' + $root['maxDepth'].ToJsonString() + '}'
    $limits = ConvertFrom-PraxoDelegationLimits -Json $limitsJson -Root
    $toolNames = Get-Spec04JsonStringArray $root['tools']
    $delegable = Get-Spec04JsonStringArray $root['delegable']
    $ceiling = Get-Spec04JsonStringArray $root['ceiling']
    $denied = Get-Spec04JsonStringArray $root['deniedTools']
    $policyError = $null -ne $root['policyError'] -and $root['policyError'].GetValue[bool]()
    $counter = [Spec04Counter]::new()
    $tools = @($toolNames | ForEach-Object { [Spec04CountingTool]::new($_, $counter) })
    $rootPolicy = [Spec04DelegationTracePolicy]::new($denied, $policyError)
    $gate = [Spec04DelegationGate]::new()
    $delegation = $null
    try {
        $delegation = New-PraxoGovernedDelegation -Model ([Praxo.Core.StaticModel]::new('done')) `
            -Tools $tools -Delegable $delegable -Ceiling $ceiling -Policy $rootPolicy `
            -Limits $limits -Workers 1 -Capacity 32 -BeforeClaim $gate.WaitAction
        $handles = @{ root = $delegation.RootHandle }
        $prepared = @{}
        $steps = $case['steps'].AsArray()
        for ($index = 0; $index -lt $steps.Count; $index++) {
            $step = $steps[$index]
            $op = $step['op'].GetValue[string]()
            $outcome = ''
            try {
                switch ($op) {
                    'launch' {
                        $envelope = [System.Text.Json.Nodes.JsonObject]::new()
                        $envelope['prompt'] = [System.Text.Json.Nodes.JsonValue]::Create('fixture')
                        if ($null -ne $step['tools']) {
                            $envelope['tools'] = $step['tools'].DeepClone()
                        } else {
                            $envelope['tools'] = [System.Text.Json.Nodes.JsonArray]::new()
                        }
                        foreach ($key in @('depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy')) {
                            if ($step.ContainsKey($key)) {
                                $envelope[$key] = $step[$key].DeepClone()
                            }
                        }
                        $parentId = if ($null -ne $step['parent']) { $step['parent'].GetValue[string]() } else { '' }
                        $parent = if ($handles.ContainsKey($parentId)) { $handles[$parentId] } else { $null }
                        $childDenied = Get-Spec04JsonStringArray $step['deniedTools']
                        $additionalPolicy = if ($childDenied.Count -gt 0) {
                            [Spec04DelegationTracePolicy]::new($childDenied, $false)
                        } else {
                            $null
                        }
                        $handle = Invoke-PraxoDelegationLaunch -Delegation $delegation -Parent $parent `
                            -LaunchJson ($envelope.ToJsonString()) -AdditionalPolicy $additionalPolicy
                        $handles[$step['id'].GetValue[string]()] = $handle
                        $outcome = 'admitted'
                    }
                    'cancel' {
                        $cancelId = $step['id'].GetValue[string]()
                        $handle = if ($handles.ContainsKey($cancelId)) { $handles[$cancelId] } else { $null }
                        Invoke-PraxoDelegationCancel -Delegation $delegation -Handle $handle
                        $outcome = 'cancelled'
                    }
                    { $_ -in @('reserve', 'call') } {
                        $nodeId = $step['id'].GetValue[string]()
                        $node = if ($nodeId -eq 'root') {
                            $delegation.RootNode
                        } elseif ($handles.ContainsKey($nodeId)) {
                            Get-PraxoDelegationNode -Delegation $delegation -Handle $handles[$nodeId]
                        } else {
                            $null
                        }
                        $unit = $step['unit'].GetValue[string]()
                        $toolName = if ($null -ne $step['tool']) { $step['tool'].GetValue[string]() } else { '' }
                        $call = New-PraxoDelegationCall -Delegation $delegation -Node $node `
                            -Unit $unit -Tool $toolName -SessionId $nodeId
                        if ($op -eq 'reserve') {
                            $prepared[$step['reservation'].GetValue[string]()] = $call
                            $outcome = 'reserved'
                        } else {
                            $null = Invoke-PraxoDelegationDispatch -Call $call
                            $outcome = 'dispatched'
                        }
                    }
                    'dispatch' {
                        $key = $step['reservation'].GetValue[string]()
                        if (-not $prepared.ContainsKey($key)) { throw "missing reservation $key" }
                        $null = Invoke-PraxoDelegationDispatch -Call $prepared[$key]
                        $outcome = 'dispatched'
                    }
                    'release' {
                        $key = $step['reservation'].GetValue[string]()
                        if (-not $prepared.ContainsKey($key)) { throw "missing reservation $key" }
                        Invoke-PraxoDelegationRelease -Call $prepared[$key]
                        $outcome = 'released'
                    }
                    default { throw "unhandled operation $op" }
                }
            } catch {
                $base = Get-Spec04BaseError $_
                if ($base -is [Praxo.Core.Delegation.DelegationException04]) {
                    $outcome = $base.Reason
                } else {
                    throw
                }
            }
            $expected = $step['expect'].GetValue[string]()
            Assert-Spec04True ($outcome -eq $expected) `
                "${caseId}: step $index ($op) got $outcome, want $expected"
        }
        $usage = Get-PraxoDelegationUsage -Delegation $delegation
        $expectedConsumed = $case['expect']['consumed']
        Assert-Spec04True ($usage.ChildRuns -eq $expectedConsumed['childRuns'].GetValue[int]() -and
            $usage.ModelCalls -eq $expectedConsumed['modelCalls'].GetValue[int]() -and
            $usage.ToolCalls -eq $expectedConsumed['toolCalls'].GetValue[int]()) `
            "${caseId}: consumed $($usage.ChildRuns),$($usage.ModelCalls),$($usage.ToolCalls)"
        Assert-Spec04True ($counter.Value -eq $case['expect']['effects'].GetValue[int]()) `
            "${caseId}: effects $($counter.Value) != $($case['expect']['effects'].GetValue[int]())"
    } finally {
        if ($null -ne $delegation) {
            try {
                Invoke-PraxoDelegationCancel -Delegation $delegation -Handle $delegation.RootHandle
            } catch {
            }
            $gate.Release()
            $null = Close-PraxoGovernedDelegation -Delegation $delegation -TimeoutMilliseconds 5000
        } else {
            $gate.Release()
        }
        $gate.Dispose()
    }
    $tracePassed++
}
Assert-Spec04True ($tracePassed -eq 17) "delegation traces passed $tracePassed"
Write-Output 'spec04 delegation traces passed (17 cases)'

& (Join-Path $PSScriptRoot 'spec04_delegation_agent.ps1')
