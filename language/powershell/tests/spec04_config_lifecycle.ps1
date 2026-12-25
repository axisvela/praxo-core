. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
if (-not ('Spec04TestSupport' -as [type])) {
    Initialize-Spec04Fixtures
}

function Get-LifecycleDocument {
    param([switch]$NoExtensions)
    $path = Join-Path (Get-Spec04FixturePath 'portable-config') 'valid/with-mcp-servers.json'
    $text = (Get-Content -LiteralPath $path -Raw).Replace(
        '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
    $document = $text | ConvertFrom-Json
    $secondary = [pscustomobject]@{
        id = 'calendar.secondary.v1'
        transport = 'host-bound'
        binding = 'calendar.other.v1'
        capabilities = @('tools.list')
        required = $true
    }
    $document.mcpServers = @($document.mcpServers) + @($secondary)
    if (-not $NoExtensions) {
        $extPath = Join-Path (Get-Spec04FixturePath 'portable-config') 'valid/with-extensions.json'
        $extText = (Get-Content -LiteralPath $extPath -Raw).Replace(
            '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
        $extDocument = $extText | ConvertFrom-Json
        foreach ($extension in $extDocument.extensions) {
            $extension | Add-Member -NotePropertyName required -NotePropertyValue $true -Force
        }
        $document | Add-Member -NotePropertyName extensions -NotePropertyValue @($extDocument.extensions) -Force
    }
    $document | ConvertTo-Json -Depth 50 -Compress
}

function New-ToolResolverScript {
    [scriptblock]{
        param($name, $binding)
        $func = [System.Func[System.Text.Json.Nodes.JsonObject, System.Text.Json.Nodes.JsonNode]]{
            param($arguments)
            return $arguments
        }
        return [Praxo.Core.FuncTool]::new($name, $name, $func)
    }
}

function New-LifecycleBindings {
    param(
        $Harness,
        $Installer,
        $Model,
        [switch]$NoModel,
        [switch]$NoPolicy,
        [switch]$NoTool,
        [switch]$NoInstaller,
        [switch]$NoExtensions,
        [scriptblock]$ToolResolver,
        $PolicyHook
    )
    $script:lifecycleHarness = $Harness
    $params = @{}
    if (-not $NoModel) {
        $params.Model = {
            param($adapter, $modelName)
            return $script:lifecycleModel
        }
        $script:lifecycleModel = if ($null -ne $Model) { $Model } else { [Praxo.Core.StaticModel]::new('done') }
    }
    if (-not $NoPolicy) {
        $params.PolicyHook = if ($null -ne $PolicyHook) { $PolicyHook } else { [Spec04AllowPolicy]::new() }
    }
    if (-not $NoTool) {
        $params.Tool = if ($null -ne $ToolResolver) { $ToolResolver } else { New-ToolResolverScript }
    }
    $params.Capabilities = [string[]]@('final-tool-reauthorization')
    if (-not $NoExtensions) {
        $params.Extensions = [string[]]@('middleware.pii-redaction.v1', 'memory.vector.v1')
    }
    if ($NoInstaller) {
        $params.NoExtensionInstaller = $true
    } elseif ($null -ne $Installer) {
        $params.ExtensionInstaller = $Installer
    }
    if ($null -ne $Harness) {
        $params.McpPlanner = {
            param($id, $binding)
            return $script:lifecycleHarness.Plan($id, $binding)
        }
    }
    New-PraxoConfigBindings @params
}

function New-LifecycleContext {
    $events = [System.Collections.Generic.List[string]]::new()
    $harness = [Spec04McpHarness]::new($events)
    $installer = [Spec04ExtensionInstallerFixture]::new($events)
    $null = $harness.Configure('calendar.remote.v1')
    $null = $harness.Configure('calendar.other.v1')
    [pscustomobject]@{ Events = $events; Harness = $harness; Installer = $installer }
}

function Assert-NoLifecycleSideEffects {
    param($Events, [string]$Context)
    $bad = @($Events | Where-Object { $_ -match '^(open:|close:|install:|activate:|cleanup:)' })
    Assert-Spec04True ($bad.Count -eq 0) "${Context}: unexpected lifecycle events [$($bad -join ',')]"
}

$context = New-LifecycleContext
$bindings = New-LifecycleBindings -Harness $context.Harness -Installer $context.Installer
$result = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument) -Bindings $bindings
Assert-Spec04True $result.Succeeded 'lifecycle success assembly'
Assert-Spec04True ($context.Harness.Opens -eq 2 -and $context.Harness.Closes -eq 0) 'owned transports retained'
$before = $context.Events.Count
for ($index = 0; $index -lt 8; $index++) {
    Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $result).Count -eq 0) 'release diagnostics empty'
}
$tail = @($context.Events | Select-Object -Skip $before)
Assert-Spec04True (($tail -join ',') -eq 'cleanup:memory.vector.v1,cleanup:middleware.pii-redaction.v1,close:calendar.other.v1,close:calendar.remote.v1') `
    "reverse cleanup order mismatch: $($tail -join ',')"
Assert-Spec04True ($context.Harness.Closes -eq 2 -and $context.Harness.Opens -eq 2) 'owned close count'
Write-Output 'spec04 config lifecycle owned release order passed'

$borrowedContext = New-LifecycleContext
$borrowed = [Spec04BorrowedResource]::new()
$entry = $borrowedContext.Harness.Servers['calendar.remote.v1']
$entry.OmitOpen = $true
$entry.Value = $borrowed
$borrowedBindings = New-LifecycleBindings -Harness $borrowedContext.Harness -Installer $borrowedContext.Installer
$borrowedResult = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument -NoExtensions) -Bindings $borrowedBindings
Assert-Spec04True $borrowedResult.Succeeded 'borrowed assembly'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $borrowedResult).Count -eq 0) 'borrowed release clean'
Assert-Spec04True ($borrowedContext.Harness.Opens -eq 1 -and $borrowedContext.Harness.Closes -eq 1) 'owned resource count'
Assert-Spec04True (-not $borrowed.Closed) 'borrowed resource closed'
Write-Output 'spec04 config lifecycle borrowed resource passed'

foreach ($failure in @(
    'server', 'identity', 'capability', 'model', 'tool', 'policy',
    'extension-plan', 'extension-verify', 'extension-lifecycle', 'ceiling'
)) {
    $failContext = New-LifecycleContext
    $docText = Get-LifecycleDocument
    if ($failure -eq 'server') {
        $failContext.Harness.Servers['calendar.other.v1'].Absent = $true
    } elseif ($failure -eq 'identity') {
        $failContext.Harness.Servers['calendar.other.v1'].Id = 'wrong.v1'
    } elseif ($failure -eq 'capability') {
        $failContext.Harness.Servers['calendar.other.v1'].Capabilities = [string[]]@()
    } elseif ($failure -eq 'extension-plan') {
        $failContext.Installer.FailPlan = $true
    } elseif ($failure -eq 'extension-verify') {
        $failContext.Installer.FailVerify = $true
    } elseif ($failure -eq 'ceiling') {
        $doc = $docText | ConvertFrom-Json
        $doc.agent.limits.maxSteps = 20
        $docText = $doc | ConvertTo-Json -Depth 50 -Compress
    }
    $bindingParams = @{
        Harness = $failContext.Harness
        Installer = $failContext.Installer
    }
    if ($failure -eq 'model') { $bindingParams.NoModel = $true }
    if ($failure -eq 'tool') { $bindingParams.NoTool = $true }
    if ($failure -eq 'policy') { $bindingParams.NoPolicy = $true }
    if ($failure -eq 'extension-lifecycle') { $bindingParams.NoInstaller = $true }
    $failBindings = New-LifecycleBindings @bindingParams
    if ($failure -eq 'ceiling') {
        $failResult = Import-PraxoConfigAssembly -Json $docText -Bindings $failBindings -MaxStepsCeiling 4
    } else {
        $failResult = Import-PraxoConfigAssembly -Json $docText -Bindings $failBindings
    }
    Assert-Spec04True (-not $failResult.Succeeded -and $failResult.Diagnostics.Count -gt 0) "preflight failure accepted: $failure"
    Assert-Spec04True ($failContext.Harness.Opens -eq 0) "transport opened before preflight: $failure"
    Assert-NoLifecycleSideEffects -Events $failContext.Events -Context $failure
}
Write-Output 'spec04 config lifecycle preflight failures passed (10 modes)'

$activationContext = New-LifecycleContext
$activationContext.Installer.FailActivate = $true
$activationBindings = New-LifecycleBindings -Harness $activationContext.Harness -Installer $activationContext.Installer
$activationResult = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument) -Bindings $activationBindings
Assert-Spec04True (-not $activationResult.Succeeded) 'extension activation failure accepted'
Assert-Spec04True ($activationResult.Diagnostics[0].Code -eq 'CONFIG_EXTENSION_UNRESOLVED') `
    'extension activation primary diagnostic'
Assert-Spec04True ($activationContext.Harness.Opens -eq 2 -and $activationContext.Harness.Closes -eq 2) `
    'extension activation rollback closes owned transports once'
Assert-Spec04True (($activationContext.Events | Where-Object { $_ -eq 'cleanup:middleware.pii-redaction.v1' }).Count -eq 1) `
    'extension activation rollback cleanup'
Assert-Spec04True (($activationContext.Events | Where-Object { $_ -eq 'cleanup:memory.vector.v1' }).Count -eq 0) `
    'uninstalled extension was cleaned'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $activationResult).Count -eq 0) `
    'extension activation failure release repeat clean'
Write-Output 'spec04 config lifecycle extension activation rollback passed'

$partialContext = New-LifecycleContext
$partialContext.Harness.Servers['calendar.other.v1'].PartialOpen = $true
$partialBindings = New-LifecycleBindings -Harness $partialContext.Harness -Installer $partialContext.Installer
$partialResult = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument -NoExtensions) -Bindings $partialBindings
Assert-Spec04True (-not $partialResult.Succeeded) 'partial open accepted'
Assert-Spec04True ($partialResult.Diagnostics[0].Code -eq 'CONFIG_BINDING_UNRESOLVED') 'partial open primary diagnostic'
Assert-Spec04True ($partialContext.Harness.Opens -eq 2 -and $partialContext.Harness.Closes -eq 2) 'partial open cleanup count'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $partialResult).Count -eq 0) 'partial open release repeat clean'
Write-Output 'spec04 config lifecycle partial open cleanup passed'

$cleanupContext = New-LifecycleContext
$cleanupContext.Harness.Servers['calendar.remote.v1'].FailClose = $true
$cleanupBindings = New-LifecycleBindings -Harness $cleanupContext.Harness -Installer $cleanupContext.Installer
$cleanupResult = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument -NoExtensions) -Bindings $cleanupBindings
Assert-Spec04True $cleanupResult.Succeeded 'cleanup failure assembly should succeed'
$firstCleanup = @(Close-PraxoConfigAssembly -Assembly $cleanupResult)
Assert-Spec04True (($firstCleanup | ForEach-Object { $_.Code }) -contains 'CONFIG_CLEANUP_FAILED') 'cleanup failure diagnostic'
$secondCleanup = @(Close-PraxoConfigAssembly -Assembly $cleanupResult)
Assert-Spec04True (($secondCleanup | ForEach-Object { $_.Code }) -contains 'CONFIG_CLEANUP_FAILED') 'cleanup failure repeated diagnostic'
Assert-Spec04True ($cleanupContext.Harness.Closes -eq 2) 'cleanup failure close count'
Write-Output 'spec04 config lifecycle cleanup failure diagnostics passed'

$timeoutContext = New-LifecycleContext
$timeoutContext.Harness.Servers['calendar.remote.v1'].CloseDelayMs = 120
$timeoutBindings = New-LifecycleBindings -Harness $timeoutContext.Harness -Installer $timeoutContext.Installer
$timeoutResult = Import-PraxoConfigAssembly -Json (Get-LifecycleDocument -NoExtensions) -Bindings $timeoutBindings
Assert-Spec04True $timeoutResult.Succeeded 'timeout assembly should succeed'
$timeoutDiagnostics = @(Close-PraxoConfigAssembly -Assembly $timeoutResult -TimeoutMilliseconds 20)
Assert-Spec04True (($timeoutDiagnostics | ForEach-Object { $_.Code }) -contains 'CONFIG_CLEANUP_INCOMPLETE') 'bounded cleanup timeout diagnostic'
Start-Sleep -Milliseconds 250
Assert-Spec04True ($timeoutContext.Harness.Closes -eq 2) 'bounded cleanup eventual close count'
Write-Output 'spec04 config lifecycle bounded cleanup timeout passed'

$script:toolMap = @{}
$originalLog = [Spec04InvocationLog]::new()
$replacementLog = [Spec04InvocationLog]::new()
$extraLog = [Spec04InvocationLog]::new()
$script:toolMap['catalog.lookup'] = [Spec04RecordingTool]::new('catalog.lookup', $originalLog)
$frozenText = (Get-Content -LiteralPath (Join-Path (Get-Spec04FixturePath 'portable-config') 'example.catalog-read.json') -Raw).Replace(
    '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
$frozenModelScript = '[{"toolCalls":[{"id":"c1","name":"catalog.lookup","arguments":{}}]},{"content":"done"}]'
$frozenPlanner = [scriptblock]{
    param($id, $binding)
    return $null
}
$toolMapResolver = [scriptblock]{
    param($name, $binding)
    return $script:toolMap[$name]
}
$frozenBindings = New-LifecycleBindings -Harness $null -Installer $null -Model ([Spec04ScriptModel]::new($frozenModelScript)) `
    -ToolResolver $toolMapResolver
$frozenResult = Import-PraxoConfigAssembly -Json $frozenText -Bindings $frozenBindings
Assert-Spec04True $frozenResult.Succeeded 'frozen assembly failed'
$expectedRevision = [Convert]::ToHexString(
    [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($frozenText))).ToLowerInvariant()
Assert-Spec04True ($frozenResult.Revision -eq $expectedRevision) 'revision digest mismatch'
$script:toolMap['catalog.lookup'] = [Spec04RecordingTool]::new('catalog.lookup', $replacementLog)
$script:toolMap['extra.tool'] = [Spec04RecordingTool]::new('extra.tool', $extraLog)
$frozenRun = Invoke-PraxoAgent -Agent $frozenResult.Agent `
    -Session (New-PraxoSession -Id 'frozen') -Prompt 'go'
Assert-Spec04True ($frozenRun.Output -eq 'done') 'frozen tool run output'
Assert-Spec04True ($originalLog.Invocations.Count -eq 1 -and $replacementLog.Invocations.Count -eq 0 -and $extraLog.Invocations.Count -eq 0) `
    'frozen tool identity'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $frozenResult).Count -eq 0) 'frozen release clean'
Write-Output 'spec04 config lifecycle frozen scope/revision passed'

$denyLog = [Spec04InvocationLog]::new()
$script:toolMap = @{ 'catalog.lookup' = [Spec04RecordingTool]::new('catalog.lookup', $denyLog) }
$denyBindings = New-LifecycleBindings -Harness $null -Installer $null `
    -Model ([Spec04ScriptModel]::new($frozenModelScript)) `
    -ToolResolver $toolMapResolver `
    -PolicyHook ([Spec04DelegationTracePolicy]::new([string[]]@('catalog.lookup'), $false))
$denyResult = Import-PraxoConfigAssembly -Json $frozenText -Bindings $denyBindings
Assert-Spec04True $denyResult.Succeeded 'policy deny assembly'
$denyCode = ''
try {
    $null = Invoke-PraxoAgent -Agent $denyResult.Agent -Session (New-PraxoSession -Id 'frozen-deny') -Prompt 'go'
} catch {
    $base = Get-Spec04BaseError $_
    if ($base -is [Praxo.Core.PraxoException]) { $denyCode = $base.Code } else { throw }
}
Assert-Spec04True ($denyCode -eq 'AGENT_POLICY_DENIED') "frozen policy deny code $denyCode"
Assert-Spec04True ($denyLog.Invocations.Count -eq 0) 'policy deny executed tool'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $denyResult).Count -eq 0) 'deny release clean'
Write-Output 'spec04 config lifecycle policy denial passed'

$mcpContext = New-LifecycleContext
$hiddenLog = [Spec04InvocationLog]::new()
$script:toolMap = @{
    'catalog.lookup' = [Spec04RecordingTool]::new('catalog.lookup', [Spec04InvocationLog]::new())
    'extra.tool' = [Spec04RecordingTool]::new('extra.tool', $hiddenLog)
}
$mcpDocPath = Join-Path (Get-Spec04FixturePath 'portable-config') 'valid/with-mcp-servers.json'
$mcpText = (Get-Content -LiteralPath $mcpDocPath -Raw).Replace(
    '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
$mcpModelScript = '[{"toolCalls":[{"id":"c1","name":"extra.tool","arguments":{}}]},{"content":"done"}]'
$mcpBindings = New-LifecycleBindings -Harness ([Spec04McpHarness]::new($mcpContext.Events)) `
    -Installer $mcpContext.Installer -Model ([Spec04ScriptModel]::new($mcpModelScript)) `
    -ToolResolver $toolMapResolver -NoExtensions
$mcpBindingsHarness = $script:lifecycleHarness
$entry = $mcpBindingsHarness.Configure('calendar.remote.v1')
$mcpResult = Import-PraxoConfigAssembly -Json $mcpText -Bindings $mcpBindings
Assert-Spec04True $mcpResult.Succeeded 'mcp authority assembly'
$mcpCode = ''
try {
    $null = Invoke-PraxoAgent -Agent $mcpResult.Agent -Session (New-PraxoSession -Id 'mcp-scope') -Prompt 'go'
} catch {
    $base = Get-Spec04BaseError $_
    if ($base -is [Praxo.Core.PraxoException]) { $mcpCode = $base.Code } else { throw }
}
Assert-Spec04True ($mcpCode -in @('AGENT_TOOL_NOT_ALLOWED', 'TOOL_NOT_FOUND')) "mcp widened authority code $mcpCode"
Assert-Spec04True ($hiddenLog.Invocations.Count -eq 0) 'undeclared tool executed via MCP'
Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $mcpResult).Count -eq 0) 'mcp authority release clean'
Write-Output 'spec04 config lifecycle MCP authority boundary passed'

Write-Output 'PowerShell spec04 config lifecycle tests passed'
