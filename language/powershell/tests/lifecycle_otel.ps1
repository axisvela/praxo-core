$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force
$assembly = (Get-PraxoCoreInfo).Assembly
if (-not ('PsLifecycleModel' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'LifecycleFixtures.cs') -ReferencedAssemblies @(
        $assembly, [System.Text.Json.Nodes.JsonNode].Assembly.Location,
        [System.Collections.Generic.List[object]].Assembly.Location, 'System.Collections',
        'System.Threading', 'System.Threading.Thread'
    ) -CompilerOptions '/nowarn:1701'
}
function Assert-Lifecycle {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "lifecycle assertion failed: $Message" }
}
function New-LifecycleScenario {
    param([string]$Mode = 'tool', [string]$Deny = '', $Adapter)
    $model = [PsLifecycleModel]::new()
    $model.Mode = $Mode
    $capture = [PsLifecycleCapture]::new()
    $capture.Adapter = $Adapter
    $policy = [PsLifecyclePolicy]::new()
    $policy.DenyKind = $Deny
    $first = [PsLifecycleTool]::new()
    $second = [PsLifecycleTool]::new()
    $second.Name = 'second'
    $registry = New-PraxoToolRegistry
    Register-PraxoTool -Registry $registry -Tool $first
    Register-PraxoTool -Registry $registry -Tool $second
    $options = New-PraxoAgentOptions -Model $model -Lifecycle $capture
    $options.Policy = $policy
    $options.Tools = $registry
    $options.MaxSteps = 4
    [pscustomobject]@{
        Model = $model; Capture = $capture; Options = $options; First = $first; Second = $second
    }
}
function Invoke-LifecycleScenario {
    param($Scenario, [switch]$Stream, [switch]$ExpectError)
    $failed = $false
    try {
        $agent = New-PraxoAgent -Options $Scenario.Options
        $session = New-PraxoSession -Id 'private-session'
        if ($Stream) {
            $null = Invoke-PraxoAgentStream -Agent $agent -Session $session -Prompt 'private-prompt' -OnDelta {}
        } else {
            $null = Invoke-PraxoAgent -Agent $agent -Session $session -Prompt 'private-prompt'
        }
    } catch { $failed = $true }
    Assert-Lifecycle ($failed -eq [bool]$ExpectError) 'expected run result'
    $events = $Scenario.Capture.Events
    Assert-Lifecycle ($events.Count -gt 0) 'real events'
    $starts = @($events | Where-Object Phase -eq start)
    $ends = @($events | Where-Object Phase -eq end)
    Assert-Lifecycle ($starts.Count -eq $ends.Count) 'all scopes close'
    foreach ($start in $starts) {
        $match = @($ends | Where-Object {
            $_.Kind -eq $start.Kind -and $_.RunId -eq $start.RunId -and
            $_.ActionId -eq $start.ActionId -and $_.AttemptId -eq $start.AttemptId
        })
        Assert-Lifecycle ($match.Count -eq 1) 'one end per scope'
    }
    Assert-Lifecycle ($events[$events.Count - 1].Kind -eq 'run') 'terminal run cleanup'
}

$transport = [Praxo.Core.OtelInMemoryTransport]::new()
$incoming = '00-12345678901234567890123456789012-1234567890123456-00'
$link = '00-abcdefabcdefabcdefabcdefabcdefab-abcdefabcdefabcd-01'
$adapter = New-PraxoOtelLifecycle -Transport $transport -TraceParent $incoming -TraceState 'vendor=value' -Links @($link)
$scenario = New-LifecycleScenario -Adapter $adapter
Invoke-LifecycleScenario $scenario
Assert-Lifecycle ($transport.Count -eq 0 -and $adapter.PendingCount -gt 0) 'export only on explicit flush'
Assert-Lifecycle ($adapter.ActiveCount -eq 0) 'closed adapter spans'
Assert-Lifecycle (Sync-PraxoOtelLifecycle $adapter) 'flush succeeds'
$spans = @()
$metrics = @()
foreach ($request in $transport.Requests) {
    $payload = ConvertFrom-Json $request.Body
    if ($payload.resourceSpans) { $spans += $payload.resourceSpans.scopeSpans.spans }
    if ($payload.resourceMetrics) { $metrics += $payload.resourceMetrics.scopeMetrics.metrics }
    Assert-Lifecycle ($request.Body -notmatch 'private-|prompt|arguments|credentials|providerBody|errorMessage') 'privacy default'
}
foreach ($name in @('agent.run', 'policy.evaluate', 'model.generate', 'model.attempt', 'tool.invoke', 'tool.attempt')) {
    Assert-Lifecycle ($spans.name -contains $name) "span $name"
}
$run = @($spans | Where-Object name -eq agent.run)[0]
Assert-Lifecycle ($run.parentSpanId -eq '1234567890123456' -and $run.flags -eq 0) 'incoming parent and flags'
Assert-Lifecycle ($run.links.Count -eq 1 -and $run.links[0].spanId -eq 'abcdefabcdefabcd') 'explicit links'
foreach ($span in $spans) {
    Assert-Lifecycle ($span.traceId -eq $run.traceId -and $span.traceState -eq 'vendor=value') 'shared trace context'
    Assert-Lifecycle ([long]$span.endTimeUnixNano -ge [long]$span.startTimeUnixNano) 'nonnegative duration'
    if ($span.name -in @('model.generate', 'tool.invoke')) {
        Assert-Lifecycle ($span.parentSpanId -eq $run.spanId) 'action child of run'
    }
    if ($span.name -in @('model.attempt', 'tool.attempt')) {
        $action = @($spans | Where-Object spanId -eq $span.parentSpanId)[0]
        Assert-Lifecycle ($action.name -in @('model.generate', 'tool.invoke')) 'attempt child of action'
    }
}
foreach ($metric in $metrics) {
    Assert-Lifecycle ($metric.name -in @('praxo.execution.runs', 'praxo.execution.run.duration', 'praxo.execution.attempts')) 'no legacy duplication'
    $points = if ($metric.sum) { $metric.sum.dataPoints } else { $metric.histogram.dataPoints }
    foreach ($point in $points) {
        foreach ($attribute in $point.attributes) {
            Assert-Lifecycle ($attribute.key -in @('outcome', 'kind', 'code', 'category', 'operation')) 'bounded labels'
        }
    }
}
Assert-Lifecycle ($metrics.name -contains 'praxo.execution.run.duration') 'duration histogram'
Close-PraxoOtelLifecycle $adapter

foreach ($deny in @('model.generate', 'tool.invoke')) {
    $scenario = New-LifecycleScenario -Deny $deny
    Invoke-LifecycleScenario $scenario -ExpectError
    $kind = if ($deny -eq 'model.generate') { 'modelAttempt' } else { 'toolAttempt' }
    Assert-Lifecycle (@($scenario.Capture.Events | Where-Object Kind -eq $kind).Count -eq 0) 'denied action no attempt'
    Assert-Lifecycle ($scenario.First.Calls -eq 0) 'denied tool no effect'
    Assert-Lifecycle ($scenario.Capture.Events[-1].Outcome -eq 'policy-denied') 'denial outcome'
}
$scenario = New-LifecycleScenario -Mode failure
Invoke-LifecycleScenario $scenario -ExpectError
Assert-Lifecycle ($scenario.Capture.Events[-1].Outcome -eq 'failed') 'failure outcome'
$scenario = New-LifecycleScenario -Mode timeout
$scenario.Options.Deadline = [TimeSpan]::FromMilliseconds(10)
Invoke-LifecycleScenario $scenario -ExpectError
Assert-Lifecycle ($scenario.Capture.Events[-1].Outcome -eq 'timeout') 'timeout outcome'
$scenario = New-LifecycleScenario -Mode batch
$cancel = [System.Threading.CancellationTokenSource]::new()
$scenario.First.Cancel = $cancel
$scenario.Options.CancellationToken = $cancel.Token
Invoke-LifecycleScenario $scenario -ExpectError
Assert-Lifecycle ($scenario.Capture.Events[-1].Outcome -eq 'cancelled' -and $scenario.Second.Calls -eq 0) 'batch cancellation cleanup'
$cancel.Dispose()
$scenario = New-LifecycleScenario -Mode batch
$scenario.First.Fail = $true
Invoke-LifecycleScenario $scenario -ExpectError
$scenario = New-LifecycleScenario -Mode done
Invoke-LifecycleScenario $scenario -Stream
$options = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -Lifecycle (
    New-PraxoLifecycleObserver { param($event) throw 'private-observer-failure' }
)
$result = Invoke-PraxoAgent -Agent (New-PraxoAgent $options) -Session (New-PraxoSession 'observer') -Prompt go
Assert-Lifecycle ($result.Output -eq 'done') 'observer failure isolation'
$seen = [System.Collections.Generic.List[object]]::new()
$observer = New-PraxoLifecycleObserver { param($event) $seen.Add($event) }
$options = New-PraxoAgentOptions -Model (New-PraxoStaticModel -Content 'done') -Lifecycle $observer
$null = Invoke-PraxoAgent -Agent (New-PraxoAgent $options) -Session (New-PraxoSession 'callback') -Prompt go
Assert-Lifecycle ($seen.Count -gt 0) 'script observer callbacks'

$scenario = New-LifecycleScenario -Mode done
$scenario.Options.ModelMiddleware.Add([PsLifecycleRetry]::Twice)
Invoke-LifecycleScenario $scenario
$attempts = @($scenario.Capture.Events | Where-Object { $_.Kind -eq 'modelAttempt' -and $_.Phase -eq 'start' })
Assert-Lifecycle ($scenario.Model.Calls -eq 2 -and $attempts.Count -eq 1) 'shared Core hidden middleware retry boundary'
Write-Output 'GAP: shared C# Core emits one attempt for ModelMiddleware-internal physical retries; PowerShell does not invent attempts.'

foreach ($invalid in @(
    '00-00000000000000000000000000000000-1234567890123456-01',
    '00-12345678901234567890123456789012-0000000000000000-01',
    '00-ABCDEFABCDEFABCDEFABCDEFABCDEFAB-1234567890123456-01',
    "$incoming`r`nx:bad", "$incoming-extra"
)) {
    $rejected = $false
    try { $null = New-PraxoOtelLifecycle -TraceParent $invalid } catch { $rejected = $true }
    Assert-Lifecycle $rejected 'strict W3C'
    $rejected = $false
    try { $null = New-PraxoOtelLifecycle -Links @($invalid) } catch { $rejected = $true }
    Assert-Lifecycle $rejected 'strict links'
}
foreach ($state in @('vendor=a,vendor=b', 'Vendor=a', "a=x`ny", ('x=' + ('v' * 513)))) {
    $rejected = $false
    try { $null = New-PraxoOtelLifecycle -TraceState $state } catch { $rejected = $true }
    Assert-Lifecycle $rejected 'strict tracestate'
}
$rejected = $false
try { $null = New-PraxoOtelLifecycle -Links (@($link) * 17) } catch { $rejected = $true }
Assert-Lifecycle $rejected 'bounded links'

$transport = [Praxo.Core.OtelInMemoryTransport]::new()
$adapter = New-PraxoOtelLifecycle -Capacity 1 -Transport $transport
$scenario = New-LifecycleScenario -Mode done -Adapter $adapter
Invoke-LifecycleScenario $scenario
Assert-Lifecycle ($adapter.PendingCount -le 1 -and $adapter.ActiveCount -eq 0 -and $adapter.DroppedCount -gt 0) 'bounded active state and drop-new queue'
Assert-Lifecycle (Sync-PraxoOtelLifecycle $adapter) 'bounded queue flush'
Close-PraxoOtelLifecycle $adapter
$transport = [Praxo.Core.OtelInMemoryTransport]::new()
$adapter = New-PraxoOtelLifecycle -Transport $transport -IncludeCorrelationIds
$scenario = New-LifecycleScenario -Mode done -Adapter $adapter
Invoke-LifecycleScenario $scenario
Assert-Lifecycle (Sync-PraxoOtelLifecycle $adapter) 'opt in flush'
Assert-Lifecycle (($transport.Requests.Body -join '') -match 'private-session') 'IDs explicit opt in'
Close-PraxoOtelLifecycle $adapter
if (-not ('PsLifecycleHttp' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'LifecycleHttpFixture.cs')
}
$server = [PsLifecycleHttp]::new(0)
try {
    $adapter = New-PraxoOtelLifecycle -Endpoint $server.Endpoint -MetricsEndpoint $server.Endpoint
    $scenario = New-LifecycleScenario -Mode done -Adapter $adapter
    Invoke-LifecycleScenario $scenario
    Assert-Lifecycle (Sync-PraxoOtelLifecycle $adapter) 'HTTP failures drain without affecting run'
    Assert-Lifecycle ($adapter.FailureCount -gt 0) 'HTTP status failure accounting'
    Close-PraxoOtelLifecycle $adapter
} finally { $server.Dispose() }
$server = [PsLifecycleHttp]::new(500)
try {
    $adapter = New-PraxoOtelLifecycle -Endpoint $server.Endpoint -MetricsEndpoint $server.Endpoint
    $scenario = New-LifecycleScenario -Mode done -Adapter $adapter
    Invoke-LifecycleScenario $scenario
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    Assert-Lifecycle (-not (Sync-PraxoOtelLifecycle $adapter -TimeoutMilliseconds 50)) 'flush deadline result'
    Assert-Lifecycle ($watch.ElapsedMilliseconds -lt 1000 -and $adapter.PendingCount -gt 0) 'flush deadline and retained bounded queue'
    Close-PraxoOtelLifecycle $adapter
    Assert-Lifecycle ($adapter.PendingCount -eq 0 -and $adapter.ActiveCount -eq 0) 'close drops pending without hidden export'
} finally { $server.Dispose() }
Write-Output 'PowerShell lifecycle-v1 and bounded OTLP tests passed'
