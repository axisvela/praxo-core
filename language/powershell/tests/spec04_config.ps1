. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
Initialize-Spec04Fixtures
Assert-Spec04IsolatedOrigin

$info = Get-PraxoCoreInfo
Assert-Spec04True ($info.SpecVersion -eq '0.4.0') 'SPEC_VERSION 0.4.0'
Assert-Spec04True ($info.Version -eq $script:Spec04ExpectedVersion) 'wrapper version matches VERSION'

function Assert-Spec04Diagnostic {
    param($Diagnostics, [string]$Stage, [string]$Code, [string]$Context)
    $found = @($Diagnostics | Where-Object { $_.Stage -eq $Stage -and $_.Code -eq $Code })
    Assert-Spec04True ($found.Count -gt 0) "${Context}: missing $Stage/$Code"
}

$manifest = Get-Content -LiteralPath (Get-Spec04FixturePath 'contract-0.4.0/config-manifest.json') -Raw |
    ConvertFrom-Json
Assert-Spec04True ($manifest.targetSpecVersion -eq '0.4.0') 'config manifest target contract'
Assert-Spec04True (@($manifest.cases).Count -eq 40) "expected 40 config manifest cases"

$sourceCounts = @{}
$manifestPassed = 0
$script:manifestIndex = 0
foreach ($case in $manifest.cases) {
    $script:manifestIndex++
    $source = [string]$case.source
    if (-not $sourceCounts.ContainsKey($source)) { $sourceCounts[$source] = 0 }
    $sourceCounts[$source]++
    $rawPath = Join-Path (Get-Spec04FixturePath 'portable-config') $case.file
    $raw = [Spec04TestSupport]::To04Bytes([IO.File]::ReadAllBytes($rawPath))
    $valid = [bool]$case.valid
    $allow = [bool]$case.hostAllowNoPolicy
    $context = "$($case.source)/$($case.file)"
    $diagnostics = @(Test-PraxoConfigDocument -Bytes $raw -AllowNoPolicy:$allow)
    Assert-Spec04True (($diagnostics.Count -eq 0) -eq $valid) "$context validation validity"

    $script:currentMcpBindings = @{}
    try {
        $parsed = [System.Text.Json.Nodes.JsonNode]::Parse([Text.Encoding]::UTF8.GetString($raw))
        if ($parsed -is [System.Text.Json.Nodes.JsonObject] -and
            $null -ne $parsed['mcpServers'] -and
            $parsed['mcpServers'] -is [System.Text.Json.Nodes.JsonArray]) {
            foreach ($server in $parsed['mcpServers'].AsArray()) {
                if ($server -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
                if ($null -eq $server['id'] -or $null -eq $server['binding']) { continue }
                $serverId = $server['id'].GetValue[string]()
                $serverBinding = $server['binding'].GetValue[string]()
                $caps = [System.Collections.Generic.List[string]]::new()
                if ($null -ne $server['capabilities'] -and
                    $server['capabilities'] -is [System.Text.Json.Nodes.JsonArray]) {
                    foreach ($capability in $server['capabilities'].AsArray()) {
                        $caps.Add($capability.GetValue[string]())
                    }
                }
                if ($caps.Count -eq 0) {
                    foreach ($defaultCapability in @('tools.list', 'tools.call', 'tools.read')) {
                        $caps.Add($defaultCapability)
                    }
                }
                $script:currentMcpBindings[$serverBinding] = @{
                    Id = $serverId
                    Binding = $serverBinding
                    Capabilities = $caps.ToArray()
                }
            }
        }
    } catch {
    }

    $model = [Spec04CountingModel]::new('done')
    $bindings = New-PraxoConfigBindings `
        -DefaultModel $model `
        -PolicyHook ([Spec04AllowPolicy]::new()) `
        -SupportsCapability { param($id) return $true } `
        -SupportsExtension { param($id) return $true } `
        -Tool {
            param($name, $binding)
            $func = [System.Func[System.Text.Json.Nodes.JsonObject, System.Text.Json.Nodes.JsonNode]]{
                param($arguments)
                return $arguments
            }
            return [Praxo.Core.FuncTool]::new($name, $name, $func)
        } `
        -McpPlanner {
            param($id, $binding)
            if (-not $script:currentMcpBindings.ContainsKey($binding)) { return $null }
            $entry = $script:currentMcpBindings[$binding]
            $serverBinding = [Praxo.Core.Config04.McpServerBinding04]::new()
            $serverBinding.Id = $entry.Id
            $serverBinding.Binding = $entry.Binding
            $serverBinding.Capabilities = [string[]]$entry.Capabilities
            return [Praxo.Core.Config04.McpServerPlan04]::new($serverBinding, $null)
        }
    $result = Import-PraxoConfigAssembly -Bytes $raw -Bindings $bindings -AllowNoPolicy:$allow
    if ($valid) {
        Assert-Spec04True $result.Succeeded "$context valid 0.4.0 document rejected"
        Assert-Spec04True ($result.Revision.Length -eq 64) "$context revision digest"
        $run = Invoke-PraxoAgent -Agent $result.Agent `
            -Session (New-PraxoSession -Id "cfg-$script:manifestIndex") -Prompt 'go'
        Assert-Spec04True ($run.Output -eq 'done') "$context run output $($run.Output)"
        Assert-Spec04True ($model.Calls -eq 1) "$context model calls $($model.Calls)"
    } else {
        Assert-Spec04True (-not $result.Succeeded) "$context invalid document accepted"
        Assert-Spec04True ($null -eq $result.Agent) "$context rejected candidate produced Agent"
        Assert-Spec04True ($result.Diagnostics.Count -gt 0) "$context diagnostics empty"
        foreach ($expected in @($case.expect)) {
            if ($null -eq $expected) { continue }
            Assert-Spec04Diagnostic -Diagnostics $result.Diagnostics `
                -Stage ([string]$expected.stage) -Code ([string]$expected.code) -Context $context
        }
    }
    Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $result).Count -eq 0) "$context release clean"
    Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $result).Count -eq 0) "$context repeated release clean"
    $manifestPassed++
}

Assert-Spec04True ($manifestPassed -eq 40) "manifest passed $manifestPassed"
Assert-Spec04True ($sourceCounts['fixtures/manifest.json'] -eq 32) 'manifest source 32'
Assert-Spec04True ($sourceCounts['fixtures/mcp-manifest.json'] -eq 6) 'mcp manifest source 6'
Assert-Spec04True ($sourceCounts['strict-numeric/manifest.json'] -eq 2) 'strict numeric source 2'
Write-Output "spec04 config manifest passed (40 cases: 32/6/2)"

$configuration = Get-Content -LiteralPath (Get-Spec04FixturePath 'contract-0.4.0/configuration.json') -Raw |
    ConvertFrom-Json
Assert-Spec04True ($configuration.targetSpecVersion -eq '0.4.0') 'configuration target contract'
Assert-Spec04True (@($configuration.cases).Count -eq 8) 'expected 8 configuration scenarios'
$scenarioPassed = 0
foreach ($case in $configuration.cases) {
    $documentText = $configuration.document | ConvertTo-Json -Depth 50 -Compress
    $document = $documentText | ConvertFrom-Json
    $server = $document.mcpServers[0]
    if ($case.PSObject.Properties.Name -contains 'required') {
        $server | Add-Member -NotePropertyName required -NotePropertyValue ([bool]$case.required) -Force
    }
    if ($case.PSObject.Properties.Name -contains 'inlineCommand') {
        $server | Add-Member -NotePropertyName command -NotePropertyValue ([string]$case.inlineCommand) -Force
    }
    $documentJson = $document | ConvertTo-Json -Depth 50 -Compress
    $script:scenarioMode = [string]$case.bindings
    $script:scenarioBinding = $configuration.binding
    $hostCapabilities = if ($case.PSObject.Properties.Name -contains 'hostCapabilities') {
        [string[]]@($case.hostCapabilities)
    } else {
        [string[]]@('final-tool-reauthorization')
    }
    $installedContract = if ($case.PSObject.Properties.Name -contains 'installedContract') {
        [string]$case.installedContract
    } else {
        '0.4.0'
    }
    $model = [Spec04CountingModel]::new('configured')
    $bindings = New-PraxoConfigBindings `
        -DefaultModel $model `
        -PolicyHook ([Spec04AllowPolicy]::new()) `
        -Capabilities $hostCapabilities `
        -McpPlanner {
            param($id, $binding)
            if ($script:scenarioMode -eq 'absent') { return $null }
            $bound = [Praxo.Core.Config04.McpServerBinding04]::new()
            $bound.Id = [string]$script:scenarioBinding.id
            $bound.Binding = [string]$script:scenarioBinding.binding
            $bound.Capabilities = [string[]]@($script:scenarioBinding.capabilities)
            if ($script:scenarioMode -eq 'mismatched') {
                $bound.Binding = 'mcp.other.v1'
            } elseif ($script:scenarioMode -eq 'missing-capability') {
                $bound.Capabilities = [string[]]@('tools.list')
            } elseif ($script:scenarioMode -ne 'matching') {
                throw "unknown scenario $script:scenarioMode"
            }
            return [Praxo.Core.Config04.McpServerPlan04]::new($bound, $null)
        }
    $result = Import-PraxoConfigAssembly -Json $documentJson -Bindings $bindings `
        -InstalledContract $installedContract
    $decision = if ($result.Succeeded) {
        'accepted'
    } else {
        switch ([string]$result.Diagnostics[0].Code) {
            'CONFIG_CONTRACT_UNSUPPORTED' { 'contract-denied' }
            'CONFIG_CAPABILITY_UNSUPPORTED' { 'capability-denied' }
            'CONFIG_BINDING_UNRESOLVED' { 'binding-denied' }
            'CONFIG_SCHEMA_INVALID' { 'schema-denied' }
            default { "unexpected:$($result.Diagnostics[0].Code)" }
        }
    }
    Assert-Spec04True ($decision -eq [string]$case.expect.decision) `
        "$($case.id): decision $decision != $($case.expect.decision)"
    $skippedActual = @($result.SkippedMcpServers | ForEach-Object { [string]$_ })
    $skippedExpected = @($case.expect.skipped | ForEach-Object { [string]$_ })
    Assert-Spec04True (($skippedActual -join ',') -eq ($skippedExpected -join ',')) `
        "$($case.id): skipped [$($skippedActual -join ',')] != [$($skippedExpected -join ',')]"
    Assert-Spec04True ($model.Calls -eq 0) "$($case.id): model called before run"
    if ($decision -eq 'accepted') {
        Assert-Spec04True ($null -ne $result.Agent) "$($case.id): accepted without Agent"
        $run = Invoke-PraxoAgent -Agent $result.Agent `
            -Session (New-PraxoSession -Id ([string]$case.id)) -Prompt 'run'
        Assert-Spec04True ($run.Output -eq 'configured' -and $model.Calls -eq 1) "$($case.id): native run"
        Assert-Spec04True (@(Close-PraxoConfigAssembly -Assembly $result).Count -eq 0) "$($case.id): release"
    } else {
        Assert-Spec04True ($null -eq $result.Agent) "$($case.id): rejected candidate produced Agent"
    }
    $scenarioPassed++
}
Assert-Spec04True ($scenarioPassed -eq 8) "scenarios passed $scenarioPassed"
Write-Output 'spec04 configuration scenarios passed (8 cases)'

$minimalBindings = New-PraxoConfigBindings -DefaultModel ([Spec04CountingModel]::new('done')) `
    -PolicyHook ([Spec04AllowPolicy]::new()) -Capabilities @('final-tool-reauthorization')
$legacyBytes = [IO.File]::ReadAllBytes((Join-Path (Get-Spec04FixturePath 'portable-config') 'example.catalog-read.json'))
$upgradedBytes = [Spec04TestSupport]::To04Bytes($legacyBytes)
$legacyOnNew = Import-PraxoConfigAssembly -Bytes $legacyBytes -Bindings $minimalBindings
Assert-Spec04True (-not $legacyOnNew.Succeeded) '0.4.0 loader accepted legacy 0.3.0 document'
Assert-Spec04Diagnostic -Diagnostics $legacyOnNew.Diagnostics -Stage 'semantics' `
    -Code 'CONFIG_CONTRACT_UNSUPPORTED' -Context 'new loader legacy rejection'
$legacyRejected = $false
try {
    $null = [Praxo.PowerShell.PortableConfigBridge]::Load(
        $upgradedBytes, $null, $null, $null, $null, $null, $null, $false, $null)
} catch {
    $base = Get-Spec04BaseError $_
    if ($base -is [Praxo.PowerShell.PortableBridgeException]) {
        $codes = @($base.Diagnostics | ForEach-Object { $_.Code })
        $legacyRejected = $codes -contains 'CONFIG_CONTRACT_UNSUPPORTED'
    }
}
Assert-Spec04True $legacyRejected 'legacy 0.3.0 loader accepted 0.4.0 document'

$duplicate = @(Test-PraxoConfigDocument -Json '{"a":{"x":1,"x":2}}')
Assert-Spec04Diagnostic -Diagnostics $duplicate -Stage 'parse' -Code 'CONFIG_JSON_DUPLICATE_KEY' -Context 'nested duplicate'
$escapedDuplicate = @(Test-PraxoConfigDocument -Json '{"a":1,"\u0061":2}')
Assert-Spec04Diagnostic -Diagnostics $escapedDuplicate -Stage 'parse' -Code 'CONFIG_JSON_DUPLICATE_KEY' -Context 'escaped duplicate'
$trailing = @(Test-PraxoConfigDocument -Json '{} {"x":')
Assert-Spec04Diagnostic -Diagnostics $trailing -Stage 'parse' -Code 'CONFIG_JSON_TRAILING' -Context 'trailing'
$nonFinite = @(Test-PraxoConfigDocument -Json '{"extensions":[{"id":"x","config":{"v":1e999}}]}')
Assert-Spec04Diagnostic -Diagnostics $nonFinite -Stage 'parse' -Code 'CONFIG_JSON_INVALID' -Context 'nested non-finite'
$invalidUtf8 = @(Test-PraxoConfigDocument -Bytes ([byte[]]@(0xff, 0xfe)))
Assert-Spec04Diagnostic -Diagnostics $invalidUtf8 -Stage 'parse' -Code 'CONFIG_JSON_INVALID_UTF8' -Context 'invalid utf8'
$tooLarge = @(Test-PraxoConfigDocument -Json ((' ' * 1048577)))
Assert-Spec04Diagnostic -Diagnostics $tooLarge -Stage 'parse' -Code 'CONFIG_JSON_TOO_LARGE' -Context 'oversize input'
Write-Output 'spec04 config strict parser and legacy boundary passed'

& (Join-Path $PSScriptRoot 'spec04_config_lifecycle.ps1')
