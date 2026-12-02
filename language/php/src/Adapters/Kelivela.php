<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Kelivela\APIException;
use Kelivela\Client;
use Praxo\Core\FuncTool;
use Praxo\Core\Tool;

final class KelivelaConfig
{
    public function __construct(
        public string $endpoint,
        public string $token,
        public string $templateId,
        public string $templateVersion,
        public int $ttlSeconds = 60,
        public array $capabilities = ['files.read', 'files.write', 'commands.execute'],
        public string $network = 'deny',
        public string $isolation = 'none',
        public string $cleanup = 'destroy',
    ) {
    }

    public function validate(): void
    {
        $uri = parse_url($this->endpoint);
        if ($uri === false || !in_array($uri['scheme'] ?? '', ['http', 'https'], true)) {
            throw new \InvalidArgumentException('endpoint must use https or loopback http');
        }
        $host = (string) ($uri['host'] ?? '');
        if (($uri['scheme'] ?? '') === 'http'
            && !in_array($host, ['localhost', '127.0.0.1', '::1'], true)
            && !str_starts_with($host, '127.')) {
            throw new \InvalidArgumentException('plain http is limited to loopback');
        }
        if ($this->token === '' || $this->templateId === '' || $this->templateVersion === '') {
            throw new \InvalidArgumentException('token, template id and version are required');
        }
        if (!in_array($this->cleanup, ['destroy', 'detach'], true)) {
            throw new \InvalidArgumentException('cleanup must be destroy or detach');
        }
    }
}

final class KelivelaSession
{
    public function __construct(
        private readonly Client $client,
        private readonly array $sandbox,
        private readonly string $cleanup,
    ) {
    }

    public function id(): string
    {
        return (string) $this->sandbox['id'];
    }

    public function read(string $path): string
    {
        return $this->client->readFile($this->id(), $path)['data'];
    }

    public function write(string $path, string $data): array
    {
        return $this->client->writeFile($this->id(), $path, $data);
    }

    public function list(string $path = ''): array
    {
        return $this->client->listEntries($this->id(), $path);
    }

    public function delete(string $path, bool $recursive = false): void
    {
        $this->client->deleteFile($this->id(), $path, $recursive);
    }

    public function execute(array $argv, string $cwd = '', int $timeoutMs = 30000): array
    {
        if ($argv === []) {
            throw new \InvalidArgumentException('argv is required');
        }
        $body = ['kind' => 'command', 'argv' => array_values($argv), 'timeoutMs' => $timeoutMs];
        if ($cwd !== '') {
            $body['dir'] = $cwd;
        }
        $operation = $this->client->submitOperation($this->id(), bin2hex(random_bytes(8)), $body);
        $operation = $this->client->waitOperation((string) $operation['id'], ($timeoutMs + 5000) / 1000);
        if (($operation['state'] ?? '') !== 'succeeded') {
            throw new APIException(0, (string) (($operation['error']['code'] ?? 'UNAVAILABLE')),
                'operation ended ' . (string) ($operation['state'] ?? ''));
        }
        return $operation;
    }

    public function close(): array
    {
        if ($this->cleanup === 'detach') {
            return $this->sandbox;
        }
        $this->client->closeSandbox($this->id(), bin2hex(random_bytes(8)));
        return $this->client->waitSandboxClosed($this->id(), 30);
    }

    /** @return list<Tool> */
    public function tools(): array
    {
        return [
            new FuncTool('fs.read', 'Read a UTF-8 file from the remote sandbox.',
                fn (array $args): array => [
                    'path' => (string) $args['path'],
                    'content' => $this->read((string) $args['path']),
                ]),
            new FuncTool('fs.write', 'Write a UTF-8 file in the remote sandbox.',
                fn (array $args): array => $this->write(
                    (string) $args['path'], (string) $args['content'])),
            new FuncTool('fs.list', 'List files in a remote sandbox directory.',
                fn (array $args): array => ['entries' => $this->list((string) ($args['path'] ?? ''))]),
            new FuncTool('fs.delete', 'Delete a file or directory in the remote sandbox.',
                function (array $args): array {
                    $path = (string) $args['path'];
                    $this->delete($path, (bool) ($args['recursive'] ?? false));
                    return ['path' => $path, 'status' => 'deleted'];
                }),
            new FuncTool('fs.execute', 'Execute a command in the remote sandbox.',
                function (array $args): array {
                    $operation = $this->execute(
                        array_values((array) $args['command']),
                        (string) ($args['cwd'] ?? ''),
                        (int) ($args['timeoutMs'] ?? 30000));
                    return [
                        'exitCode' => $operation['exitCode'] ?? 0,
                        'stdout' => $operation['stdout'] ?? '',
                        'stderr' => $operation['stderr'] ?? '',
                    ];
                }),
        ];
    }
}

final class Kelivela
{
    public static function open(KelivelaConfig $config, string $key, ?Client $client = null): KelivelaSession
    {
        $config->validate();
        if ($key === '') {
            throw new \InvalidArgumentException('idempotency key is required');
        }
        $client ??= new Client($config->endpoint, $config->token);
        $sandbox = $client->createSandbox($key, [
            'templateId' => $config->templateId,
            'templateVersion' => $config->templateVersion,
            'ttlSeconds' => $config->ttlSeconds,
            'capabilities' => $config->capabilities,
            'requirements' => ['network' => $config->network, 'isolation' => $config->isolation],
        ]);
        $sandbox = $client->waitSandbox((string) $sandbox['id'], 30);
        if (($sandbox['state'] ?? '') !== 'ready') {
            throw new APIException(0, 'UNAVAILABLE', 'sandbox is ' . (string) ($sandbox['state'] ?? ''));
        }
        return new KelivelaSession($client, $sandbox, $config->cleanup);
    }

    public static function attach(KelivelaConfig $config, string $sandboxId, ?Client $client = null): KelivelaSession
    {
        $config->validate();
        $client ??= new Client($config->endpoint, $config->token);
        return new KelivelaSession($client, $client->attachSandbox($sandboxId), $config->cleanup);
    }
}
