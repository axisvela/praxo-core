$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../praxo-core-ps/praxo-core-ps.psd1') -Force

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "assertion failed: $Message" }
}

$state = @{
    Requests = [System.Collections.Generic.List[object]]::new()
    Files = @{}
    Closed = $false
}
$transport = {
    param($method, $url, $headers, $body)
    $state.Requests.Add([pscustomobject]@{
        Method = $method
        Url = $url
        Headers = $headers
        Body = $body
    })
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
    $filePath = ''
    foreach ($part in ($query -split '&')) {
        if ($part -like 'path=*') {
            $filePath = [uri]::UnescapeDataString($part.Substring(5))
        }
    }
    if ($method -eq 'POST' -and $path -eq '/sandbox/v1/sandboxes') {
        return (& $send 201 @{ id = 'sbx-1'; state = 'creating' })
    }
    if ($method -eq 'GET' -and $path -eq '/sandbox/v1/sandboxes/sbx-1') {
        return (& $send 200 @{ id = 'sbx-1'; state = $(if ($state.Closed) { 'closed' } else { 'ready' }) })
    }
    if ($method -eq 'POST' -and $path -eq '/sandbox/v1/sandboxes/sbx-3/attach') {
        return (& $send 200 @{ id = 'sbx-3'; state = 'ready' })
    }
    if ($method -eq 'PUT' -and $path -like '*/files') {
        $payload = ConvertFrom-Json -InputObject $body
        $state.Files[$filePath] = [Convert]::FromBase64String([string]$payload.contentBase64)
        return (& $send 200 @{ path = $filePath; name = $filePath; version = '1' })
    }
    if ($method -eq 'GET' -and $path -like '*/files') {
        $bytes = if ($state.Files.ContainsKey($filePath)) { $state.Files[$filePath] } else { [byte[]]@() }
        return (& $send 200 @{ path = $filePath; name = $filePath; contentBase64 = [Convert]::ToBase64String($bytes) })
    }
    if ($method -eq 'DELETE' -and $path -like '*/files') {
        $state.Files.Remove($filePath)
        return (& $send 204 $null)
    }
    if ($method -eq 'GET' -and $path -like '*/entries') {
        $entries = @()
        foreach ($name in $state.Files.Keys) {
            $entries += @{ path = $name; name = $name }
        }
        return (& $send 200 @{ entries = $entries })
    }
    if ($method -eq 'POST' -and $path -like '*/operations') {
        return (& $send 201 @{ id = 'op-1'; state = 'queued' })
    }
    if ($method -eq 'GET' -and $path -eq '/sandbox/v1/operations/op-1') {
        return (& $send 200 @{ id = 'op-1'; state = 'succeeded'; exitCode = 0; stdout = 'ok'; stderr = '' })
    }
    if ($method -eq 'POST' -and $path -like '*/close') {
        $state.Closed = $true
        return (& $send 200 @{ id = 'sbx-1'; state = 'closing' })
    }
    return (& $send 404 @{ error = @{ code = 'NOT_FOUND' } })
}.GetNewClosure()

$config = New-PraxoKelivelaConfig -Endpoint 'https://kelivela.test' -Token 'token' `
    -TemplateId 'reference' -TemplateVersion '1' -Transport $transport `
    -IdempotencyKey { 'test-key' }
$session = Open-PraxoKelivelaSession -Config $config -IdempotencyKey 'create-1'
Assert-True ($session.Id -eq 'sbx-1') 'session id'

$tools = @(Get-PraxoKelivelaTools -Session $session)
Assert-True ($tools.Count -eq 5) 'tool count'
$writeTool = $tools | Where-Object { $_.Name -eq 'fs.write' } | Select-Object -First 1
$readTool = $tools | Where-Object { $_.Name -eq 'fs.read' } | Select-Object -First 1
$listTool = $tools | Where-Object { $_.Name -eq 'fs.list' } | Select-Object -First 1
$deleteTool = $tools | Where-Object { $_.Name -eq 'fs.delete' } | Select-Object -First 1
$executeTool = $tools | Where-Object { $_.Name -eq 'fs.execute' } | Select-Object -First 1

$written = $writeTool.Invoke((ConvertFrom-PraxoJson '{"path":"notes.txt","content":"hello"}')).AsObject()
Assert-True ($written['version'].ToString() -eq '1') 'write'
$read = $readTool.Invoke((ConvertFrom-PraxoJson '{"path":"notes.txt"}')).AsObject()
Assert-True ($read['content'].ToString() -eq 'hello') 'read'
$listed = $listTool.Invoke((ConvertFrom-PraxoJson '{}')).AsObject()
Assert-True ($listed['entries'].AsArray().Count -eq 1) 'list'
$executed = $executeTool.Invoke((ConvertFrom-PraxoJson '{"command":["echo","ok"]}')).AsObject()
Assert-True ($executed['stdout'].ToString() -eq 'ok') 'execute'
$deleted = $deleteTool.Invoke((ConvertFrom-PraxoJson '{"path":"notes.txt"}')).AsObject()
Assert-True ($deleted['status'].ToString() -eq 'deleted') 'delete'
Assert-True (-not $state.Files.ContainsKey('notes.txt')) 'delete effect'
$closed = Close-PraxoKelivelaSession -Session $session
Assert-True ($closed.state -eq 'closed') 'close'

$create = $state.Requests | Where-Object {
    $_.Method -eq 'POST' -and $_.Url -match '/sandboxes$'
} | Select-Object -First 1
Assert-True ($create.Headers['Idempotency-Key'] -eq 'create-1') 'create key'
Assert-True ($create.Headers['Authorization'] -eq 'Bearer token') 'authorization'
$payload = ConvertFrom-Json -InputObject $create.Body
Assert-True ($payload.templateId -eq 'reference') 'template'
Assert-True (@($payload.capabilities).Count -eq 3) 'capabilities'
Assert-True ($payload.requirements.network -eq 'deny') 'network'

$submit = $state.Requests | Where-Object {
    $_.Method -eq 'POST' -and $_.Url -match '/operations$'
} | Select-Object -First 1
Assert-True (-not [string]::IsNullOrWhiteSpace($submit.Headers['Idempotency-Key'])) 'operation key'
$closeRequest = $state.Requests | Where-Object {
    $_.Method -eq 'POST' -and $_.Url -match '/close$'
} | Select-Object -First 1
Assert-True (-not [string]::IsNullOrWhiteSpace($closeRequest.Headers['Idempotency-Key'])) 'close key'

$attached = Connect-PraxoKelivelaSession -Config $config -SandboxId 'sbx-3'
Assert-True ($attached.Id -eq 'sbx-3') 'attach'

$denied = New-PraxoKelivelaConfig -Endpoint 'https://kelivela.test' -Token 'token' `
    -TemplateId 'reference' -TemplateVersion '1' -Transport {
        param($method, $url, $headers, $body)
        [pscustomobject]@{
            StatusCode = 403
            Content = '{"error":{"code":"PERMISSION_DENIED","message":"denied"}}'
        }
    }
$deniedThrown = $false
try {
    Open-PraxoKelivelaSession -Config $denied -IdempotencyKey 'key' | Out-Null
} catch {
    $deniedThrown = $_.Exception.Data['Code'] -eq 'KELIVELA_PERMISSION_DENIED'
}
Assert-True $deniedThrown 'denied error code'

$invalid = New-PraxoKelivelaConfig -Endpoint 'http://example.com' -Token 'token' `
    -TemplateId 'reference' -TemplateVersion '1' -Transport {
        param($method, $url, $headers, $body)
        throw 'kelivela invalid transport called'
    }
$invalidThrown = $false
try {
    Open-PraxoKelivelaSession -Config $invalid -IdempotencyKey 'key' | Out-Null
} catch {
    $invalidThrown = $_.Exception.Data['Code'] -eq 'KELIVELA_INVALID_CONFIG'
}
Assert-True $invalidThrown 'invalid config'

$detachState = @{ Count = 0 }
$detachTransport = {
    param($method, $url, $headers, $body)
    $detachState.Count += 1
    if ($method -eq 'POST' -and $url -match '/sandboxes$') {
        [pscustomobject]@{ StatusCode = 201; Content = '{"id":"sbx-4","state":"ready"}' }
    } else {
        [pscustomobject]@{ StatusCode = 200; Content = '{"id":"sbx-4","state":"ready"}' }
    }
}.GetNewClosure()
$detach = New-PraxoKelivelaConfig -Endpoint 'https://kelivela.test' -Token 'token' `
    -TemplateId 'reference' -TemplateVersion '1' -Cleanup 'detach' -Transport $detachTransport
$detachSession = Open-PraxoKelivelaSession -Config $detach -IdempotencyKey 'create-2'
$before = $detachState.Count
Close-PraxoKelivelaSession -Session $detachSession | Out-Null
Assert-True ($detachState.Count -eq $before) 'detach does not close'

Write-Output 'PowerShell KELIVELA adapter tests passed'
