function New-PraxoOtelSinkOptions {
    param(
        [string]$Endpoint = 'http://127.0.0.1:4318/v1/traces',
        [string]$ServiceName = 'praxo-core',
        [string[]]$AllowedDataKeys = @(),
        [switch]$IncludeCorrelationIds,
        [int]$TimeoutSeconds = 30
    )
    Import-PraxoCoreAssembly
    $options = [Praxo.Core.OtelSinkOptions]::new()
    $options.Endpoint = $Endpoint
    $options.ServiceName = $ServiceName
    $options.IncludeCorrelationIds = [bool]$IncludeCorrelationIds
    $options.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    foreach ($key in $AllowedDataKeys) {
        $options.AllowedDataKeys.Add($key)
    }
    $options
}

function New-PraxoOtelSink {
    param(
        [Parameter(Mandatory = $true)]$Options,
        [scriptblock]$Transport
    )
    Import-PraxoCoreAssembly
    if ($Transport) {
        $delegate = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Transport,
            [Praxo.Core.OtelTransport]
        )
        [Praxo.Core.OtelSink]::new($Options, $delegate)
    } else {
        [Praxo.Core.OtelSink]::new($Options)
    }
}

function Send-PraxoOtelEvent {
    param(
        [Parameter(Mandatory = $true)]$Sink,
        [Parameter(Mandatory = $true)]$Event
    )
    $Sink.Emit($Event)
}

function New-PraxoOtelMetricsOptions {
    param(
        [string]$Endpoint = 'http://127.0.0.1:4318/v1/metrics',
        [string]$ServiceName = 'praxo-core',
        [int]$TimeoutSeconds = 30
    )
    Import-PraxoCoreAssembly
    $options = [Praxo.Core.OtelMetricsOptions]::new()
    $options.Endpoint = $Endpoint
    $options.ServiceName = $ServiceName
    $options.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    $options
}

function New-PraxoOtelMetrics {
    param(
        [Parameter(Mandatory = $true)]$Options,
        [scriptblock]$Transport
    )
    Import-PraxoCoreAssembly
    if ($Transport) {
        $delegate = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Transport,
            [Praxo.Core.OtelTransport]
        )
        [Praxo.Core.OtelMetrics]::new($Options, $delegate)
    } else {
        [Praxo.Core.OtelMetrics]::new($Options)
    }
}

function Send-PraxoOtelFailureMetric {
    param(
        [Parameter(Mandatory = $true)]$Metrics,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Labels
    )
    Import-PraxoCoreAssembly
    $dictionary = [System.Collections.Generic.Dictionary[string, string]]::new(
        [System.StringComparer]::Ordinal
    )
    foreach ($key in $Labels.Keys) {
        $dictionary[[string]$key] = [string]$Labels[$key]
    }
    $Metrics.RecordFailure($dictionary)
}

$script:PraxoAdapterExports = @($script:PraxoAdapterExports) + @(
    'New-PraxoOtelSinkOptions',
    'New-PraxoOtelSink',
    'Send-PraxoOtelEvent',
    'New-PraxoOtelMetricsOptions',
    'New-PraxoOtelMetrics',
    'Send-PraxoOtelFailureMetric'
)
