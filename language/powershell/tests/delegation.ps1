$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

foreach ($name in @('New-PraxoFuncSubagentRunner', 'New-PraxoSubagentManager')) {
    Assert-True ($null -ne (Get-Command $name -Module 'praxo-core-ps' -ErrorAction Stop)) "$name exported"
}

$request = New-PraxoSubagentRequest -ParentSessionId 'parent' -AgentId 'child' -Prompt 'work'
foreach ($asyncResult in @($false, $true)) {
    $run = {
        param($request)
        $result = [Praxo.Core.Delegation.SubagentResult]::new()
        $result.AgentId = $request.AgentId
        $result.Output = "$($request.ParentSessionId):$($request.Prompt)"
        if ($asyncResult) {
            return [System.Threading.Tasks.Task[Praxo.Core.Delegation.SubagentResult]]::FromResult($result)
        }
        $result
    }.GetNewClosure()
    $runner = New-PraxoFuncSubagentRunner -Run $run
    Assert-True ($runner -is [Praxo.Core.Delegation.SubagentRunner]) 'runner implements C# interface'
    $result = $runner.RunAsync($request).GetAwaiter().GetResult()
    Assert-True ($result.Output -eq 'parent:work') 'runner invokes callback'
    $manager = New-PraxoSubagentManager -Runner $runner
    Assert-True ($manager -is [Praxo.Core.Delegation.SubagentManager]) 'manager uses C# type'
    $task = $manager.Launch($request)
    $completed = $manager.WaitAsync($task.Id, [TimeSpan]::FromSeconds(10)).GetAwaiter().GetResult()
    Assert-True ($completed.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) "manager completes callback: $($completed.Error)"
    Assert-True ($completed.Output -eq 'parent:work') 'manager preserves callback output'
    Assert-True ($manager.Check($task.Id).AgentId -eq 'child') 'manager tracks task'
}

$runner = New-PraxoFuncSubagentRunner -Run { param($request) throw 'runner failed' }
$manager = New-PraxoSubagentManager -Runner $runner
$task = $manager.Launch($request)
$failed = $manager.WaitAsync($task.Id, [TimeSpan]::FromSeconds(10)).GetAwaiter().GetResult()
Assert-True ($failed.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Failed) 'manager captures callback failure'
Assert-True ($failed.Error -match 'runner failed') 'manager preserves callback error'

Write-Output 'PowerShell delegation tests passed'
