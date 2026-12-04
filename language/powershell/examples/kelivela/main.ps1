$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../../praxo-core-ps/praxo-core-ps.psd1') -Force

$files = @{}
$state = @{ Closed = $false }
$transport = {
    param($method, $url, $headers, $body)
    $send = {
        param($status, $payload)
        [pscustomobject]@{
            StatusCode = $status
            Content = if ($null -eq $payload) {
                ''
            } else {
                ConvertTo-Json -InputObject $payload -Depth 20 -Compress
            }
        }
    }
    $uri = [uri]$url
    $path = $uri.AbsolutePath
    $query = $uri.Query.TrimStart('?')
    $target = ''
    foreach ($part in ($query -split '&')) {
        if ($part -like 'path=*') {
            $target = [uri]::UnescapeDataString($part.Substring(5))
        }
    }
    if ($method -eq 'POST' -and $path -eq '/sandbox/v1/sandboxes') {
        return (& $send 201 @{ id = 'sbx-demo'; state = 'creating' })
    }
    if ($method -eq 'GET' -and $path -eq '/sandbox/v1/sandboxes/sbx-demo') {
        return (& $send 200 @{ id = 'sbx-demo'; state = $(if ($state.Closed) { 'closed' } else { 'ready' }) })
    }
    if ($method -eq 'PUT' -and $path -like '*/files') {
        $payload = ConvertFrom-Json -InputObject $body
        $files[$target] = [Convert]::FromBase64String([string]$payload.contentBase64)
        return (& $send 200 @{ path = $target; name = $target; size = $files[$target].Length })
    }
    if ($method -eq 'GET' -and $path -like '*/files') {
        $bytes = if ($files.ContainsKey($target)) { $files[$target] } else { [byte[]]@() }
        return (& $send 200 @{
            path = $target
            name = $target
            contentBase64 = [Convert]::ToBase64String($bytes)
        })
    }
    if ($method -eq 'GET' -and $path -like '*/entries') {
        $entries = @()
        foreach ($name in $files.Keys) { $entries += @{ path = $name; name = $name } }
        return (& $send 200 @{ entries = $entries })
    }
    if ($method -eq 'POST' -and $path -like '*/operations') {
        return (& $send 202 @{ id = 'op-demo'; state = 'queued' })
    }
    if ($method -eq 'GET' -and $path -eq '/sandbox/v1/operations/op-demo') {
        return (& $send 200 @{ id = 'op-demo'; state = 'succeeded'; exitCode = 0; stdout = "ok`n"; stderr = '' })
    }
    if ($method -eq 'POST' -and $path -like '*/close') {
        $state.Closed = $true
        return (& $send 200 @{ id = 'sbx-demo'; state = 'closed' })
    }
    return (& $send 404 @{ error = @{ code = 'NOT_FOUND' } })
}.GetNewClosure()

$config = New-PraxoKelivelaConfig -Endpoint 'http://127.0.0.1:18080' -Token 'demo-token' `
    -TemplateId 'powershell' -TemplateVersion '7.4' -Transport $transport `
    -IdempotencyKey { 'demo-key' }
$session = Open-PraxoKelivelaSession -Config $config -IdempotencyKey 'open-demo'
$tools = @(Get-PraxoKelivelaTools -Session $session)
if ($tools.Count -ne 5) { throw 'tool surface' }

$write = $tools | Where-Object { $_.Name -eq 'fs.write' } | Select-Object -First 1
$read = $tools | Where-Object { $_.Name -eq 'fs.read' } | Select-Object -First 1
$execute = $tools | Where-Object { $_.Name -eq 'fs.execute' } | Select-Object -First 1

$null = $write.Invoke((ConvertFrom-PraxoJson '{"path":"notes.txt","content":"hello from KELIVELA"}')).AsObject()
$content = $read.Invoke((ConvertFrom-PraxoJson '{"path":"notes.txt"}')).AsObject()['content'].ToString()
if ($content -ne 'hello from KELIVELA') { throw 'read' }
$stdout = $execute.Invoke((ConvertFrom-PraxoJson '{"command":["sh","-c","printf ok"]}')).AsObject()['stdout'].ToString()
if ($stdout -ne "ok`n") { throw 'execute' }
$null = Close-PraxoKelivelaSession -Session $session
Write-Output 'kelivela example: ok'
