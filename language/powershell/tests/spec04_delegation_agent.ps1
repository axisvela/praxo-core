. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
if (-not ('Spec04TestSupport' -as [type])) {
    Initialize-Spec04Fixtures
}

function Get-Spec04DelegationErrorReason {
    param([scriptblock]$Action)
    try {
        $null = & $Action
        return ''
    } catch {
        $base = Get-Spec04BaseError $_
        if ($base -is [Praxo.Core.Delegation.DelegationException04]) {
            return $base.Reason
        }
        throw
    }
}

function New-Spec04Delegation {
    param(
        $Model,
        [object[]]$Tools = @(),
        [string[]]$Delegable = @(),
        [string[]]$Ceiling = @(),
        $Policy,
        [int]$ChildRuns = 8,
        [int]$ModelCalls = 8,
        [int]$ToolCalls = 8,
        [int]$MaxDepth = 2,
        [int]$Workers = 4,
        [int]$Capacity = 64,
        $Runner,
        $BeforeClaim
    )
    $limits = New-PraxoDelegationLimits -ChildRuns $ChildRuns -ModelCalls $ModelCalls `
        -ToolCalls $ToolCalls -MaxDepth $MaxDepth
    $params = @{
        Model = $Model
        Tools = $Tools
        Delegable = $Delegable
        Ceiling = $Ceiling
        Policy = $Policy
        Limits = $limits
        Workers = $Workers
        Capacity = $Capacity
    }
    if ($null -ne $Runner) { $params.Runner = $Runner }
    if ($null -ne $BeforeClaim) { $params.BeforeClaim = $BeforeClaim }
    New-PraxoGovernedDelegation @params
}

$allowPolicy = [Spec04DelegationTracePolicy]::new([string[]]@(), $false)

$inheritCounter = [Spec04Counter]::new()
$inheritModel = [Spec04DelegationModel]::new()
$inheritModel.Mode = 'tool'
$inheritModel.ToolName = 'read'
$inheritDelegation = New-Spec04Delegation -Model $inheritModel `
    -Tools @([Spec04CountingTool]::new('read', $inheritCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy
try {
    $child = Invoke-PraxoDelegationLaunch -Delegation $inheritDelegation `
        -Parent $inheritDelegation.RootHandle -Prompt 'read' -Tools @('read')
    $task = Get-PraxoDelegationTask -Delegation $inheritDelegation -Handle $child -Wait
    Assert-Spec04True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'narrowed child completed'
    Assert-Spec04True ($inheritCounter.Value -eq 1) 'narrowed child tool effect'
    $usage = Get-PraxoDelegationUsage -Delegation $inheritDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 1 -and $usage.ModelCalls -eq 2 -and $usage.ToolCalls -eq 1) 'narrowed child usage'
    $names = [string[]]@('read')
    $frozenChild = Invoke-PraxoDelegationLaunch -Delegation $inheritDelegation `
        -Parent $inheritDelegation.RootHandle -Prompt 'read' -Tools $names
    $names[0] = 'write'
    $frozenNode = Get-PraxoDelegationNode -Delegation $inheritDelegation -Handle $frozenChild
    Assert-Spec04True (($frozenNode.ScopeNames -join ',') -eq 'read') 'child scope names frozen'
    $frozenTask = Get-PraxoDelegationTask -Delegation $inheritDelegation -Handle $frozenChild -Wait
    Assert-Spec04True ($frozenTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'frozen child completed'
    $scopeReason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $inheritDelegation `
            -Parent $inheritDelegation.RootHandle -Prompt 'write' -Tools @('write')
    }
    Assert-Spec04True ($scopeReason -eq 'scope-denied') "widening reason $scopeReason"
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $inheritDelegation -TimeoutMilliseconds 3000
}

$denyCounter = [Spec04Counter]::new()
$denyModel = [Spec04DelegationModel]::new()
$denyModel.Mode = 'tool'
$denyModel.ToolName = 'read'
$denyDelegation = New-Spec04Delegation -Model $denyModel `
    -Tools @([Spec04CountingTool]::new('read', $denyCounter)) `
    -Delegable @('read') -Ceiling @('read') `
    -Policy ([Spec04DelegationTracePolicy]::new([string[]]@('read'), $false))
try {
    $child = Invoke-PraxoDelegationLaunch -Delegation $denyDelegation `
        -Parent $denyDelegation.RootHandle -Prompt 'read' -Tools @('read') `
        -AdditionalPolicy $allowPolicy
    $task = Get-PraxoDelegationTask -Delegation $denyDelegation -Handle $child -Wait
    Assert-Spec04True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) 'parent deny stays failed'
    Assert-Spec04True ($denyCounter.Value -eq 0) 'parent deny zero tool effects'
    $usage = Get-PraxoDelegationUsage -Delegation $denyDelegation
    Assert-Spec04True ($usage.ToolCalls -eq 0) 'parent deny zero tool usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $denyDelegation -TimeoutMilliseconds 3000
}

$childDenyCounter = [Spec04Counter]::new()
$childDenyModel = [Spec04DelegationModel]::new()
$childDenyModel.Mode = 'tool'
$childDenyModel.ToolName = 'read'
$childDenyDelegation = New-Spec04Delegation -Model $childDenyModel `
    -Tools @([Spec04CountingTool]::new('read', $childDenyCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy
try {
    $child = Invoke-PraxoDelegationLaunch -Delegation $childDenyDelegation `
        -Parent $childDenyDelegation.RootHandle -Prompt 'read' -Tools @('read') `
        -AdditionalPolicy ([Spec04DelegationTracePolicy]::new([string[]]@('read'), $false))
    $task = Get-PraxoDelegationTask -Delegation $childDenyDelegation -Handle $child -Wait
    Assert-Spec04True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) 'child deny failed'
    Assert-Spec04True ($childDenyCounter.Value -eq 0) 'child deny zero tool effects'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $childDenyDelegation -TimeoutMilliseconds 3000
}

$emptyCounter = [Spec04Counter]::new()
$emptyModel = [Spec04DelegationModel]::new()
$emptyModel.Mode = 'text'
$emptyModel.Content = 'done'
$emptyDelegation = New-Spec04Delegation -Model $emptyModel `
    -Tools @([Spec04CountingTool]::new('read', $emptyCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy
try {
    $child = Invoke-PraxoDelegationLaunch -Delegation $emptyDelegation `
        -Parent $emptyDelegation.RootHandle -Prompt 'run' -Tools @()
    $task = Get-PraxoDelegationTask -Delegation $emptyDelegation -Handle $child -Wait
    Assert-Spec04True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'empty scope model run'
    Assert-Spec04True ($emptyCounter.Value -eq 0) 'empty scope zero tool effects'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $emptyDelegation -TimeoutMilliseconds 3000
}
Write-Output 'spec04 delegation real Agent policy and scope inheritance passed'

$sharedModel = [Spec04DelegationModel]::new()
$sharedModel.Mode = 'text'
$sharedModel.Content = 'done'
$sharedCounter = [Spec04Counter]::new()
$sharedDelegation = New-Spec04Delegation -Model $sharedModel `
    -Tools @([Spec04CountingTool]::new('read', $sharedCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy `
    -ChildRuns 32 -ModelCalls 1 -ToolCalls 1 -MaxDepth 2 -Workers 8 -Capacity 32
try {
    $handles = [System.Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt 32; $index++) {
        $handles.Add((Invoke-PraxoDelegationLaunch -Delegation $sharedDelegation `
            -Parent $sharedDelegation.RootHandle -Prompt 'read' -Tools @('read')))
    }
    $completed = 0
    $failed = 0
    foreach ($handle in $handles) {
        $task = Get-PraxoDelegationTask -Delegation $sharedDelegation -Handle $handle -Wait -TimeoutMilliseconds 10000
        if ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) { $completed++ }
        if ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) { $failed++ }
    }
    Assert-Spec04True ($completed -eq 1 -and $failed -eq 31) "shared model budget $completed/$failed"
    Assert-Spec04True ($sharedModel.Calls -eq 1 -and $sharedCounter.Value -eq 0) 'shared model effects'
    $usage = Get-PraxoDelegationUsage -Delegation $sharedDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 32 -and $usage.ModelCalls -eq 1 -and $usage.ToolCalls -eq 0) 'shared model usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $sharedDelegation -TimeoutMilliseconds 3000
}

$toolModel = [Spec04DelegationModel]::new()
$toolModel.Mode = 'tool'
$toolModel.ToolName = 'read'
$toolCounter = [Spec04Counter]::new()
$toolDelegation = New-Spec04Delegation -Model $toolModel `
    -Tools @([Spec04CountingTool]::new('read', $toolCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy `
    -ChildRuns 64 -ModelCalls 128 -ToolCalls 1 -MaxDepth 1 -Workers 16 -Capacity 64
try {
    $handles = [System.Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt 16; $index++) {
        $handles.Add((Invoke-PraxoDelegationLaunch -Delegation $toolDelegation `
            -Parent $toolDelegation.RootHandle -Prompt 'read' -Tools @('read')))
    }
    $completed = 0
    foreach ($handle in $handles) {
        $task = Get-PraxoDelegationTask -Delegation $toolDelegation -Handle $handle -Wait -TimeoutMilliseconds 15000
        if ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) { $completed++ }
    }
    Assert-Spec04True ($completed -eq 1 -and $toolCounter.Value -eq 1) 'concurrent tool budget'
    $usage = Get-PraxoDelegationUsage -Delegation $toolDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 16 -and $usage.ModelCalls -eq 17 -and $usage.ToolCalls -eq 1) 'concurrent tool usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $toolDelegation -TimeoutMilliseconds 3000
}
Write-Output 'spec04 delegation shared model and tool budgets passed'

$exhaustModel = [Spec04CountingModel]::new('done')
$exhaustCounter = [Spec04Counter]::new()
$exhaustDelegation = New-Spec04Delegation -Model $exhaustModel `
    -Tools @([Spec04CountingTool]::new('read', $exhaustCounter)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy `
    -ChildRuns 1 -ModelCalls 1 -ToolCalls 1 -MaxDepth 1 -Workers 1 -Capacity 4
try {
    $child = Invoke-PraxoDelegationLaunch -Delegation $exhaustDelegation `
        -Parent $exhaustDelegation.RootHandle -Prompt 'run' -Tools @()
    $task = Get-PraxoDelegationTask -Delegation $exhaustDelegation -Handle $child -Wait
    Assert-Spec04True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'budget first run'
    Assert-Spec04True ($exhaustModel.Calls -eq 1) 'budget first model call'
    $reason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $exhaustDelegation `
            -Parent $exhaustDelegation.RootHandle -Prompt 'again' -Tools @()
    }
    Assert-Spec04True ($reason -eq 'budget-denied') "budget exhaustion reason $reason"
    Assert-Spec04True ($exhaustModel.Calls -eq 1 -and $exhaustCounter.Value -eq 0) 'budget exhaustion zero extra effects'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $exhaustDelegation -TimeoutMilliseconds 3000
}

$failSiblingModel = [Spec04DelegationModel]::new()
$failSiblingModel.Mode = 'tool'
$failSiblingModel.ToolName = 'read'
$failSiblingCounter = [Spec04Counter]::new()
$failSiblingDelegation = New-Spec04Delegation -Model $failSiblingModel `
    -Tools @([Spec04CountingTool]::new('read', $failSiblingCounter, $true)) `
    -Delegable @('read') -Ceiling @('read') -Policy $allowPolicy `
    -ChildRuns 2 -ModelCalls 2 -ToolCalls 1 -MaxDepth 1 -Workers 2 -Capacity 8
try {
    $first = Invoke-PraxoDelegationLaunch -Delegation $failSiblingDelegation `
        -Parent $failSiblingDelegation.RootHandle -Prompt 'read' -Tools @('read')
    $second = Invoke-PraxoDelegationLaunch -Delegation $failSiblingDelegation `
        -Parent $failSiblingDelegation.RootHandle -Prompt 'read' -Tools @('read')
    $firstTask = Get-PraxoDelegationTask -Delegation $failSiblingDelegation -Handle $first -Wait -TimeoutMilliseconds 5000
    $secondTask = Get-PraxoDelegationTask -Delegation $failSiblingDelegation -Handle $second -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($firstTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed -and
        $secondTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) 'child failure status'
    Assert-Spec04True ($failSiblingCounter.Value -eq 1) 'failed child tool effect once'
    $usage = Get-PraxoDelegationUsage -Delegation $failSiblingDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 2 -and $usage.ModelCalls -eq 2 -and $usage.ToolCalls -eq 1) 'failure does not reset sibling budget'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $failSiblingDelegation -TimeoutMilliseconds 3000
}
Write-Output 'spec04 delegation budget exhaustion and failure isolation passed'

$runner = [Spec04RecordingDelegationRunner]::new()
$gate = [Spec04DelegationGate]::new()
$queuedDelegation = New-Spec04Delegation -Model ([Praxo.Core.StaticModel]::new('done')) `
    -Tools @() -Policy $allowPolicy -ChildRuns 1 -ModelCalls 1 -ToolCalls 1 -MaxDepth 1 `
    -Workers 1 -Capacity 4 -Runner $runner -BeforeClaim $gate.WaitAction
try {
    $queued = Invoke-PraxoDelegationLaunch -Delegation $queuedDelegation `
        -Parent $queuedDelegation.RootHandle -Prompt 'hold' -Tools @()
    Assert-Spec04True ($gate.WaitClaimed(2000)) 'queued worker claimed'
    Invoke-PraxoDelegationCancel -Delegation $queuedDelegation -Handle $queued
    $queuedTask = Get-PraxoDelegationTask -Delegation $queuedDelegation -Handle $queued -Wait -TimeoutMilliseconds 2000
    Assert-Spec04True ($queuedTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled) 'queued cancel status'
    $gate.Release()
    $reason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $queuedDelegation `
            -Parent $queuedDelegation.RootHandle -Prompt 'again' -Tools @()
    }
    Assert-Spec04True ($reason -eq 'budget-denied') "queued cancel refund $reason"
    Assert-Spec04True ($runner.EnteredCount -eq 0) 'queued cancel entered runner'
    $usage = Get-PraxoDelegationUsage -Delegation $queuedDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 1 -and $usage.ModelCalls -eq 0) 'queued cancel usage'
} finally {
    $gate.Release()
    $null = Close-PraxoGovernedDelegation -Delegation $queuedDelegation -TimeoutMilliseconds 3000
    $gate.Dispose()
}

$descendantModel = [Spec04DelegationModel]::new()
$descendantModel.Mode = 'cancel-on-second'
$descendantModel.Content = 'done'
$descendantDelegation = New-Spec04Delegation -Model $descendantModel `
    -Tools @() -Policy $allowPolicy -ChildRuns 4 -ModelCalls 4 -ToolCalls 1 -MaxDepth 2 `
    -Workers 2 -Capacity 8
try {
    $descendantModel.Host = $descendantDelegation
    $parent = Invoke-PraxoDelegationLaunch -Delegation $descendantDelegation `
        -Parent $descendantDelegation.RootHandle -Prompt 'parent' -Tools @()
    $parentTask = Get-PraxoDelegationTask -Delegation $descendantDelegation -Handle $parent -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($parentTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'parent task completed'
    $descendantModel.CancelHandle = $parent
    $child = Invoke-PraxoDelegationLaunch -Delegation $descendantDelegation `
        -Parent $parent -Prompt 'child' -Tools @()
    $childTask = Get-PraxoDelegationTask -Delegation $descendantDelegation -Handle $child -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($childTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled) 'descendant cancellation propagated'
    $usage = Get-PraxoDelegationUsage -Delegation $descendantDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 2 -and $usage.ModelCalls -eq 2 -and $usage.ToolCalls -eq 0) 'descendant cancel usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $descendantDelegation -TimeoutMilliseconds 3000
}
Write-Output 'spec04 delegation queued and in-flight cancellation passed'

$blockingRunner = [Spec04BlockingDelegationRunner]::new()
$blockingDelegation = New-Spec04Delegation -Model ([Praxo.Core.StaticModel]::new('done')) `
    -Tools @() -Policy $allowPolicy -ChildRuns 3 -ModelCalls 1 -ToolCalls 1 -MaxDepth 1 `
    -Workers 1 -Capacity 1 -Runner $blockingRunner
try {
    $first = Invoke-PraxoDelegationLaunch -Delegation $blockingDelegation `
        -Parent $blockingDelegation.RootHandle -Prompt 'first' -Tools @()
    Assert-Spec04True ($blockingRunner.WaitEntered(2000)) 'blocking runner entered'
    $second = Invoke-PraxoDelegationLaunch -Delegation $blockingDelegation `
        -Parent $blockingDelegation.RootHandle -Prompt 'second' -Tools @()
    $queueReason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $blockingDelegation `
            -Parent $blockingDelegation.RootHandle -Prompt 'third' -Tools @()
    }
    Assert-Spec04True ($queueReason -eq 'queue-full') "queue full reason $queueReason"
    Invoke-PraxoDelegationCancel -Delegation $blockingDelegation -Handle $second
    $secondTask = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $second -Wait -TimeoutMilliseconds 2000
    Assert-Spec04True ($secondTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled) 'queued cancel status'
    $replacement = Invoke-PraxoDelegationLaunch -Delegation $blockingDelegation `
        -Parent $blockingDelegation.RootHandle -Prompt 'replacement' -Tools @()
    $runningBefore = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $first
    Assert-Spec04True ($runningBefore.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Running) 'running before cancel'
    Invoke-PraxoDelegationCancel -Delegation $blockingDelegation -Handle $first
    $runningAfter = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $first
    Assert-Spec04True ($runningAfter.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Running) 'cancel request not terminal before exit'
    $blockingRunner.Release()
    $firstTask = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $first -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($firstTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled -and
        $firstTask.Output -eq '' -and $firstTask.Error -eq '') 'late output and error suppressed'
    $replacementTask = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $replacement -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($replacementTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'replacement completes'
    $refundReason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $blockingDelegation `
            -Parent $blockingDelegation.RootHandle -Prompt 'over-budget' -Tools @()
    }
    Assert-Spec04True ($refundReason -eq 'budget-denied') "queued cancel refund $refundReason"
    $usage = Get-PraxoDelegationUsage -Delegation $blockingDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 3) "capacity reuse usage $($usage.ChildRuns)"
    Invoke-PraxoDelegationCancel -Delegation $blockingDelegation -Handle $replacement
    $completedSnapshot = Get-PraxoDelegationTask -Delegation $blockingDelegation -Handle $replacement
    Assert-Spec04True ($completedSnapshot.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed -and
        $completedSnapshot.Output -eq 'late') 'terminal snapshot preserved'
} finally {
    $blockingRunner.Release()
    $null = Close-PraxoGovernedDelegation -Delegation $blockingDelegation -TimeoutMilliseconds 3000
    $blockingRunner.Dispose()
}

$closeRunner = [Spec04BlockingDelegationRunner]::new()
$closeDelegation = New-Spec04Delegation -Model ([Praxo.Core.StaticModel]::new('done')) `
    -Tools @() -Policy $allowPolicy -ChildRuns 2 -ModelCalls 1 -ToolCalls 1 -MaxDepth 1 `
    -Workers 1 -Capacity 2 -Runner $closeRunner
try {
    $running = Invoke-PraxoDelegationLaunch -Delegation $closeDelegation `
        -Parent $closeDelegation.RootHandle -Prompt 'running' -Tools @()
    Assert-Spec04True ($closeRunner.WaitEntered(2000)) 'close blocking runner entered'
    $queued = Invoke-PraxoDelegationLaunch -Delegation $closeDelegation `
        -Parent $closeDelegation.RootHandle -Prompt 'queued' -Tools @()
    $closedEarly = Close-PraxoGovernedDelegation -Delegation $closeDelegation -TimeoutMilliseconds 50
    Assert-Spec04True ($false -eq $closedEarly) 'close timeout reports uncooperative runner'
    $queuedTask = Get-PraxoDelegationTask -Delegation $closeDelegation -Handle $queued -Wait -TimeoutMilliseconds 2000
    Assert-Spec04True ($queuedTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled) 'queued shutdown canceled'
    $runningSnapshot = Get-PraxoDelegationTask -Delegation $closeDelegation -Handle $running
    Assert-Spec04True ($runningSnapshot.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Running) 'close timeout leaves running non-terminal'
    $closeRunner.Release()
    $runningTask = Get-PraxoDelegationTask -Delegation $closeDelegation -Handle $running -Wait -TimeoutMilliseconds 5000
    Assert-Spec04True ($runningTask.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Canceled -and
        $runningTask.Output -eq '' -and $runningTask.Error -eq '') 'close late result suppressed'
    $closedLate = Close-PraxoGovernedDelegation -Delegation $closeDelegation -TimeoutMilliseconds 3000
    Assert-Spec04True ($closedLate) 'close returns true after runner exits'
} finally {
    $closeRunner.Release()
    $null = Close-PraxoGovernedDelegation -Delegation $closeDelegation -TimeoutMilliseconds 3000
    $closeRunner.Dispose()
}
Write-Output 'spec04 delegation cancellation lifecycle and close timeout passed'

$admissionModel = [Spec04CountingModel]::new('done')
$admissionDelegation = New-Spec04Delegation -Model $admissionModel `
    -Tools @() -Policy $allowPolicy -ChildRuns 32 -ModelCalls 32 -ToolCalls 0 -MaxDepth 1 `
    -Workers 8 -Capacity 64
try {
    $admission = [Spec04TestSupport]::ParallelDelegationLaunch($admissionDelegation, 64)
    Assert-Spec04True ($admission.Admitted.Count -eq 32 -and $admission.Denied -eq 32) `
        "concurrent admissions $($admission.Admitted.Count)/$($admission.Denied)"
    $completed = 0
    foreach ($handle in $admission.Admitted) {
        $task = Get-PraxoDelegationTask -Delegation $admissionDelegation -Handle $handle -Wait -TimeoutMilliseconds 10000
        if ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) { $completed++ }
    }
    Assert-Spec04True ($completed -eq 32) "admitted tasks completed $completed"
    Assert-Spec04True ($admissionModel.Calls -eq 32) 'admitted model calls'
    $depthReason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $admissionDelegation `
            -Parent $admission.Admitted[0] -Prompt 'nested' -Tools @()
    }
    Assert-Spec04True ($depthReason -eq 'depth-denied') "admission depth reason $depthReason"
    Invoke-PraxoDelegationCancel -Delegation $admissionDelegation -Handle $admission.Admitted[0]
    $againReason = Get-Spec04DelegationErrorReason {
        Invoke-PraxoDelegationLaunch -Delegation $admissionDelegation `
            -Parent $admissionDelegation.RootHandle -Prompt 'after' -Tools @()
    }
    Assert-Spec04True ($againReason -eq 'budget-denied') "admission cancel refund $againReason"
    $usage = Get-PraxoDelegationUsage -Delegation $admissionDelegation
    Assert-Spec04True ($usage.ChildRuns -eq 32 -and $usage.ModelCalls -eq 32 -and $usage.ToolCalls -eq 0) 'admission usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $admissionDelegation -TimeoutMilliseconds 3000
}
Write-Output 'spec04 delegation concurrent admission passed (32 admitted/32 denied, 32 completed)'
Write-Output 'PowerShell spec04 delegation agent tests passed'
