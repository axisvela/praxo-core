function New-PraxoOtelLifecycle {
    param(
        [string]$Endpoint = 'http://127.0.0.1:4318/v1/traces',
        [string]$MetricsEndpoint = 'http://127.0.0.1:4318/v1/metrics',
        [string]$ServiceName = 'praxo-core',
        [switch]$IncludeCorrelationIds,
        [switch]$DisableMetrics,
        [ValidateRange(1, 65536)][int]$Capacity = 256,
        [ValidateRange(1, 300)][int]$TimeoutSeconds = 30,
        [string]$TraceParent,
        [string]$TraceState,
        [string[]]$Links = @(),
        $Transport
    )
    Import-PraxoBridgeAssembly
    $options = [Praxo.Core.OtelLifecycleOptions]::new()
    $options.Endpoint = $Endpoint
    $options.MetricsEndpoint = $MetricsEndpoint
    $options.ServiceName = $ServiceName
    $options.IncludeCorrelationIds = [bool]$IncludeCorrelationIds
    $options.EnableMetrics = -not $DisableMetrics
    $options.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    if ($PSBoundParameters.ContainsKey('TraceParent')) { $options.TraceParent = $TraceParent }
    if ($PSBoundParameters.ContainsKey('TraceState')) { $options.TraceState = $TraceState }
    $spanLinks = [Praxo.Core.OtelSpanLink[]]@(
        foreach ($link in $Links) { [Praxo.Core.OtelSpanLink]::FromTraceParent($link) }
    )
    [Praxo.PowerShell.OtelLifecycleBridge]::new($options, $Capacity, $spanLinks, $Transport)
}

function Sync-PraxoOtelLifecycle {
    param(
        [Parameter(Mandatory = $true)]$Adapter,
        [ValidateRange(1, 300000)][int]$TimeoutMilliseconds = 5000
    )
    $Adapter.Flush([TimeSpan]::FromMilliseconds($TimeoutMilliseconds))
}

function Close-PraxoOtelLifecycle {
    param([Parameter(Mandatory = $true)]$Adapter)
    $Adapter.Dispose()
}

$script:PraxoAdapterExports = @($script:PraxoAdapterExports) + @(
    'New-PraxoOtelLifecycle', 'Sync-PraxoOtelLifecycle', 'Close-PraxoOtelLifecycle'
)
