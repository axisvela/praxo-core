function New-PraxoConfigBindings {
    param(
        [scriptblock]$Model,
        [object]$DefaultModel,
        [scriptblock]$Tool,
        [scriptblock]$Policy,
        [object]$PolicyHook,
        [scriptblock]$SupportsCapability,
        [string[]]$Capabilities = @(),
        [scriptblock]$SupportsExtension,
        [string[]]$Extensions = @(),
        [scriptblock]$McpPlanner,
        [switch]$NoExtensionInstaller,
        [object]$ExtensionInstaller,
        [scriptblock]$ExtensionPlanner,
        [scriptblock]$Verify,
        [scriptblock]$Install,
        [scriptblock]$Activate,
        [scriptblock]$Cleanup
    )
    Import-PraxoCoreAssembly
    Import-PraxoBridgeAssembly
    if ($NoExtensionInstaller) {
        $bindings = [Praxo.PowerShell.ConfigBindings04]::new()
    } else {
        $bindings = [Praxo.PowerShell.ConfigExtensionBindings04]::new()
    }
    if ($PSBoundParameters.ContainsKey('DefaultModel')) {
        $bindings.DefaultModel = [Praxo.Core.IModel]$DefaultModel
    }
    if ($Model) {
        $bindings.ModelFactory = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Model, [System.Func[string, string, Praxo.Core.IModel]])
    }
    if ($Tool) {
        $bindings.ToolFactory = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Tool, [System.Func[string, string, Praxo.Core.ITool]])
    }
    if ($PSBoundParameters.ContainsKey('PolicyHook')) {
        $bindings.PolicyHook = [Praxo.Core.IPolicyHook]$PolicyHook
    }
    if ($Policy) {
        $bindings.PolicyFactory = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $Policy, [System.Func[string, Praxo.Core.IPolicyHook]])
    }
    if ($SupportsCapability) {
        $bindings.SupportsCapabilityResolver = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $SupportsCapability, [System.Func[string, bool]])
    } elseif ($Capabilities.Count -gt 0) {
        $bindings.Capabilities = [string[]]$Capabilities
    }
    if ($SupportsExtension) {
        $bindings.SupportsExtensionResolver = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $SupportsExtension, [System.Func[string, bool]])
    } elseif ($Extensions.Count -gt 0) {
        $bindings.Extensions = [string[]]$Extensions
    }
    if ($McpPlanner) {
        $bindings.McpPlanner = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $McpPlanner, [System.Func[string, string, Praxo.Core.Config04.McpServerPlan04]])
    }
    if (-not $NoExtensionInstaller) {
        if ($PSBoundParameters.ContainsKey('ExtensionInstaller')) {
            $bindings.Installer = [Praxo.Core.Config04.IConfigExtensionInstaller04]$ExtensionInstaller
        }
        if ($ExtensionPlanner) {
            $bindings.ExtensionPlanner = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
                $ExtensionPlanner,
                [System.Func[string, System.Text.Json.Nodes.JsonObject, Praxo.Core.Config04.ExtensionPlan04]])
        }
        if ($Verify) {
            $bindings.VerifyAction = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
                $Verify, [System.Action[Praxo.Core.Config04.ExtensionPlan04]])
        }
        if ($Install) {
            $bindings.InstallAction = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
                $Install, [System.Func[Praxo.Core.Config04.ExtensionPlan04, object]])
        }
        if ($Activate) {
            $bindings.ActivateAction = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
                $Activate, [System.Action[object]])
        }
        if ($Cleanup) {
            $bindings.CleanupAction = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
                $Cleanup, [System.Action[object, System.Threading.CancellationToken]])
        }
    }
    $bindings
}

function Get-PraxoConfigInputBytes {
    param($Command, [string]$Json, [byte[]]$Bytes, [string]$Path)
    switch ($Command.ParameterSetName) {
        'Json' { Write-Output -NoEnumerate -InputObject ([Text.Encoding]::UTF8.GetBytes($Json)) }
        'Bytes' { Write-Output -NoEnumerate -InputObject ([byte[]]$Bytes) }
        'Path' { Write-Output -NoEnumerate -InputObject ([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).Path)) }
    }
}

function Test-PraxoConfigDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Json')][string]$Json,
        [Parameter(Mandatory = $true, ParameterSetName = 'Bytes')][byte[]]$Bytes,
        [Parameter(Mandatory = $true, ParameterSetName = 'Path')][string]$Path,
        [switch]$AllowNoPolicy
    )
    Import-PraxoCoreAssembly
    Import-PraxoBridgeAssembly
    $data = Get-PraxoConfigInputBytes -Command $PSCmdlet -Json $Json -Bytes $Bytes -Path $Path
    $diagnostics = [Praxo.Core.Config04.PortableConfig04]::Validate($data, [bool]$AllowNoPolicy)
    @($diagnostics | ForEach-Object {
        [pscustomobject]@{
            Stage = $_.Stage
            Code = $_.Code
            Path = @($_.Path)
            Message = $_.Message
        }
    })
}

function Import-PraxoConfigAssembly {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Json')][string]$Json,
        [Parameter(Mandatory = $true, ParameterSetName = 'Bytes')][byte[]]$Bytes,
        [Parameter(Mandatory = $true, ParameterSetName = 'Path')][string]$Path,
        [Parameter(Mandatory = $true)][object]$Bindings,
        [switch]$AllowNoPolicy,
        [int]$MaxStepsCeiling,
        [string]$InstalledContract = '0.4.0',
        [int]$OpenTimeoutMilliseconds = 5000,
        [int]$CleanupTimeoutMilliseconds = 1000,
        [System.Threading.CancellationToken]$CancellationToken = [System.Threading.CancellationToken]::None
    )
    Import-PraxoCoreAssembly
    Import-PraxoBridgeAssembly
    $data = Get-PraxoConfigInputBytes -Command $PSCmdlet -Json $Json -Bytes $Bytes -Path $Path
    $ceiling = $null
    if ($PSBoundParameters.ContainsKey('MaxStepsCeiling')) {
        $ceiling = [Nullable[int]]$MaxStepsCeiling
    }
    $result = [Praxo.Core.Config04.PortableConfig04]::Assemble(
        $data,
        [Praxo.Core.Config04.IConfigBindings04]$Bindings,
        [bool]$AllowNoPolicy,
        $ceiling,
        $InstalledContract,
        [TimeSpan]::FromMilliseconds($OpenTimeoutMilliseconds),
        [TimeSpan]::FromMilliseconds($CleanupTimeoutMilliseconds),
        $CancellationToken
    )
    [pscustomobject]@{
        Succeeded = $result.Succeeded
        Agent = $result.Agent
        Report = $result.Report
        Diagnostics = @($result.Diagnostics)
        Revision = $result.Report.Revision
        Extensions = @($result.Report.Extensions)
        SkippedExtensions = @($result.Report.SkippedExtensions)
        McpServers = @($result.Report.McpServers)
        SkippedMcpServers = @($result.Report.SkippedMcpServers)
    }
}

function Close-PraxoConfigAssembly {
    param(
        [Parameter(Mandatory = $true)]$Assembly,
        [int]$TimeoutMilliseconds
    )
    if ($null -eq $Assembly -or $null -eq $Assembly.Report) {
        return @()
    }
    if ($PSBoundParameters.ContainsKey('TimeoutMilliseconds')) {
        return @($Assembly.Report.Release([TimeSpan]::FromMilliseconds($TimeoutMilliseconds)))
    }
    return @($Assembly.Report.Release())
}

function New-PraxoDelegationLimits {
    param(
        [Parameter(Mandatory = $true)][long]$ChildRuns,
        [Parameter(Mandatory = $true)][long]$ModelCalls,
        [Parameter(Mandatory = $true)][long]$ToolCalls,
        [Parameter(Mandatory = $true)][long]$MaxDepth
    )
    Import-PraxoCoreAssembly
    Import-PraxoBridgeAssembly
    [Praxo.PowerShell.DelegationHost04]::CreateLimits($ChildRuns, $ModelCalls, $ToolCalls, $MaxDepth)
}

function ConvertFrom-PraxoDelegationLimits {
    param(
        [Parameter(Mandatory = $true)][string]$Json,
        [switch]$Root
    )
    Import-PraxoCoreAssembly
    if ($Root) {
        return [Praxo.Core.Delegation.DelegationLimits04]::ParseRootLimits($Json)
    }
    [Praxo.Core.Delegation.DelegationLimits04]::ParseLimits($Json)
}

function New-PraxoGovernedDelegation {
    param(
        [Parameter(Mandatory = $true)]$Model,
        [object[]]$Tools = @(),
        [string[]]$Delegable = @(),
        [string[]]$Ceiling = @(),
        [Parameter(Mandatory = $true)]$Policy,
        [Parameter(Mandatory = $true)]$Limits,
        [int]$Workers = 4,
        [int]$Capacity = 64,
        [object]$Runner,
        [object]$BeforeClaim
    )
    Import-PraxoCoreAssembly
    Import-PraxoBridgeAssembly
    $root = [Praxo.Core.Delegation.DelegationNode04]::CreateRoot(
        [Praxo.Core.IModel]$Model,
        [Praxo.Core.ITool[]]@($Tools),
        [string[]]@($Delegable),
        [string[]]@($Ceiling),
        [Praxo.Core.IPolicyHook]$Policy,
        [Praxo.Core.Delegation.DelegationLimits04]$Limits
    )
    $beforeAction = $null
    if ($BeforeClaim -is [scriptblock]) {
        $beforeAction = [System.Management.Automation.LanguagePrimitives]::ConvertTo(
            $BeforeClaim, [System.Action])
    } elseif ($BeforeClaim -is [System.Action]) {
        $beforeAction = $BeforeClaim
    }
    $delegationRunner = if ($null -eq $Runner) {
        $null
    } else {
        [Praxo.Core.Delegation.IDelegationRunner04]$Runner
    }
    [Praxo.PowerShell.DelegationHost04]::new(
        $root,
        [Praxo.Core.Delegation.DelegationLimits04]$Limits,
        $Workers,
        $Capacity,
        $delegationRunner,
        $beforeAction
    )
}

function Invoke-PraxoDelegationLaunch {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [AllowNull()]$Parent,
        [string]$Prompt = '',
        [string[]]$Tools = @(),
        [string]$LaunchJson,
        [AllowNull()]$AdditionalPolicy
    )
    if ($PSBoundParameters.ContainsKey('LaunchJson')) {
        return $Delegation.LaunchJson($Parent, $LaunchJson, $AdditionalPolicy)
    }
    $Delegation.Launch($Parent, $Prompt, [string[]]@($Tools), $AdditionalPolicy)
}

function Invoke-PraxoDelegationCancel {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [AllowNull()]$Handle
    )
    $Delegation.Cancel($Handle)
}

function Get-PraxoDelegationTask {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [Parameter(Mandatory = $true)]$Handle,
        [switch]$Wait,
        [int]$TimeoutMilliseconds = 30000
    )
    if ($Wait) {
        return $Delegation.Wait($Handle, [TimeSpan]::FromMilliseconds($TimeoutMilliseconds))
    }
    $Delegation.Check($Handle)
}

function Get-PraxoDelegationNode {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [AllowNull()]$Handle
    )
    $Delegation.NodeOf($Handle)
}

function New-PraxoDelegationCall {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [AllowNull()]$Node,
        [Parameter(Mandatory = $true)][string]$Unit,
        [string]$Tool = '',
        [string]$SessionId = ''
    )
    $Delegation.PrepareCall($Node, $Unit, $Tool, $SessionId)
}

function Invoke-PraxoDelegationDispatch {
    param([Parameter(Mandatory = $true)]$Call)
    $result = $Call.Dispatch()
    Write-Output -NoEnumerate -InputObject $result
}

function Invoke-PraxoDelegationRelease {
    param([Parameter(Mandatory = $true)]$Call)
    $Call.Release()
}

function Get-PraxoDelegationUsage {
    param([Parameter(Mandatory = $true)]$Delegation)
    $Delegation.Usage
}

function Close-PraxoGovernedDelegation {
    param(
        [Parameter(Mandatory = $true)]$Delegation,
        [int]$TimeoutMilliseconds = 5000,
        [System.Threading.CancellationToken]$CancellationToken = [System.Threading.CancellationToken]::None
    )
    $Delegation.Close([TimeSpan]::FromMilliseconds($TimeoutMilliseconds), $CancellationToken)
}
