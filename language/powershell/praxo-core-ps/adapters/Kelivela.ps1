function Get-PraxoKelivelaValue {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    return $property.Value
}

function Get-PraxoKelivelaErrorCode {
    param([string]$Code)
    if ([string]::IsNullOrWhiteSpace($Code)) { return 'KELIVELA_HTTP' }
    switch ($Code) {
        'NOT_FOUND' { return 'KELIVELA_NOT_FOUND' }
        'PERMISSION_DENIED' { return 'KELIVELA_PERMISSION_DENIED' }
        'DEADLINE_EXCEEDED' { return 'KELIVELA_DEADLINE_EXCEEDED' }
        'CONFLICT' { return 'KELIVELA_CONFLICT' }
        'UNAUTHENTICATED' { return 'KELIVELA_UNAUTHENTICATED' }
        'INVALID_ARGUMENT' { return 'KELIVELA_INVALID_ARGUMENT' }
        default { return 'KELIVELA_ERROR' }
    }
}

function Throw-PraxoKelivelaError {
    param([string]$Code, [string]$Message)
    $exception = [System.Exception]::new($Message)
    $exception.Data['Code'] = $Code
    throw $exception
}

function Assert-PraxoKelivelaConfig {
    param($Config)
    $uri = [uri]$null
    if (-not [uri]::TryCreate([string]$Config.Endpoint, [UriKind]::Absolute, [ref]$uri)) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: endpoint is invalid'
    }
    if ($uri.Scheme -eq 'http') {
        $loopback = $uri.Host -eq 'localhost' -or $uri.Host -eq '::1' -or
            $uri.Host -eq '[::1]' -or $uri.Host -match '^127\.'
        if (-not $loopback) {
            Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: plain http is limited to loopback'
        }
    } elseif ($uri.Scheme -ne 'https') {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: endpoint must use https or loopback http'
    }
    if ($uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: endpoint must not contain credentials, query, or fragment'
    }
    if ([string]::IsNullOrWhiteSpace([string]$Config.Token)) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: token is required'
    }
    if ([string]::IsNullOrWhiteSpace([string]$Config.TemplateId) -or
        [string]::IsNullOrWhiteSpace([string]$Config.TemplateVersion)) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: template id and version are required'
    }
    if ([int]$Config.TtlSeconds -le 0 -or [int]$Config.TtlSeconds -gt 86400) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: ttl must be within (0, 86400]'
    }
    if ($Config.Cleanup -notin @('destroy', 'detach')) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: cleanup must be destroy or detach'
    }
    if (@($Config.Capabilities).Count -eq 0) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_CONFIG' 'kelivela: at least one capability is required'
    }
}

function Invoke-PraxoKelivelaRequest {
    param(
        $Config,
        [string]$Method,
        [string]$Path,
        $Body = $null,
        [string]$IdempotencyKey = ''
    )
    $url = $Config.Endpoint.TrimEnd('/') + '/sandbox/v1' + $Path
    $headers = @{ Authorization = "Bearer $($Config.Token)" }
    if (-not [string]::IsNullOrWhiteSpace($IdempotencyKey)) {
        $headers['Idempotency-Key'] = $IdempotencyKey
    }
    $payload = $null
    if ($null -ne $Body) {
        $payload = ConvertTo-Json -InputObject $Body -Depth 20 -Compress
    }
    if ($null -ne $Config.Transport) {
        $response = & $Config.Transport $Method $url $headers $payload
        $status = [int](Get-PraxoKelivelaValue -Object $response -Name 'StatusCode' -Default 0)
        $content = [string](Get-PraxoKelivelaValue -Object $response -Name 'Content' -Default '')
        $value = if ([string]::IsNullOrWhiteSpace($content)) {
            $null
        } else {
            ConvertFrom-Json -InputObject $content -Depth 20
        }
    } else {
        $handler = [System.Net.Http.SocketsHttpHandler]::new()
        $handler.AllowAutoRedirect = $false
        $client = [System.Net.Http.HttpClient]::new($handler)
        $client.Timeout = [TimeSpan]::FromSeconds([double]$Config.TimeoutSeconds)
        $request = [System.Net.Http.HttpRequestMessage]::new(
            [System.Net.Http.HttpMethod]::new($Method), $url)
        try {
            foreach ($name in $headers.Keys) {
                [void]$request.Headers.TryAddWithoutValidation($name, [string]$headers[$name])
            }
            if ($null -ne $Body) {
                $request.Content = [System.Net.Http.StringContent]::new(
                    $payload, [System.Text.Encoding]::UTF8, 'application/json')
            }
            $response = $client.Send(
                $request, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
            try {
                $status = [int]$response.StatusCode
                $limit = if ($status -ge 200 -and $status -lt 300) {
                    16 * 1024 * 1024
                } else {
                    64 * 1024
                }
                $stream = $response.Content.ReadAsStream()
                try {
                    $memory = [System.IO.MemoryStream]::new()
                    try {
                        $buffer = [byte[]]::new(8192)
                        $total = 0
                        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                            $total += $read
                            if ($total -gt $limit) {
                                Throw-PraxoKelivelaError 'KELIVELA_HTTP' `
                                    'kelivela: response exceeds size limit'
                            }
                            $memory.Write($buffer, 0, $read)
                        }
                        $content = [System.Text.Encoding]::UTF8.GetString($memory.ToArray())
                    } finally {
                        $memory.Dispose()
                    }
                } finally {
                    $stream.Dispose()
                }
            } finally {
                $response.Dispose()
            }
        } finally {
            $request.Dispose()
            $client.Dispose()
        }
        $value = if ([string]::IsNullOrWhiteSpace($content)) {
            $null
        } else {
            ConvertFrom-Json -InputObject $content -Depth 20
        }
    }
    if ($status -lt 200 -or $status -ge 300) {
        $errorNode = Get-PraxoKelivelaValue -Object $value -Name 'error'
        $code = [string](Get-PraxoKelivelaValue -Object $errorNode -Name 'code' -Default '')
        $message = [string](Get-PraxoKelivelaValue -Object $errorNode -Name 'message' -Default '')
        $detail = if ([string]::IsNullOrWhiteSpace($code)) {
            "kelivela: HTTP $status"
        } elseif ([string]::IsNullOrWhiteSpace($message)) {
            "kelivela: ${code}: request failed"
        } else {
            "kelivela: ${code}: $message"
        }
        Throw-PraxoKelivelaError (Get-PraxoKelivelaErrorCode $code) $detail
    }
    return $value
}

function Wait-PraxoKelivelaSandbox {
    param($Config, [string]$SandboxId, [double]$TimeoutSeconds = 30, [switch]$Closed)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ($true) {
        $value = Invoke-PraxoKelivelaRequest -Config $Config -Method GET `
            -Path "/sandboxes/$([uri]::EscapeDataString($SandboxId))"
        $state = [string](Get-PraxoKelivelaValue -Object $value -Name 'state' -Default '')
        $states = if ($Closed) {
            @('closed', 'failed', 'cleanup_unknown')
        } else {
            @('ready', 'closed', 'failed', 'cleanup_unknown')
        }
        if ($states -contains $state) { return $value }
        if ([DateTime]::UtcNow -ge $deadline) {
            Throw-PraxoKelivelaError 'KELIVELA_TIMEOUT' 'kelivela: timed out waiting for sandbox'
        }
        Start-Sleep -Milliseconds 50
    }
}

function Wait-PraxoKelivelaOperation {
    param($Config, [string]$OperationId, [double]$TimeoutSeconds = 30)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ($true) {
        $value = Invoke-PraxoKelivelaRequest -Config $Config -Method GET `
            -Path "/operations/$([uri]::EscapeDataString($OperationId))"
        $state = [string](Get-PraxoKelivelaValue -Object $value -Name 'state' -Default '')
        if (@('succeeded', 'failed', 'canceled', 'outcome_unknown') -contains $state) {
            return $value
        }
        if ([DateTime]::UtcNow -ge $deadline) {
            Throw-PraxoKelivelaError 'KELIVELA_TIMEOUT' 'kelivela: timed out waiting for operation'
        }
        Start-Sleep -Milliseconds 50
    }
}

function New-PraxoKelivelaConfig {
    param(
        [Parameter(Mandatory = $true)][string]$Endpoint,
        [Parameter(Mandatory = $true)][string]$Token,
        [Parameter(Mandatory = $true)][string]$TemplateId,
        [Parameter(Mandatory = $true)][string]$TemplateVersion,
        [int]$TtlSeconds = 60,
        [string[]]$Capabilities = @('files.read', 'files.write', 'commands.execute'),
        [string]$Network = 'deny',
        [string]$Isolation = 'none',
        [ValidateSet('destroy', 'detach')][string]$Cleanup = 'destroy',
        [scriptblock]$Transport = $null,
        [scriptblock]$IdempotencyKey = $null,
        [int]$TimeoutSeconds = 30
    )
    if ($null -eq $IdempotencyKey) {
        $IdempotencyKey = { [guid]::NewGuid().ToString('N') }
    }
    [pscustomobject]@{
        Endpoint = $Endpoint
        Token = $Token
        TemplateId = $TemplateId
        TemplateVersion = $TemplateVersion
        TtlSeconds = $TtlSeconds
        Capabilities = $Capabilities
        Network = $Network
        Isolation = $Isolation
        Cleanup = $Cleanup
        Transport = $Transport
        IdempotencyKey = $IdempotencyKey
        TimeoutSeconds = $TimeoutSeconds
    }
}

function Open-PraxoKelivelaSession {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$IdempotencyKey
    )
    Assert-PraxoKelivelaConfig -Config $Config
    if ([string]::IsNullOrWhiteSpace($IdempotencyKey)) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_ARGUMENT' 'kelivela: idempotency key is required'
    }
    $created = Invoke-PraxoKelivelaRequest -Config $Config -Method POST `
        -Path '/sandboxes' -IdempotencyKey $IdempotencyKey -Body @{
            templateId = $Config.TemplateId
            templateVersion = $Config.TemplateVersion
            ttlSeconds = [int]$Config.TtlSeconds
            capabilities = @($Config.Capabilities)
            requirements = @{
                network = $Config.Network
                isolation = $Config.Isolation
            }
        }
    $id = [string](Get-PraxoKelivelaValue -Object $created -Name 'id' -Default '')
    if ([string]::IsNullOrWhiteSpace($id)) {
        Throw-PraxoKelivelaError 'KELIVELA_RESPONSE' 'kelivela: create response has no sandbox id'
    }
    $sandbox = Wait-PraxoKelivelaSandbox -Config $Config -SandboxId $id
    $state = [string](Get-PraxoKelivelaValue -Object $sandbox -Name 'state' -Default '')
    if ($state -ne 'ready') {
        Throw-PraxoKelivelaError 'KELIVELA_UNAVAILABLE' "kelivela: sandbox is $state"
    }
    [pscustomobject]@{ Config = $Config; Id = $id; Sandbox = $sandbox }
}

function Connect-PraxoKelivelaSession {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$SandboxId
    )
    Assert-PraxoKelivelaConfig -Config $Config
    if ([string]::IsNullOrWhiteSpace($SandboxId)) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_ARGUMENT' 'kelivela: sandbox id is required'
    }
    $sandbox = Invoke-PraxoKelivelaRequest -Config $Config -Method POST `
        -Path "/sandboxes/$([uri]::EscapeDataString($SandboxId))/attach"
    $id = [string](Get-PraxoKelivelaValue -Object $sandbox -Name 'id' -Default $SandboxId)
    [pscustomobject]@{ Config = $Config; Id = $id; Sandbox = $sandbox }
}

function Get-PraxoKelivelaSessionId {
    param([Parameter(Mandatory = $true)]$Session)
    $Session.Id
}

function Read-PraxoKelivelaFile {
    param([Parameter(Mandatory = $true)]$Session, [Parameter(Mandatory = $true)][string]$Path)
    $value = Invoke-PraxoKelivelaRequest -Config $Session.Config -Method GET `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/files?path=$([uri]::EscapeDataString($Path))"
    $encoded = Get-PraxoKelivelaValue -Object $value -Name 'contentBase64'
    if ($null -eq $encoded) {
        Throw-PraxoKelivelaError 'KELIVELA_RESPONSE' 'kelivela: read response has no content'
    }
    [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$encoded))
}

function Write-PraxoKelivelaFile {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    Invoke-PraxoKelivelaRequest -Config $Session.Config -Method PUT `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/files?path=$([uri]::EscapeDataString($Path))" `
        -Body @{ contentBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Content)) }
}

function Get-PraxoKelivelaEntries {
    param([Parameter(Mandatory = $true)]$Session, [string]$Path = '')
    $value = Invoke-PraxoKelivelaRequest -Config $Session.Config -Method GET `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/entries?path=$([uri]::EscapeDataString($Path))"
    @(Get-PraxoKelivelaValue -Object $value -Name 'entries' -Default @())
}

function Remove-PraxoKelivelaFile {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$Recursive
    )
    $suffix = if ($Recursive) { '&recursive=true' } else { '' }
    Invoke-PraxoKelivelaRequest -Config $Session.Config -Method DELETE `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/files?path=$([uri]::EscapeDataString($Path))$suffix" | Out-Null
}

function Invoke-PraxoKelivelaCommand {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [Parameter(Mandatory = $true)][string[]]$Command,
        [string]$WorkingDirectory = '',
        [int]$TimeoutMs = 30000
    )
    if (@($Command).Count -eq 0) {
        Throw-PraxoKelivelaError 'KELIVELA_INVALID_ARGUMENT' 'kelivela: argv is required'
    }
    $body = @{
        kind = 'command'
        argv = @($Command)
        timeoutMs = $TimeoutMs
    }
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $body['dir'] = $WorkingDirectory
    }
    $key = & $Session.Config.IdempotencyKey
    $operation = Invoke-PraxoKelivelaRequest -Config $Session.Config -Method POST `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/operations" `
        -Body $body -IdempotencyKey ([string]$key)
    $id = [string](Get-PraxoKelivelaValue -Object $operation -Name 'id' -Default '')
    if ([string]::IsNullOrWhiteSpace($id)) {
        Throw-PraxoKelivelaError 'KELIVELA_RESPONSE' 'kelivela: submit response has no operation id'
    }
    $finished = Wait-PraxoKelivelaOperation -Config $Session.Config -OperationId $id `
        -TimeoutSeconds (($TimeoutMs + 5000) / 1000.0)
    $state = [string](Get-PraxoKelivelaValue -Object $finished -Name 'state' -Default '')
    if ($state -ne 'succeeded') {
        $errorNode = Get-PraxoKelivelaValue -Object $finished -Name 'error'
        $code = [string](Get-PraxoKelivelaValue -Object $errorNode -Name 'code' -Default '')
        $suffix = if ([string]::IsNullOrWhiteSpace($code)) { '' } else { " ($code)" }
        Throw-PraxoKelivelaError 'KELIVELA_OPERATION_FAILED' "kelivela: operation ended $state$suffix"
    }
    $finished
}

function Close-PraxoKelivelaSession {
    param([Parameter(Mandatory = $true)]$Session)
    if ($Session.Config.Cleanup -eq 'detach') { return $Session.Sandbox }
    $key = & $Session.Config.IdempotencyKey
    Invoke-PraxoKelivelaRequest -Config $Session.Config -Method POST `
        -Path "/sandboxes/$([uri]::EscapeDataString($Session.Id))/close" `
        -IdempotencyKey ([string]$key) | Out-Null
    Wait-PraxoKelivelaSandbox -Config $Session.Config -SandboxId $Session.Id -Closed
}

function Get-PraxoKelivelaTools {
    param([Parameter(Mandatory = $true)]$Session)
    Import-PraxoCoreAssembly
    $read = New-PraxoFuncTool -Name 'fs.read' `
        -Description 'Read a UTF-8 file from the remote sandbox.' -Invoke {
            param($arguments)
            $path = [string]$arguments['path']
            if ([string]::IsNullOrWhiteSpace($path)) {
                throw 'kelivela: path is required'
            }
            $data = Read-PraxoKelivelaFile -Session $Session -Path $path
            $result = @{
                path = $path
                content = $data
                bytes = [System.Text.Encoding]::UTF8.GetByteCount($data)
            }
            ConvertFrom-PraxoJson (ConvertTo-Json -InputObject $result -Depth 10 -Compress)
        }.GetNewClosure()
    $write = New-PraxoFuncTool -Name 'fs.write' `
        -Description 'Write a UTF-8 file in the remote sandbox.' -Invoke {
            param($arguments)
            $path = [string]$arguments['path']
            $content = [string]$arguments['content']
            if ([string]::IsNullOrWhiteSpace($path)) {
                throw 'kelivela: path is required'
            }
            $entry = Write-PraxoKelivelaFile -Session $Session -Path $path -Content $content
            ConvertFrom-PraxoJson (ConvertTo-Json -InputObject $entry -Depth 20 -Compress)
        }.GetNewClosure()
    $list = New-PraxoFuncTool -Name 'fs.list' `
        -Description 'List files in a remote sandbox directory.' -Invoke {
            param($arguments)
            $path = if ($null -ne $arguments['path']) { [string]$arguments['path'] } else { '' }
            $result = @{ entries = @(Get-PraxoKelivelaEntries -Session $Session -Path $path) }
            ConvertFrom-PraxoJson (ConvertTo-Json -InputObject $result -Depth 20 -Compress)
        }.GetNewClosure()
    $delete = New-PraxoFuncTool -Name 'fs.delete' `
        -Description 'Delete a file or directory in the remote sandbox.' -Invoke {
            param($arguments)
            $path = [string]$arguments['path']
            if ([string]::IsNullOrWhiteSpace($path)) {
                throw 'kelivela: path is required'
            }
            $recursive = $null -ne $arguments['recursive'] -and [bool]$arguments['recursive']
            Remove-PraxoKelivelaFile -Session $Session -Path $path -Recursive:$recursive
            $result = @{ path = $path; status = 'deleted' }
            ConvertFrom-PraxoJson (ConvertTo-Json -InputObject $result -Depth 10 -Compress)
        }.GetNewClosure()
    $execute = New-PraxoFuncTool -Name 'fs.execute' `
        -Description 'Execute a command in the remote sandbox.' -Invoke {
            param($arguments)
            $source = if ($null -ne $arguments['command']) { 'command' } else { 'argv' }
            if ($null -eq $arguments[$source]) {
                throw 'kelivela: command is required'
            }
            $command = @($arguments[$source].AsArray() | ForEach-Object { [string]$_ })
            $cwd = if ($null -ne $arguments['cwd']) { [string]$arguments['cwd'] } else { '' }
            $timeout = if ($null -ne $arguments['timeoutMs']) {
                [int]([string]$arguments['timeoutMs'])
            } else {
                30000
            }
            $operation = Invoke-PraxoKelivelaCommand -Session $Session -Command $command `
                -WorkingDirectory $cwd -TimeoutMs $timeout
            $exitCode = if ($null -ne $operation.PSObject.Properties['exitCode']) {
                [int]$operation.exitCode
            } else {
                0
            }
            $stdout = if ($null -ne $operation.PSObject.Properties['stdout']) {
                [string]$operation.stdout
            } else {
                ''
            }
            $stderr = if ($null -ne $operation.PSObject.Properties['stderr']) {
                [string]$operation.stderr
            } else {
                ''
            }
            $result = @{ exitCode = $exitCode; stdout = $stdout; stderr = $stderr }
            ConvertFrom-PraxoJson (ConvertTo-Json -InputObject $result -Depth 10 -Compress)
        }.GetNewClosure()
    @($read, $write, $list, $delete, $execute)
}

$script:PraxoAdapterExports = @($script:PraxoAdapterExports) + @(
    'New-PraxoKelivelaConfig',
    'Open-PraxoKelivelaSession',
    'Connect-PraxoKelivelaSession',
    'Get-PraxoKelivelaSessionId',
    'Read-PraxoKelivelaFile',
    'Write-PraxoKelivelaFile',
    'Get-PraxoKelivelaEntries',
    'Remove-PraxoKelivelaFile',
    'Invoke-PraxoKelivelaCommand',
    'Close-PraxoKelivelaSession',
    'Get-PraxoKelivelaTools'
)
