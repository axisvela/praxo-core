. (Join-Path $PSScriptRoot 'Spec04Common.ps1')
Initialize-Spec04Fixtures
Assert-Spec04IsolatedOrigin

$python = (Get-Command python -ErrorAction SilentlyContinue).Source
Assert-Spec04True (-not [string]::IsNullOrWhiteSpace($python)) 'python runtime for fake MCP servers'

function Wait-ProcessGone {
    param([int]$ProcessId, [int]$TimeoutMilliseconds = 3000)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMilliseconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if ($null -eq $process) { return $true }
        Start-Sleep -Milliseconds 50
    }
    return $false
}

$stdioScript = Get-Spec04FixturePath 'portable-config/fixtures/fake_mcp_server.py'
$stdioLog = [IO.Path]::GetTempFileName()
$stdioClient = $null
try {
    $serverOptions = New-PraxoMcpServerOptions -Command $python `
        -Arguments @($stdioScript, '--mode', 'contract') `
        -Environment @{
            PRAXO_FAKE_MCP_LOG = $stdioLog
            PYTHONDONTWRITEBYTECODE = '1'
        }
    $transport = New-PraxoMcpStdioTransport -Options $serverOptions
    $stdioClient = Connect-PraxoMcp -Transport $transport -TimeoutSeconds 10 -ProtocolVersion '2025-03-26'
    $stdioProcessId = $stdioClient.ProcessId
    Assert-Spec04True ($null -ne $stdioProcessId) 'stdio process id'
    $tools = @(Get-PraxoMcpTools -Client $stdioClient | ForEach-Object { [string]$_.Name })
    foreach ($expectedTool in @('echo', 'add', 'fail', 'multi')) {
        Assert-Spec04True ($tools -contains $expectedTool) "stdio tool $expectedTool"
    }
    $echo = @(Invoke-PraxoMcpTool -Client $stdioClient -Name 'echo' -Arguments @{ text = 'hello' })
    Assert-Spec04True (@($echo | Where-Object { [string]$_ -eq 'hello' }).Count -ge 1) "stdio echo $($echo -join ',')"
    $sum = @(Invoke-PraxoMcpTool -Client $stdioClient -Name 'add' -Arguments @{ a = 1; b = 2 })
    Assert-Spec04True (@($sum | Where-Object { $_.Key -eq 'sum' -and $_.Value.ToString() -eq '3' }).Count -ge 1) `
        'stdio add structured content'
    $failCode = ''
    try {
        $null = Invoke-PraxoMcpTool -Client $stdioClient -Name 'fail'
    } catch {
        $base = Get-Spec04BaseError $_
        if ($base -is [Praxo.Core.PraxoException]) { $failCode = $base.Code } else { throw }
    }
    Assert-Spec04True ($failCode -eq 'MCP_TOOL_ERROR') "stdio tool error code $failCode"
    Close-PraxoMcp -Client $stdioClient
    $stdioClient = $null
    Assert-Spec04True (Wait-ProcessGone -ProcessId ([int]$stdioProcessId)) 'stdio server process reaped'
    $logText = Get-Content -LiteralPath $stdioLog -Raw
    Assert-Spec04True ($logText -match '"method":"initialize"') 'stdio initialize frame'
    Assert-Spec04True ($logText -match '"method":"tools/list"') 'stdio tools/list frame'
    Assert-Spec04True ($logText -match '"method":"tools/call"') 'stdio tools/call frame'
} finally {
    if ($null -ne $stdioClient) {
        Close-PraxoMcp -Client $stdioClient
    }
    Remove-Item -LiteralPath $stdioLog -Force -ErrorAction SilentlyContinue
}
Write-Output 'spec04 MCP stdio framing, allow/deny and reaping passed'

$httpScript = Get-Spec04FixturePath 'portable-config/fixtures/fake_mcp_http_server.py'
$httpLog = [IO.Path]::GetTempFileName()
$httpServer = $null
$httpClient = $null
try {
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $python
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $startInfo.ArgumentList.Add($httpScript)
    $startInfo.ArgumentList.Add('--port')
    $startInfo.ArgumentList.Add('0')
    $startInfo.ArgumentList.Add('--exit-on-delete')
    $startInfo.Environment['PRAXO_FAKE_MCP_LOG'] = $httpLog
    $startInfo.Environment['PYTHONDONTWRITEBYTECODE'] = '1'
    $httpServer = [System.Diagnostics.Process]::Start($startInfo)
    $stderrTask = $httpServer.StandardError.ReadToEndAsync()
    $ready = $httpServer.StandardOutput.ReadLine()
    $url = ($ready | ConvertFrom-Json).url
    Assert-Spec04True ($url -match '^http://127\.0\.0\.1:\d+/mcp$') "loopback URL $url"
    $transport = New-PraxoMcpHttpTransport -Endpoint $url -ProtocolVersion '2025-03-26'
    $httpClient = Connect-PraxoMcp -Transport $transport -TimeoutSeconds 10 -ProtocolVersion '2025-03-26'
    $tools = @(Get-PraxoMcpTools -Client $httpClient | ForEach-Object { [string]$_.Name })
    foreach ($expectedTool in @('echo', 'add', 'fail', 'multi')) {
        Assert-Spec04True ($tools -contains $expectedTool) "http tool $expectedTool"
    }
    $echo = @(Invoke-PraxoMcpTool -Client $httpClient -Name 'echo' -Arguments @{ text = 'hello' })
    Assert-Spec04True (@($echo | Where-Object { [string]$_ -eq 'hello' }).Count -ge 1) "http echo $($echo -join ',')"
    $failCode = ''
    try {
        $null = Invoke-PraxoMcpTool -Client $httpClient -Name 'fail'
    } catch {
        $base = Get-Spec04BaseError $_
        if ($base -is [Praxo.Core.PraxoException]) { $failCode = $base.Code } else { throw }
    }
    Assert-Spec04True ($failCode -eq 'MCP_TOOL_ERROR') "http tool error code $failCode"
    Close-PraxoMcp -Client $httpClient
    $httpClient = $null
    Assert-Spec04True ($httpServer.WaitForExit(3000)) 'http server exited after DELETE'
    $null = $stderrTask.GetAwaiter().GetResult()
    $logText = Get-Content -LiteralPath $httpLog -Raw
    Assert-Spec04True ($logText -match '"method":"initialize"') 'http initialize frame'
    Assert-Spec04True ($logText -match '"method":"tools/list"') 'http tools/list frame'
    Assert-Spec04True ($logText -match '"method":"tools/call"') 'http tools/call frame'
    Assert-Spec04True ($logText -match '"method":"DELETE"') 'http session DELETE cleanup'
} finally {
    if ($null -ne $httpClient) {
        Close-PraxoMcp -Client $httpClient
    }
    if ($null -ne $httpServer -and -not $httpServer.HasExited) {
        $httpServer.Kill($true)
        $null = $httpServer.WaitForExit(2000)
    }
    if ($null -ne $httpServer) {
        $httpServer.Dispose()
    }
    Remove-Item -LiteralPath $httpLog -Force -ErrorAction SilentlyContinue
}
Write-Output 'spec04 MCP loopback HTTP framing, allow/deny and DELETE cleanup passed'
Write-Output 'PowerShell spec04 MCP transport tests passed'
