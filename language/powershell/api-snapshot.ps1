param([switch]$Check)

$ErrorActionPreference = 'Stop'
$modulePath = Join-Path $PSScriptRoot 'praxo-core-ps/praxo-core-ps.psd1'
$manifest = Import-PowerShellDataFile $modulePath

$version = (Get-Content (Join-Path $PSScriptRoot 'VERSION') -Raw).Trim()
$spec = [string]$manifest.PrivateData.PraxoSpecVersion
if ([string]::IsNullOrWhiteSpace($spec)) {
    throw 'module manifest is missing PraxoSpecVersion'
}
$module = Import-Module $modulePath -Force -PassThru
$functions = [string[]]@($module.ExportedFunctions.Keys)
$differences = @(Compare-Object -ReferenceObject @($manifest.FunctionsToExport) -DifferenceObject $functions)
if ($differences.Count -gt 0) {
    throw "module exports differ from manifest: $($differences | Out-String)"
}
[Array]::Sort($functions, [System.StringComparer]::Ordinal)
$content = (@(
    "# PRAXO-CORE PowerShell API $version",
    "# SPEC_VERSION $spec",
    ''
) + $functions) -join "`n"
$content += "`n"
$target = Join-Path $PSScriptRoot "api/$version.txt"

if ($Check) {
    if (-not (Test-Path $target)) {
        throw "missing snapshot: $target"
    }
    $expected = (Get-Content $target) -join "`n"
    if ($expected -ne $content.TrimEnd("`n")) {
        throw "snapshot is stale: $target"
    }
    Write-Output "snapshot is current: $target"
    return
}

New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
Set-Content -Path $target -Value $content -NoNewline -Encoding utf8
Write-Output "wrote $target"
