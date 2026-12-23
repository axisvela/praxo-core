<?php

declare(strict_types=1);

namespace Praxo\Tests;

require_once __DIR__ . '/../src/Experimental/PortableConfig.php';

use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\PortableConfig;
use Praxo\Core\PortableConfigBindings;
use Praxo\Core\PortableConfigException;
use Praxo\Core\PortableConfigMCPServerBinding;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Session;
use Praxo\Core\Tool;
use Praxo\Core\ToolCall;

final class PortableScriptModel implements Model
{
    /** @var list<Response> */
    private array $responses;

    public function __construct(array $responses)
    {
        $this->responses = $responses;
    }

    public function generate(Request $request): Response
    {
        return array_shift($this->responses);
    }
}

final class PortableTestBindings implements PortableConfigBindings
{
    public ?Model $modelInstance = null;
    /** @var array<string, Tool> */
    public array $tools = [];
    public ?PolicyHook $policyHook = null;
    /** @var list<string> */
    public array $capabilities = [];
    /** @var array<string, callable> */
    public array $extensions = [];
    /** @var array<string, PortableConfigMCPServerBinding> */
    public array $mcpServers = [];

    public function model(string $adapter, string $name): Model
    {
        return $this->modelInstance;
    }

    public function tool(string $name, string $binding): Tool
    {
        return $this->tools[$name];
    }

    public function policy(string $binding): ?PolicyHook
    {
        return $this->policyHook;
    }

    public function supportsCapability(string $id): bool
    {
        return in_array($id, $this->capabilities, true);
    }

    public function supportsExtension(string $id): bool
    {
        return isset($this->extensions[$id]);
    }

    public function extension(string $id, \stdClass $config): void
    {
        ($this->extensions[$id])($config);
    }

    public function mcpServer(string $id, string $binding): ?PortableConfigMCPServerBinding
    {
        return $this->mcpServers[$binding] ?? null;
    }
}

$root = null;
for ($directory = __DIR__; dirname($directory) !== $directory; $directory = dirname($directory)) {
    $candidate = $directory . '/spec/proposals/portable-config';
    if (is_dir($candidate)) {
        $root = $candidate;
        break;
    }
}
if ($root === null) {
    $root = realpath(__DIR__ . '/../../../spec/proposals/portable-config');
}
foreach (['manifest.json', 'mcp-manifest.json'] as $manifestName) {
    $manifest = json_decode(
        (string) file_get_contents($root . '/fixtures/' . $manifestName),
        true,
        512,
        JSON_THROW_ON_ERROR,
    );
    foreach ($manifest['cases'] as $case) {
        $diagnostics = PortableConfig::validateFile(
            $root . '/' . $case['file'],
            (bool) ($case['hostAllowNoPolicy'] ?? false),
        );
        $keys = array_map(
            static fn (array $item): string => $item['stage'] . '/' . $item['code'],
            $diagnostics,
        );
        check(($diagnostics === []) === $case['valid'],
            'portable config manifest ' . $case['file'] . ': ' . implode(',', $keys));
        foreach ($case['expect'] ?? [] as $expected) {
            $key = $expected['stage'] . '/' . $expected['code'];
            check(in_array($key, $keys, true),
                'portable config manifest ' . $case['file'] . ' missing ' . $key);
        }
    }
}

$allow = new class implements PolicyHook {
    public function authorize(\Praxo\Core\Action $action): \Praxo\Core\Decision
    {
        return \Praxo\Core\Decision::allow('ok');
    }
};
$denyTools = new class implements PolicyHook {
    public function authorize(\Praxo\Core\Action $action): \Praxo\Core\Decision
    {
        return $action->kind === 'tool.invoke'
            ? \Praxo\Core\Decision::deny('denied')
            : \Praxo\Core\Decision::allow('ok');
    }
};

$calls = 0;
$tool = new FuncTool('catalog.lookup', 'catalog.lookup', function (array $arguments) use (&$calls): array {
    $calls++;
    return $arguments;
});
$bindings = new PortableTestBindings();
$bindings->modelInstance = new PortableScriptModel([
    new Response(Message::assistant('', [new ToolCall('c1', 'catalog.lookup', [])])),
    new Response(Message::assistant('done')),
]);
$bindings->tools['catalog.lookup'] = $tool;
$bindings->policyHook = $allow;
$bindings->capabilities = ['final-tool-reauthorization'];
$loaded = PortableConfig::load((string) file_get_contents($root . '/example.catalog-read.json'), $bindings);
$run = $loaded->agent->run(new Session('s'), 'go');
check($run->output === 'done' && $calls === 1, 'portable config tool loop');

$deniedCalls = 0;
$deniedTool = new FuncTool('catalog.lookup', 'catalog.lookup', function (array $arguments) use (&$deniedCalls): array {
    $deniedCalls++;
    return $arguments;
});
$deniedBindings = new PortableTestBindings();
$deniedBindings->modelInstance = new PortableScriptModel([
    new Response(Message::assistant('', [new ToolCall('c1', 'catalog.lookup', [])])),
    new Response(Message::assistant('done')),
]);
$deniedBindings->tools['catalog.lookup'] = $deniedTool;
$deniedBindings->policyHook = $denyTools;
$deniedBindings->capabilities = ['final-tool-reauthorization'];
$deniedLoaded = PortableConfig::load(
    (string) file_get_contents($root . '/example.catalog-read.json'),
    $deniedBindings,
);
$deniedError = null;
try {
    $deniedLoaded->agent->run(new Session('s'), 'go');
} catch (PraxoException $error) {
    $deniedError = $error;
}
check($deniedError?->praxoCode === 'AGENT_POLICY_DENIED' && $deniedCalls === 0,
    'portable config policy denial');

$extensionData = (string) file_get_contents($root . '/valid/with-extensions.json');
$missing = new PortableTestBindings();
$missing->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$missing->policyHook = $allow;
$extensionRejected = false;
try {
    PortableConfig::load($extensionData, $missing);
} catch (PortableConfigException $error) {
    $extensionRejected = in_array(
        'CONFIG_EXTENSION_UNSUPPORTED',
        array_column($error->diagnostics, 'code'),
        true,
    );
}
check($extensionRejected, 'portable config required extension');

$optional = new PortableTestBindings();
$optional->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$optional->policyHook = $allow;
$optional->extensions = ['middleware.pii-redaction.v1' => static fn (\stdClass $config): null => null];
$optionalLoaded = PortableConfig::load($extensionData, $optional);
check(
    $optionalLoaded->extensions === ['middleware.pii-redaction.v1']
        && $optionalLoaded->skippedExtensions === ['memory.vector.v1'],
    'portable config optional extension',
);

$resolved = new PortableTestBindings();
$resolved->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$resolved->policyHook = $allow;
$resolved->extensions = [
    'middleware.pii-redaction.v1' => static fn (\stdClass $config): null => null,
    'memory.vector.v1' => static fn (\stdClass $config): null => null,
];
$resolvedLoaded = PortableConfig::load($extensionData, $resolved);
check(
    $resolvedLoaded->skippedExtensions === []
        && in_array('memory.vector.v1', $resolvedLoaded->extensions, true),
    'portable config required extension resolved',
);

$tooLarge = PortableConfig::validate(str_repeat(' ', (1 << 20) + 1));
check(
    in_array('CONFIG_JSON_TOO_LARGE', array_column($tooLarge, 'code'), true),
    'portable config input limit',
);
$oversizedPath = tempnam(sys_get_temp_dir(), 'praxo');
file_put_contents($oversizedPath, str_repeat(' ', (1 << 20) + 1));
$oversizedFile = PortableConfig::validateFile($oversizedPath);
unlink($oversizedPath);
check(
    in_array('CONFIG_JSON_TOO_LARGE', array_column($oversizedFile, 'code'), true),
    'portable config file limit',
);

$deep = '{"agent":' . str_repeat('[', 65) . str_repeat(']', 65) . '}';
$tooDeep = PortableConfig::validate($deep);
check(
    in_array('CONFIG_JSON_TOO_DEEP', array_column($tooDeep, 'code'), true),
    'portable config depth limit',
);

$noLimits = json_decode((string) file_get_contents($root . '/example.catalog-read.json'));
unset($noLimits->agent->limits);
$ceilingBindings = new PortableTestBindings();
$ceilingBindings->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$ceilingBindings->policyHook = $allow;
$ceilingBindings->tools['catalog.lookup'] = new FuncTool(
    'catalog.lookup',
    'catalog.lookup',
    static fn (array $arguments): array => $arguments,
);
$ceilingBindings->capabilities = ['final-tool-reauthorization'];
$ceilingRejected = false;
try {
    PortableConfig::load((string) json_encode($noLimits), $ceilingBindings, false, 4);
} catch (PortableConfigException $error) {
    $ceilingRejected = in_array(
        'CONFIG_LIMIT_EXCEEDS_CEILING',
        array_column($error->diagnostics, 'code'),
        true,
    );
}
check($ceilingRejected, 'portable config default maxSteps ceiling');

$mcpData = (string) file_get_contents($root . '/valid/with-mcp-servers.json');
$mcpMissing = new PortableTestBindings();
$mcpMissing->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$mcpMissing->policyHook = $allow;
$mcpMissing->tools['catalog.lookup'] = new FuncTool(
    'catalog.lookup',
    'catalog.lookup',
    static fn (array $arguments): array => $arguments,
);
$mcpMissing->capabilities = ['final-tool-reauthorization'];
$mcpRejected = false;
try {
    PortableConfig::load($mcpData, $mcpMissing);
} catch (PortableConfigException $error) {
    $mcpRejected = in_array(
        'binding/CONFIG_BINDING_UNRESOLVED',
        array_map(static fn (array $item): string => $item['stage'] . '/' . $item['code'], $error->diagnostics),
        true,
    );
}
check($mcpRejected, 'portable config required MCP binding');
$mcpMissing->mcpServers['calendar.remote.v1'] = new PortableConfigMCPServerBinding(
    'calendar.calendar-read.v1',
    'calendar.remote.v1',
    ['tools.list', 'tools.call'],
);
$mcpLoaded = PortableConfig::load($mcpData, $mcpMissing);
check(
    $mcpLoaded->mcpServers === ['calendar.calendar-read.v1']
        && $mcpLoaded->skippedMcpServers === [],
    'portable config MCP binding resolved',
);
$optionalMcpDocument = json_decode($mcpData);
$optionalMcpDocument->mcpServers[0]->required = false;
$optionalMcp = new PortableTestBindings();
$optionalMcp->modelInstance = new PortableScriptModel([new Response(Message::assistant('done'))]);
$optionalMcp->policyHook = $allow;
$optionalMcp->tools['catalog.lookup'] = new FuncTool(
    'catalog.lookup',
    'catalog.lookup',
    static fn (array $arguments): array => $arguments,
);
$optionalMcp->capabilities = ['final-tool-reauthorization'];
$optionalMcpLoaded = PortableConfig::load((string) json_encode($optionalMcpDocument), $optionalMcp);
check(
    $optionalMcpLoaded->mcpServers === []
        && $optionalMcpLoaded->skippedMcpServers === ['calendar.calendar-read.v1'],
    'portable config optional MCP skipped',
);
