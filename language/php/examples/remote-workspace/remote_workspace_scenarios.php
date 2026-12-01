<?php

declare(strict_types=1);

final class RemoteException extends RuntimeException
{
    public function __construct(string $code, string $message)
    {
        parent::__construct("remote workspace: {$code}: {$message}");
        $this->errorCode = $code;
    }

    public readonly string $errorCode;
}

final class Config
{
    public string $sessionMode = 'create';
    public string $sessionId = '';
    public float $ttl = 60;
    public string $cleanup = 'destroy';
    public string $files = 'read-write';
    public bool $execute = true;
    public string $network = 'deny';
    public float $commandTimeout = 30;
    public int $maxOutputBytes = 1 << 20;

    public function __construct(private readonly string $endpoint)
    {
    }

    public function validate(): void
    {
        $uri = parse_url($this->endpoint);
        if ($uri === false) {
            throw new RemoteException('INVALID_ARGUMENT', 'endpoint is not a valid URL');
        }
        $scheme = $uri['scheme'] ?? '';
        if (!in_array($scheme, ['http', 'https'], true)) {
            throw new RemoteException('INVALID_ARGUMENT', 'unsupported endpoint scheme');
        }
        $host = $uri['host'] ?? '';
        if ($host === '') {
            throw new RemoteException('INVALID_ARGUMENT', 'endpoint host is required');
        }
        if (isset($uri['user']) || isset($uri['pass'])) {
            throw new RemoteException('INVALID_ARGUMENT', 'endpoint must not embed credentials');
        }
        if (isset($uri['query']) || isset($uri['fragment'])) {
            throw new RemoteException('INVALID_ARGUMENT', 'endpoint must not include query or fragment');
        }
        if ($scheme === 'http' && !$this->isLoopback($host)) {
            throw new RemoteException('INVALID_ARGUMENT', 'plain http is limited to loopback');
        }
        if (!in_array($this->sessionMode, ['create', 'attach'], true)) {
            throw new RemoteException('INVALID_ARGUMENT', 'unsupported session mode');
        }
        if ($this->sessionMode === 'create' && $this->sessionId !== '') {
            throw new RemoteException('INVALID_ARGUMENT', 'create mode must not set a session id');
        }
        if ($this->sessionMode === 'attach' && $this->sessionId === '') {
            throw new RemoteException('INVALID_ARGUMENT', 'attach mode requires a session id');
        }
        if (!($this->ttl > 0 && $this->ttl <= 86400)) {
            throw new RemoteException('INVALID_ARGUMENT', 'ttl is out of range');
        }
        if (!in_array($this->cleanup, ['destroy', 'detach'], true)) {
            throw new RemoteException('INVALID_ARGUMENT', 'unsupported cleanup');
        }
        if ($this->sessionMode === 'create' && $this->cleanup !== 'destroy') {
            throw new RemoteException('INVALID_ARGUMENT', 'created sessions must be destroyed');
        }
        if (!in_array($this->files, ['read', 'read-write'], true)) {
            throw new RemoteException('INVALID_ARGUMENT', 'unsupported files mode');
        }
        if ($this->network !== 'deny') {
            throw new RemoteException('INVALID_ARGUMENT', 'only network deny is supported');
        }
        if (!($this->commandTimeout > 0 && $this->commandTimeout <= 3600)) {
            throw new RemoteException('INVALID_ARGUMENT', 'command timeout is out of range');
        }
        if (!($this->maxOutputBytes > 0 && $this->maxOutputBytes <= (16 << 20))) {
            throw new RemoteException('INVALID_ARGUMENT', 'max output bytes is out of range');
        }
    }

    private function isLoopback(string $host): bool
    {
        return $host === 'localhost' || $host === '::1' || str_starts_with($host, '127.');
    }
}

final class Client
{
    private const TERMINAL = ['succeeded', 'failed', 'canceled', 'outcome_unknown'];
    private readonly string $base;

    public function __construct(string $base, private readonly string $token)
    {
        $this->base = rtrim($base, '/');
    }

    public function open(Config $config, string $idempotencyKey): string
    {
        $config->validate();
        if ($config->sessionMode === 'attach') {
            $attached = $this->request('POST', '/sessions/' . rawurlencode($config->sessionId) . '/attach');
            return (string) ($attached['id'] ?? '');
        }
        $capabilities = ['files.read'];
        if ($config->files === 'read-write') {
            $capabilities[] = 'files.write';
        }
        if ($config->execute) {
            $capabilities[] = 'commands.execute';
        }
        $body = [
            'idempotencyKey' => $idempotencyKey,
            'ttlMs' => (int) ($config->ttl * 1000),
            'capabilities' => $capabilities,
        ];
        return (string) ($this->createSession($body)['id'] ?? '');
    }

    public function createSession(array $body): array
    {
        $key = (string) ($body['idempotencyKey'] ?? '');
        if ($key === '') {
            throw new RemoteException('INVALID_ARGUMENT', 'idempotency key is required');
        }
        return $this->request('POST', '/sessions', body: $body, key: $key);
    }

    public function submitCommand(string $sessionId, array $body): array
    {
        $key = (string) ($body['idempotencyKey'] ?? '');
        if ($key === '') {
            throw new RemoteException('INVALID_ARGUMENT', 'idempotency key is required');
        }
        return $this->request(
            'POST',
            '/sessions/' . rawurlencode($sessionId) . '/operations',
            body: $body,
            key: $key,
        );
    }

    public function getOperation(string $id): array
    {
        return $this->request('GET', '/operations/' . rawurlencode($id));
    }

    public function cancel(string $id, string $key): array
    {
        return $this->request('POST', '/operations/' . rawurlencode($id) . '/cancel', key: $key);
    }

    public function closeSession(string $id, string $key): array
    {
        return $this->request('POST', '/sessions/' . rawurlencode($id) . '/close', key: $key);
    }

    public function readFile(string $sessionId, string $path): array
    {
        $payload = $this->request(
            'GET',
            '/sessions/' . rawurlencode($sessionId) . '/files',
            query: ['path' => $path],
        );
        $data = base64_decode((string) ($payload['contentBase64'] ?? ''), true);
        if ($data === false) {
            throw new RemoteException('INVALID_ARGUMENT', 'contentBase64 is invalid');
        }
        return [$data, $payload];
    }

    public function writeFile(string $sessionId, string $path, string $data): array
    {
        return $this->request(
            'PUT',
            '/sessions/' . rawurlencode($sessionId) . '/files',
            query: ['path' => $path],
            body: ['contentBase64' => base64_encode($data)],
        );
    }

    public function deleteFile(string $sessionId, string $path): array
    {
        return $this->request(
            'DELETE',
            '/sessions/' . rawurlencode($sessionId) . '/files',
            query: ['path' => $path],
        );
    }

    public function listEntries(string $sessionId, string $path): array
    {
        $payload = $this->request(
            'GET',
            '/sessions/' . rawurlencode($sessionId) . '/entries',
            query: ['path' => $path],
        );
        return $payload['entries'] ?? [];
    }

    public function run(string $sessionId, array $argv): array
    {
        if ($argv === []) {
            throw new RemoteException('INVALID_ARGUMENT', 'argv is required');
        }
        $body = [
            'idempotencyKey' => bin2hex(random_bytes(16)),
            'argv' => array_values($argv),
            'timeoutMs' => 30000,
            'maxOutputBytes' => 1 << 20,
        ];
        $operation = $this->submitCommand($sessionId, $body);
        $deadline = microtime(true) + 35;
        while (!in_array($operation['state'] ?? '', self::TERMINAL, true)) {
            if (microtime(true) > $deadline) {
                try {
                    $this->cancel((string) ($operation['id'] ?? ''), bin2hex(random_bytes(16)));
                } catch (RemoteException) {
                    // The operation id remains the evidence.
                }
                throw new RemoteException('OUTCOME_UNKNOWN', 'command did not finish');
            }
            usleep(10000);
            $operation = $this->getOperation((string) ($operation['id'] ?? ''));
        }
        if (($operation['state'] ?? '') !== 'succeeded') {
            $code = $operation['error']['code'] ?? 'UNAVAILABLE';
            throw new RemoteException($code, 'operation ended ' . ($operation['state'] ?? ''));
        }
        return $operation;
    }

    private function request(
        string $method,
        string $path,
        ?array $query = null,
        ?array $body = null,
        ?string $key = null,
    ): array {
        $url = $this->base . '/workspace/v1' . $path;
        if ($query !== null && $query !== []) {
            $url .= '?' . http_build_query($query);
        }
        $headers = ['Authorization: Bearer ' . $this->token];
        if ($key !== null) {
            $headers[] = 'Idempotency-Key: ' . $key;
        }
        if ($body !== null) {
            $headers[] = 'Content-Type: application/json';
        }
        $options = [
            'http' => [
                'method' => $method,
                'header' => implode("\r\n", $headers),
                'ignore_errors' => true,
                'follow_location' => 0,
                'timeout' => 10,
            ],
        ];
        if ($body !== null) {
            $options['http']['content'] = json_encode($body, JSON_THROW_ON_ERROR);
        }
        $text = @file_get_contents($url, false, stream_context_create($options));
        if ($text === false) {
            throw new RemoteException('UNAVAILABLE', 'request failed');
        }
        $statusLine = $http_response_header[0] ?? 'HTTP/1.1 0';
        preg_match('/\s(\d{3})\s/', $statusLine, $matches);
        $status = (int) ($matches[1] ?? 0);
        if ($status >= 300) {
            throw $this->httpError($status, $text);
        }
        return $text === '' ? [] : json_decode($text, true, 512, JSON_THROW_ON_ERROR);
    }

    private function httpError(int $status, string $body): RemoteException
    {
        $payload = json_decode($body, true);
        if (is_array($payload) && is_array($payload['error'] ?? null)) {
            $detail = $payload['error'];
            return new RemoteException((string) ($detail['code'] ?? 'UNAVAILABLE'), (string) ($detail['message'] ?? ''));
        }
        $codes = [
            400 => 'INVALID_ARGUMENT',
            401 => 'UNAUTHENTICATED',
            403 => 'PERMISSION_DENIED',
            404 => 'NOT_FOUND',
            409 => 'CONFLICT',
            422 => 'CAPABILITY_UNSUPPORTED',
            429 => 'RESOURCE_EXHAUSTED',
            503 => 'UNAVAILABLE',
            504 => 'DEADLINE_EXCEEDED',
        ];
        return new RemoteException($codes[$status] ?? 'UNAVAILABLE', 'unexpected status ' . $status);
    }
}

function expectError(string $code, callable $action): void
{
    try {
        $action();
    } catch (RemoteException $error) {
        if ($error->errorCode !== $code) {
            throw new RuntimeException('error ' . $error->errorCode . ' != ' . $code);
        }
        return;
    }
    throw new RuntimeException('expected error ' . $code);
}

function runStep(string $scenarioId, array $step, Client $client, string $session): void
{
    $operation = $step['op'];
    $expectedError = $step['errorCode'] ?? null;
    switch ($operation) {
        case 'write':
            $data = base64_decode($step['contentBase64'], true);
            if ($data === false) {
                throw new RuntimeException('invalid contentBase64');
            }
            if ($expectedError !== null) {
                expectError($expectedError, fn () => $client->writeFile($session, $step['path'], $data));
            } else {
                $client->writeFile($session, $step['path'], $data);
            }
            return;
        case 'read':
            if ($expectedError !== null) {
                expectError($expectedError, fn () => $client->readFile($session, $step['path']));
                return;
            }
            [$actual] = $client->readFile($session, $step['path']);
            $expected = base64_decode($step['contentBase64'], true);
            if ($actual !== $expected) {
                throw new RuntimeException('file content differs');
            }
            return;
        case 'list':
            $paths = array_map(
                static fn (array $entry): string => (string) ($entry['path'] ?? ''),
                $client->listEntries($session, $step['path'] ?? ''),
            );
            if ($paths !== ($step['paths'] ?? [])) {
                throw new RuntimeException('paths differ');
            }
            return;
        case 'delete':
            $client->deleteFile($session, $step['path']);
            return;
        case 'run':
            $result = $client->run($session, $step['argv']);
            if (($result['state'] ?? '') !== ($step['state'] ?? 'succeeded')) {
                throw new RuntimeException('state differs');
            }
            if (array_key_exists('exitCode', $step) && ($result['exitCode'] ?? null) !== $step['exitCode']) {
                throw new RuntimeException('exit code differs');
            }
            if (array_key_exists('stdout', $step) && ($result['stdout'] ?? '') !== $step['stdout']) {
                throw new RuntimeException('stdout differs');
            }
            return;
        case 'idempotent':
            $body = ['idempotencyKey' => $scenarioId . '-key', 'argv' => $step['argv']];
            $first = $client->submitCommand($session, $body);
            $second = $client->submitCommand($session, $body);
            if (($first['id'] ?? null) !== ($second['id'] ?? null)) {
                throw new RuntimeException('idempotent operation id changed');
            }
            return;
        default:
            throw new RuntimeException('unknown scenario operation ' . $operation);
    }
}

$arguments = $argv;
if (count($arguments) < 4) {
    fwrite(STDERR, "usage: remote_workspace_scenarios.php <baseUrl> <token> <scenarios.json>\n");
    exit(2);
}
$fixture = json_decode(file_get_contents($arguments[3]), true, 512, JSON_THROW_ON_ERROR);
$client = new Client($arguments[1], $arguments[2]);
$config = new Config($arguments[1]);
$config->validate();
$session = $client->open($config, 'scenario-session');
$failures = 0;
try {
    foreach ($fixture['scenarios'] ?? [] as $scenario) {
        $id = (string) ($scenario['id'] ?? '');
        try {
            foreach ($scenario['steps'] ?? [] as $step) {
                runStep($id, $step, $client, $session);
            }
            echo "PASS {$id}\n";
        } catch (Throwable $error) {
            $failures++;
            echo "FAIL {$id}: {$error->getMessage()}\n";
        }
    }
} finally {
    try {
        $client->closeSession($session, 'scenario-close');
    } catch (RemoteException) {
        // Keep the scenario failure as the primary result.
    }
}
exit($failures === 0 ? 0 : 1);
