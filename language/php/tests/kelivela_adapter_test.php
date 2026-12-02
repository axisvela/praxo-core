<?php

declare(strict_types=1);

require __DIR__ . '/../src/autoload.php';
$sdk = getenv('KELIVELA_OPEN_SDK_PATH');
if ($sdk === false || $sdk === '') {
    echo "PHP KELIVELA adapter test skipped (KELIVELA_OPEN_SDK_PATH not set)\n";
    exit(0);
}
require $sdk . '/src/Client.php';

use Kelivela\Client;
use Praxo\Core\Adapters\Kelivela;
use Praxo\Core\Adapters\KelivelaConfig;

$files = [];
$transport = static function (string $method, string $url, array $headers, ?string $body) use (&$files): array {
    $path = parse_url($url, PHP_URL_PATH);
    parse_str((string) parse_url($url, PHP_URL_QUERY), $query);
    $send = static fn (int $status, ?array $payload): array => [
        $status, $payload === null ? '' : json_encode($payload, JSON_THROW_ON_ERROR),
    ];
    if ($path === '/sandbox/v1/sandboxes') {
        return $send(202, ['id' => 'sbx-1', 'state' => 'creating']);
    }
    if ($path === '/sandbox/v1/sandboxes/sbx-1') {
        return $send(200, ['id' => 'sbx-1', 'state' => 'ready']);
    }
    if (str_ends_with((string) $path, '/files')) {
        $target = (string) ($query['path'] ?? '');
        if ($method === 'PUT') {
            $payload = json_decode((string) $body, true, 512, JSON_THROW_ON_ERROR);
            $files[$target] = base64_decode($payload['contentBase64'], true);
            return $send(200, ['path' => $target, 'name' => $target, 'size' => strlen($files[$target])]);
        }
        if ($method === 'DELETE') {
            unset($files[$target]);
            return $send(204, null);
        }
        return $send(200, ['path' => $target, 'name' => $target,
            'contentBase64' => base64_encode($files[$target])]);
    }
    if (str_ends_with((string) $path, '/entries')) {
        $entries = [];
        foreach ($files as $name => $data) {
            $entries[] = ['path' => $name, 'name' => $name];
        }
        return $send(200, ['entries' => $entries]);
    }
    if (str_ends_with((string) $path, '/operations')) {
        return $send(202, ['id' => 'op-1', 'sandboxId' => 'sbx-1', 'kind' => 'command', 'state' => 'queued']);
    }
    if (str_starts_with((string) $path, '/sandbox/v1/operations/')) {
        return $send(200, ['id' => 'op-1', 'sandboxId' => 'sbx-1', 'kind' => 'command',
            'state' => 'succeeded', 'exitCode' => 0, 'stdout' => 'ok']);
    }
    return $send(404, ['error' => ['code' => 'NOT_FOUND']]);
};

$client = new Client('http://127.0.0.1:18080', 'token', $transport);
$session = Kelivela::open(new KelivelaConfig('http://127.0.0.1:18080', 'token', 'reference', '1'),
    'create', $client);
$tools = [];
foreach ($session->tools() as $tool) {
    $tools[$tool->name()] = $tool;
}
assert(array_keys($tools) === ['fs.read', 'fs.write', 'fs.list', 'fs.delete', 'fs.execute']);
$tools['fs.write']->invoke(['path' => 'a.txt', 'content' => 'hello']);
assert($tools['fs.read']->invoke(['path' => 'a.txt'])['content'] === 'hello');
assert(count($tools['fs.list']->invoke([])['entries']) === 1);
assert($tools['fs.execute']->invoke(['command' => ['echo', 'ok']])['stdout'] === 'ok');
$tools['fs.delete']->invoke(['path' => 'a.txt']);
assert($files === []);
echo "PHP KELIVELA adapter self-test passed\n";
