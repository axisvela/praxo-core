$ErrorActionPreference = 'Stop'

function Assert-Spec04True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

function Get-Spec04BaseError {
    param($ErrorRecord)
    $ErrorRecord.Exception.GetBaseException()
}

$script:Spec04ModulePath = Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1'
Import-Module $script:Spec04ModulePath -Force

$script:Spec04SpecRoot = if ($env:PRAXO_SPEC_ROOT) {
    (Resolve-Path -LiteralPath $env:PRAXO_SPEC_ROOT).Path
} else {
    Join-Path (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path 'spec'
}
$script:Spec04ExpectedVersion = (Get-Content (Join-Path $PSScriptRoot '../VERSION') -Raw).Trim()

function Get-Spec04FixturePath {
    param([Parameter(Mandatory = $true)][string]$Relative)
    Join-Path $script:Spec04SpecRoot $Relative
}

function Assert-Spec04IsolatedOrigin {
    if (-not $env:PRAXO_ISOLATED_ROOT) { return }
    $root = (Resolve-Path -LiteralPath $env:PRAXO_ISOLATED_ROOT).Path
    $info = Get-PraxoCoreInfo
    Assert-Spec04True ($info.Assembly.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) 'isolated core assembly origin'
    $module = Get-Module praxo-core-ps
    Assert-Spec04True ($module.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) 'isolated module origin'
    $bridge = [AppDomain]::CurrentDomain.GetAssemblies() |
        Where-Object { $_.GetName().Name -eq 'Praxo.PowerShell' } |
        Select-Object -First 1
    Assert-Spec04True ($null -ne $bridge -and $bridge.Location.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) 'isolated bridge assembly origin'
    Assert-Spec04True ($info.SpecVersion -eq '0.4.0') 'isolated spec version 0.4.0'
    Assert-Spec04True ($info.Version -eq $script:Spec04ExpectedVersion) 'isolated wrapper version'
}

function Initialize-Spec04Fixtures {
    if ('Spec04TestSupport' -as [type]) { return }
    $null = New-PraxoConfigBindings
    $core = (Get-PraxoCoreInfo).Assembly
    $bridge = [AppDomain]::CurrentDomain.GetAssemblies() |
        Where-Object { $_.GetName().Name -eq 'Praxo.PowerShell' } |
        Select-Object -First 1
    $references = @($core, $bridge.Location) + @(
        Get-ChildItem -LiteralPath (Join-Path $PSHOME 'ref') -Filter *.dll |
            ForEach-Object { $_.FullName }
    )
    $source = (@(
        'Spec04GovernanceFixtures.cs',
        'Spec04ConfigFixtures.cs',
        'Spec04DelegationFixtures.cs'
    ) | ForEach-Object { Get-Content (Join-Path $PSScriptRoot $_) -Raw }) -join "`n"
    Add-Type -TypeDefinition $source -ReferencedAssemblies $references -CompilerOptions "/nowarn:1701"
}
