$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

foreach ($name in @('New-PraxoFuncSubagentRunner', 'New-PraxoSubagentRequest', 'Invoke-PraxoSubagent')) {
    Assert-True ($null -ne (Get-Command $name -Module 'praxo-core-ps' -ErrorAction Stop)) "$name exported"
}
Assert-True ($null -eq (Get-Command 'New-PraxoSubagentManager' -Module 'praxo-core-ps' -ErrorAction SilentlyContinue)) 'legacy manager not exported'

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
}

$failureRunner = New-PraxoFuncSubagentRunner -Run { param($request) throw 'runner failed' }
$runnerFailed = $false
try {
    $null = $failureRunner.RunAsync($request).GetAwaiter().GetResult()
} catch {
    $runnerFailed = $_.Exception.GetBaseException().Message -match 'runner failed'
}
Assert-True $runnerFailed 'runner propagates callback failure'

if (-not ('PraxoPowerShellDelegationTestPolicy' -as [type])) {
    Add-Type -TypeDefinition @'
using Praxo.Core;
using CoreAction = Praxo.Core.Action;
public sealed class PraxoPowerShellDelegationTestPolicy : IPolicyHook
{
    public Decision Authorize(CoreAction action) => Decision.Allow("ok");
}
'@ -ReferencedAssemblies (Get-PraxoCoreInfo).Assembly -CompilerOptions "/nowarn:1701"
}

$limits = New-PraxoDelegationLimits -ChildRuns 1 -ModelCalls 1 -ToolCalls 0 -MaxDepth 1
$delegation = New-PraxoGovernedDelegation -Model ([Praxo.Core.StaticModel]::new('governed')) `
    -Policy ([PraxoPowerShellDelegationTestPolicy]::new()) -Limits $limits -Workers 1 -Capacity 4
try {
    $handle = Invoke-PraxoDelegationLaunch -Delegation $delegation `
        -Parent $delegation.RootHandle -Prompt 'work'
    $task = Get-PraxoDelegationTask -Delegation $delegation -Handle $handle `
        -Wait -TimeoutMilliseconds 5000
    Assert-True ($task.Status -eq [Praxo.Core.Delegation.SubagentStatus]::Completed) 'governed delegation completed'
    Assert-True ($task.Output -eq 'governed') 'governed delegation output'
    $usage = Get-PraxoDelegationUsage -Delegation $delegation
    Assert-True ($usage.ChildRuns -eq 1 -and $usage.ModelCalls -eq 1 -and $usage.ToolCalls -eq 0) 'governed delegation usage'
} finally {
    $null = Close-PraxoGovernedDelegation -Delegation $delegation -TimeoutMilliseconds 3000
}

Write-Output 'PowerShell delegation tests passed'
