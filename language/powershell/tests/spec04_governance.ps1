. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
Initialize-Spec04Fixtures
Assert-Spec04IsolatedOrigin

$info = Get-PraxoCoreInfo
Assert-Spec04True ($info.SpecVersion -eq '0.4.0') 'SPEC_VERSION 0.4.0'
Assert-Spec04True ($info.Version -eq $script:Spec04ExpectedVersion) 'wrapper version matches VERSION'

$fixturePath = Get-Spec04FixturePath 'contract-0.4.0/governance.json'
$fixture = [System.Text.Json.Nodes.JsonNode]::Parse((Get-Content -LiteralPath $fixturePath -Raw))
Assert-Spec04True ($fixture['targetSpecVersion'].GetValue[string]() -eq '0.4.0') 'governance target contract'
$vectors = $fixture['vectors'].AsArray()
$common = @($vectors | Where-Object { $_['scope'].GetValue[string]() -eq 'common' })
Assert-Spec04True ($common.Count -eq 11) "expected 11 common vectors, got $($common.Count)"
$skipped = 0
foreach ($vector in $vectors) {
    if ($vector['scope'].GetValue[string]() -eq 'common') { continue }
    Assert-Spec04True ($vector['requiresSeam'] -and $vector['requiresSeam'].GetValue[string]() -eq 'on-tool-call') 'declared seam'
    $skipped++
}
Assert-Spec04True ($skipped -eq 1) "expected one skipped seam, got $skipped"

function Get-Spec04OptionalJson {
    param($Node)
    if ($null -eq $Node) { return $null }
    $Node.ToJsonString()
}

foreach ($vector in $common) {
    $id = $vector['id'].GetValue[string]()
    $log = [Spec04InvocationLog]::new()
    $registry = New-PraxoToolRegistry
    foreach ($toolNode in $vector['tools'].AsArray()) {
        $toolName = $toolNode.GetValue[string]()
        Register-PraxoTool -Registry $registry -Tool ([Spec04RecordingTool]::new($toolName, $log)) | Out-Null
    }
    $policyJson = if ($null -ne $vector['policy']) { $vector['policy'].ToJsonString() } else { '{}' }
    $errorTool = if ($null -ne $vector['policyErrorOnTool']) { $vector['policyErrorOnTool'].GetValue[string]() } else { $null }
    $policy = [Spec04VectorPolicy]::new($policyJson, $errorTool)
    $sink = [Spec04RecordingSink]::new()
    $options = New-PraxoAgentOptions -Model ([Spec04ScriptModel]::new($vector['script'].ToJsonString()))
    $options.Tools = $registry
    $options.Events = $sink
    $options.Policy = $policy
    $options.MaxSteps = if ($null -ne $vector['maxSteps']) { $vector['maxSteps'].GetValue[int]() } else { 8 }
    $patch = Get-Spec04OptionalJson $vector['beforeToolPatch']
    $deepPatch = Get-Spec04OptionalJson $vector['beforeToolDeepPatch']
    $rename = if ($null -ne $vector['beforeToolRename']) { $vector['beforeToolRename'].GetValue[string]() } else { $null }
    if ($null -ne $patch -or $null -ne $deepPatch -or $null -ne $rename) {
        $options.Middleware.Add([Spec04PatchMiddleware]::new($patch, $deepPatch, $rename))
    }
    if ($null -ne $vector['interrupt']) {
        $interruptAction = $vector['interrupt'].GetValue[string]()
        $interruptArgsJson = Get-Spec04OptionalJson $vector['interruptArguments']
        $callbackPatch = $vector['approvalCallbackPatch']
        $interruptTool = if ($null -ne $vector['interruptTool']) {
            $vector['interruptTool'].GetValue[string]()
        } else {
            $vector['tools'][0].GetValue[string]()
        }
        Add-PraxoInterruptTool -Options $options -Name $interruptTool | Out-Null
        $options.OnInterruptDecision = New-PraxoInterruptHandler -Handler {
            param($interrupt)
            if ($null -ne $callbackPatch) {
                foreach ($property in $callbackPatch.AsObject()) {
                    $interrupt.Call.Arguments[$property.Key] =
                        ConvertFrom-PraxoJson $property.Value.ToJsonString()
                }
            }
            switch ($interruptAction) {
                'approve' { return New-PraxoInterruptDecision -Action 'approve' }
                'edit' {
                    $arguments = ConvertFrom-PraxoJson $(if ($interruptArgsJson) { $interruptArgsJson } else { '{}' })
                    return New-PraxoInterruptDecision -Action 'edit' -Arguments $arguments
                }
                'reject' { return New-PraxoInterruptDecision -Action 'reject' -Reason 'candidate reject' }
                'respond' { return New-PraxoInterruptDecision -Action 'respond' -Response 'human answer' }
                default { throw "unknown interrupt $interruptAction" }
            }
        }
    }
    $result = $null
    $caughtError = $null
    try {
        $agent = New-PraxoAgent -Options $options
        $result = Invoke-PraxoAgent -Agent $agent -Session (New-PraxoSession -Id 's1') -Prompt 'go'
    } catch {
        $caughtError = Get-Spec04BaseError $_
    }
    $problem = [Spec04TestSupport]::OutcomeProblem(
        $vector['expect'].ToJsonString(), $caughtError, $result, $log, $sink,
        $policy.LastAuthorizedToolName)
    Assert-Spec04True ($null -eq $problem) "${id}: $problem"
}

$allowLog = [Spec04InvocationLog]::new()
$allowRegistry = New-PraxoToolRegistry
Register-PraxoTool -Registry $allowRegistry -Tool ([Spec04RecordingTool]::new('record', $allowLog)) | Out-Null
$allowScript = '[{"toolCalls":[{"id":"a1","name":"record","arguments":{"value":"ok"}}]},{"content":"done"}]'
$allowOptions = New-PraxoAgentOptions -Model ([Spec04ScriptModel]::new($allowScript)) -Governed
$allowOptions.AllowNoPolicy = $true
$allowOptions.Scope = New-PraxoToolScope -Mode Named -Names @('record')
$allowOptions.Tools = $allowRegistry
$allowOptions.MaxSteps = 3
$allowResult = Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $allowOptions) `
    -Session (New-PraxoSession -Id 'gov-allow') -Prompt 'go'
Assert-Spec04True ($allowResult.Output -eq 'done') 'governed allow output'
Assert-Spec04True ($allowLog.Invocations.Count -eq 1) 'governed allow effect count 1'

$denyLog = [Spec04InvocationLog]::new()
$denyRegistry = New-PraxoToolRegistry
Register-PraxoTool -Registry $denyRegistry -Tool ([Spec04RecordingTool]::new('record', $denyLog)) | Out-Null
$denyOptions = New-PraxoAgentOptions -Model ([Spec04ScriptModel]::new($allowScript)) -Governed
$denyOptions.AllowNoPolicy = $true
$denyOptions.Scope = New-PraxoToolScope -Mode Named -Names @('record')
$denyOptions.Tools = $denyRegistry
$denyOptions.Policy = [Spec04DelegationTracePolicy]::new([string[]]@('record'), $false)
$denyOptions.MaxSteps = 3
$denyCode = ''
try {
    $null = Invoke-PraxoAgent -Agent (New-PraxoAgent -Options $denyOptions) `
        -Session (New-PraxoSession -Id 'gov-deny') -Prompt 'go'
} catch {
    $base = Get-Spec04BaseError $_
    if ($base -is [Praxo.Core.PraxoException]) { $denyCode = $base.Code } else { throw }
}
Assert-Spec04True ($denyCode -eq 'AGENT_POLICY_DENIED') "governed deny code $denyCode"
Assert-Spec04True ($denyLog.Invocations.Count -eq 0) 'governed deny effect count 0'

Write-Output 'PowerShell spec04 governance tests passed (11 common vectors, skipped 1 unsupported seam, allow=1, deny=0)'
