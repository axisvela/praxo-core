$ErrorActionPreference = 'Stop'

function Assert-PortableTrue {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

$repo = Resolve-Path (Join-Path $PSScriptRoot '../../..')
$proposal = Join-Path $repo 'spec/proposals/portable-config'
$project = Join-Path $repo 'language/powershell/Praxo.PowerShell/Praxo.PowerShell.csproj'
$output = Join-Path $repo 'language/powershell/Praxo.PowerShell/bin/Debug/net8.0'

$dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue).Source
if (-not $dotnet) { $dotnet = 'C:\Program Files\dotnet\dotnet.exe' }
& $dotnet build $project -c Debug --nologo -v quiet | Out-Null
$coreLoaded = [AppDomain]::CurrentDomain.GetAssemblies() |
    Where-Object { $_.GetName().Name -eq 'Praxo.Core' }
if (-not $coreLoaded) {
    Add-Type -Path (Join-Path $output 'Praxo.Core.dll')
}
Add-Type -Path (Join-Path $output 'Praxo.PowerShell.dll')

foreach ($manifestName in @('manifest.json', 'mcp-manifest.json')) {
    $manifest = Get-Content (Join-Path $proposal "fixtures/$manifestName") -Raw | ConvertFrom-Json
    foreach ($case in $manifest.cases) {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $proposal $case.file))
        $allow = [bool]$case.hostAllowNoPolicy
        $diagnostics = [Praxo.PowerShell.PortableConfigBridge]::Validate($bytes, $allow)
        $valid = ($diagnostics.Count -eq 0)
        Assert-PortableTrue ($valid -eq [bool]$case.valid) "manifest $($case.file)"
        $codes = @($diagnostics | ForEach-Object { $_.Code })
        foreach ($expected in @($case.expect)) {
            if ($null -eq $expected) { continue }
            Assert-PortableTrue ($codes -contains $expected.code) "manifest $($case.file) missing $($expected.code)"
        }
    }
}

$script:portableStep = 0
$model = [Func[string,string,Func[Praxo.Core.Request,Praxo.Core.Response]]]{
    param($adapter, $name)
    return [Func[Praxo.Core.Request,Praxo.Core.Response]]{
        param($request)
        $script:portableStep++
        if ($script:portableStep -eq 1) {
            $calls = [System.Collections.Generic.List[Praxo.Core.ToolCall]]::new()
            $calls.Add([Praxo.Core.ToolCall]@{
                Id = 'c1'
                Name = 'catalog.lookup'
                Arguments = [System.Text.Json.Nodes.JsonObject]::new()
            })
            return [Praxo.Core.Response]@{ Message = [Praxo.Core.Message]::Assistant('', $calls) }
        }
        return [Praxo.Core.Response]@{ Message = [Praxo.Core.Message]::Assistant('done') }
    }
}

$script:portableCalls = 0
$tool = [Func[string,string,Func[System.Text.Json.Nodes.JsonObject,System.Text.Json.Nodes.JsonNode]]]{
    param($name, $binding)
    return [Func[System.Text.Json.Nodes.JsonObject,System.Text.Json.Nodes.JsonNode]]{
        param($arguments)
        $script:portableCalls++
        return $arguments
    }
}

$allow = [Func[string,Func[Praxo.Core.Action,Praxo.Core.Decision]]]{
    param($binding)
    return [Func[Praxo.Core.Action,Praxo.Core.Decision]]{
        param($action)
        return [Praxo.Core.Decision]::Allow('ok')
    }
}
$deny = [Func[string,Func[Praxo.Core.Action,Praxo.Core.Decision]]]{
    param($binding)
    return [Func[Praxo.Core.Action,Praxo.Core.Decision]]{
        param($action)
        if ($action.Kind -eq 'tool.invoke') {
            return [Praxo.Core.Decision]::Deny('denied')
        }
        return [Praxo.Core.Decision]::Allow('ok')
    }
}
$supportsCapability = [Func[string,bool]]{ param($id) return $id -eq 'final-tool-reauthorization' }
$supportsNone = [Func[string,bool]]{ param($id) return $false }
$extension = [Action[string,System.Text.Json.Nodes.JsonObject]]{ param($id, $config) }

$bytes = [IO.File]::ReadAllBytes((Join-Path $proposal 'example.catalog-read.json'))
$loaded = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $bytes, $model, $tool, $allow, $supportsCapability, $supportsNone, $extension, $false, $null)
$run = $loaded.Agent.Run([Praxo.Core.Session]::new('s'), 'go')
Assert-PortableTrue ($run.Output -eq 'done') 'tool loop output'
Assert-PortableTrue ($script:portableCalls -eq 1) 'tool loop calls'

$script:portableDeniedCalls = 0
$script:portableDeniedStep = 0
$deniedModel = [Func[string,string,Func[Praxo.Core.Request,Praxo.Core.Response]]]{
    param($adapter, $name)
    return [Func[Praxo.Core.Request,Praxo.Core.Response]]{
        param($request)
        $script:portableDeniedStep++
        if ($script:portableDeniedStep -eq 1) {
            $calls = [System.Collections.Generic.List[Praxo.Core.ToolCall]]::new()
            $calls.Add([Praxo.Core.ToolCall]@{
                Id = 'c1'
                Name = 'catalog.lookup'
                Arguments = [System.Text.Json.Nodes.JsonObject]::new()
            })
            return [Praxo.Core.Response]@{ Message = [Praxo.Core.Message]::Assistant('', $calls) }
        }
        return [Praxo.Core.Response]@{ Message = [Praxo.Core.Message]::Assistant('done') }
    }
}
$deniedTool = [Func[string,string,Func[System.Text.Json.Nodes.JsonObject,System.Text.Json.Nodes.JsonNode]]]{
    param($name, $binding)
    return [Func[System.Text.Json.Nodes.JsonObject,System.Text.Json.Nodes.JsonNode]]{
        param($arguments)
        $script:portableDeniedCalls++
        return $arguments
    }
}
$denied = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $bytes, $deniedModel, $deniedTool, $deny, $supportsCapability, $supportsNone, $extension, $false, $null)
$deniedCode = $null
$deniedDetail = $null
try {
    $null = $denied.Agent.Run([Praxo.Core.Session]::new('s'), 'go')
} catch {
    $deniedCode = $_.Exception.Code
    if ($null -eq $deniedCode -and $_.Exception.InnerException) {
        $deniedCode = $_.Exception.InnerException.Code
    }
    $inner = $_.Exception.InnerException
    $deniedDetail = "$($_.Exception.GetType().FullName) code=$deniedCode inner=$($inner.GetType().FullName) innerCode=$($inner.Code) message=$($_.Exception.Message)"
}
Assert-PortableTrue ($deniedCode -eq 'AGENT_POLICY_DENIED') "policy denial: $deniedDetail"
Assert-PortableTrue ($script:portableDeniedCalls -eq 0) 'policy denial effects'

$extensionData = [IO.File]::ReadAllBytes((Join-Path $proposal 'valid/with-extensions.json'))
$missing = $null
try {
    $null = [Praxo.PowerShell.PortableConfigBridge]::Load(
        $extensionData, $model, $tool, $allow, $supportsNone, $supportsNone, $extension, $false, $null)
} catch {
    $missing = $_.Exception
    if ($missing.InnerException) { $missing = $missing.InnerException }
}
Assert-PortableTrue ($missing -is [Praxo.PowerShell.PortableBridgeException]) 'required extension error type'
Assert-PortableTrue (($missing.Diagnostics | ForEach-Object { $_.Code }) -contains 'CONFIG_EXTENSION_UNSUPPORTED') 'required extension code'

$supportsOptional = [Func[string,bool]]{ param($id) return $id -eq 'middleware.pii-redaction.v1' }
$optional = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $extensionData, $model, $tool, $allow, $supportsNone, $supportsOptional, $extension, $false, $null)
Assert-PortableTrue ($optional.Extensions.Count -eq 1) 'optional extension resolved'
Assert-PortableTrue ($optional.Extensions[0] -eq 'middleware.pii-redaction.v1') 'optional extension id'
Assert-PortableTrue ($optional.SkippedExtensions.Count -eq 1) 'optional extension skipped'
Assert-PortableTrue ($optional.SkippedExtensions[0] -eq 'memory.vector.v1') 'optional extension skipped id'

$supportsResolved = [Func[string,bool]]{
    param($id)
    return $id -eq 'middleware.pii-redaction.v1' -or $id -eq 'memory.vector.v1'
}
$resolved = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $extensionData, $model, $tool, $allow, $supportsNone, $supportsResolved, $extension, $false, $null)
Assert-PortableTrue ($resolved.SkippedExtensions.Count -eq 0) 'resolved skips none'
Assert-PortableTrue ($resolved.Extensions -contains 'memory.vector.v1') 'resolved extension present'

$mcpData = [IO.File]::ReadAllBytes((Join-Path $proposal 'valid/with-mcp-servers.json'))
$mcpMissing = $null
try {
    $null = [Praxo.PowerShell.PortableConfigBridge]::Load(
        $mcpData, $model, $tool, $allow, $supportsCapability, $supportsNone, $extension,
        $null, $false, $null)
} catch {
    $mcpMissing = $_.Exception
    if ($mcpMissing.InnerException) { $mcpMissing = $mcpMissing.InnerException }
}
Assert-PortableTrue ($mcpMissing -is [Praxo.PowerShell.PortableBridgeException]) 'required MCP error type'
Assert-PortableTrue (($mcpMissing.Diagnostics | ForEach-Object { $_.Code }) -contains 'CONFIG_BINDING_UNRESOLVED') 'required MCP code'
Assert-PortableTrue (($mcpMissing.Diagnostics | ForEach-Object { $_.Stage }) -contains 'binding') 'required MCP stage'

$mcpResolver = [Func[string,string,Praxo.PowerShell.MCPServerBindingView]]{
    param($id, $binding)
    if ($id -eq 'calendar.calendar-read.v1' -and $binding -eq 'calendar.remote.v1') {
        return [Praxo.PowerShell.MCPServerBindingView]::new(
            $id, $binding, [string[]]@('tools.list', 'tools.call'))
    }
    return $null
}
$mcpLoaded = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $mcpData, $model, $tool, $allow, $supportsCapability, $supportsNone, $extension,
    $mcpResolver, $false, $null)
Assert-PortableTrue ($mcpLoaded.McpServers.Count -eq 1) 'MCP binding resolved'
Assert-PortableTrue ($mcpLoaded.McpServers[0] -eq 'calendar.calendar-read.v1') 'MCP binding id'
Assert-PortableTrue ($mcpLoaded.SkippedMcpServers.Count -eq 0) 'MCP skips none'

$mcpText = [Text.Encoding]::UTF8.GetString($mcpData).Replace('"required": true', '"required": false')
$optionalMcpData = [Text.Encoding]::UTF8.GetBytes($mcpText)
$optionalMcp = [Praxo.PowerShell.PortableConfigBridge]::Load(
    $optionalMcpData, $model, $tool, $allow, $supportsCapability, $supportsNone, $extension,
    $null, $false, $null)
Assert-PortableTrue ($optionalMcp.McpServers.Count -eq 0) 'optional MCP skipped'
Assert-PortableTrue ($optionalMcp.SkippedMcpServers.Count -eq 1) 'optional MCP reported'
Assert-PortableTrue ($optionalMcp.SkippedMcpServers[0] -eq 'calendar.calendar-read.v1') 'optional MCP id'

Write-Output 'PowerShell portable config tests passed'
