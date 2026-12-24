<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/../src/autoload.php';

use Praxo\Core\Contract04\ConfigBindings;
use Praxo\Core\Contract04\DelegationException;
use Praxo\Core\Contract04\ExtensionInstaller;
use Praxo\Core\Contract04\ExtensionPlan;
use Praxo\Core\Contract04\McpServerBinding;
use Praxo\Core\Decision;
use Praxo\Core\FuncTool;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Tool;

function check(bool $condition, string $message): void
{
    if (!$condition) {
        throw new \RuntimeException($message);
    }
    $GLOBALS['contract04Checks'] = ($GLOBALS['contract04Checks'] ?? 0) + 1;
}

function expectDelegationReason(string $reason, callable $call): DelegationException
{
    try {
        $call();
    } catch (DelegationException $error) {
        check($error->reason === $reason, "expected delegation reason {$reason}, got {$error->reason}");
        return $error;
    }
    throw new \RuntimeException("expected delegation error {$reason}");
}

function specRoot(): string
{
    static $root = null;
    if ($root !== null) {
        return $root;
    }
    $candidates = [
        dirname(__DIR__, 3),
        dirname(__DIR__, 2),
        dirname(__DIR__),
    ];
    foreach ($candidates as $candidate) {
        if (is_file($candidate . '/spec/proposals/0.4.0/config-manifest.json')) {
            $root = $candidate;
            return $root;
        }
    }
    throw new \RuntimeException('unable to locate spec fixtures');
}

function fixturePath(string $relative): string
{
    return specRoot() . '/' . ltrim($relative, '/');
}

function diagKeys(array $diagnostics): array
{
    return array_map(static fn (array $item): string => $item['stage'] . '/' . $item['code'], $diagnostics);
}

function hasDiag(array $diagnostics, string $stage, string $code): bool
{
    foreach ($diagnostics as $item) {
        if ($item['stage'] === $stage && $item['code'] === $code) {
            return true;
        }
    }
    return false;
}

function readJsonFile(string $path): array
{
    $raw = file_get_contents($path);
    if ($raw === false) {
        throw new \RuntimeException('cannot read fixture ' . $path);
    }
    $decoded = json_decode($raw, true, 512, JSON_THROW_ON_ERROR);
    check(is_array($decoded), 'fixture must decode to array');
    return $decoded;
}

function to04Json(string $path): string
{
    $raw = file_get_contents($path);
    if ($raw === false) {
        throw new \RuntimeException('cannot read fixture ' . $path);
    }
    return str_replace('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"', $raw);
}

final class State
{
    public int $opens = 0;
    public int $closes = 0;
    public int $modelFactoryCalls = 0;
    public int $modelCalls = 0;
    public int $toolCalls = 0;
    public int $installs = 0;
    public int $activates = 0;
    public int $extCleanups = 0;
    public array $events = [];
}

final class HostModel implements Model
{
    public int $calls = 0;

    public function __construct(private readonly \Closure $handler)
    {
    }

    public function generate(Request $request): Response
    {
        $this->calls++;
        return ($this->handler)($request);
    }
}

final class HostTool implements Tool
{
    public int $calls = 0;

    public function __construct(
        private readonly string $toolName,
        private readonly \Closure $handler,
    ) {
    }

    public function name(): string
    {
        return $this->toolName;
    }

    public function description(): string
    {
        return $this->toolName;
    }

    public function invoke(array $arguments): mixed
    {
        $this->calls++;
        return ($this->handler)($arguments);
    }
}

final class AllowPolicy implements PolicyHook
{
    public function authorize(\Praxo\Core\Action $action): Decision
    {
        return Decision::allow('fixture');
    }
}

final class TestInstaller implements ExtensionInstaller
{
    public array $failPlan = [];
    public array $failVerify = [];
    public array $failInstall = [];
    public array $failActivate = [];
    public ?\Closure $cleanupBehavior = null;

    public function __construct(public readonly State $state)
    {
    }

    public function plan(string $id, \stdClass $config): ExtensionPlan
    {
        $this->state->events[] = 'ext-plan:' . $id;
        if (!empty($this->failPlan[$id])) {
            throw new \RuntimeException('plan failed');
        }
        return new ExtensionPlan($id);
    }

    public function verify(ExtensionPlan $plan): bool
    {
        $this->state->events[] = 'ext-verify:' . $plan->id;
        return empty($this->failVerify[$plan->id]);
    }

    public function install(ExtensionPlan $plan): mixed
    {
        $this->state->installs++;
        $this->state->events[] = 'install:' . $plan->id;
        if (!empty($this->failInstall[$plan->id])) {
            throw new \RuntimeException('install failed');
        }
        return $plan->id;
    }

    public function activate(mixed $installed): void
    {
        $this->state->activates++;
        $this->state->events[] = 'activate:' . $installed;
        if (!empty($this->failActivate[$installed])) {
            throw new \RuntimeException('activate failed');
        }
    }

    public function cleanup(mixed $installed): void
    {
        $this->state->extCleanups++;
        $this->state->events[] = 'cleanup:' . $installed;
        if ($this->cleanupBehavior !== null) {
            ($this->cleanupBehavior)($installed);
        }
    }
}

final class SupportBindings implements ConfigBindings
{
    public State $state;
    public array $toolsByName = [];
    public array $mcpMap = [];
    public array $caps = [];
    public array $extensionsSupported = [];
    public ?PolicyHook $policyHook = null;
    public mixed $modelFactory = null;
    public mixed $toolFactory = null;
    public mixed $policyFactory = null;
    public ?TestInstaller $installer = null;

    public function __construct(?State $state = null)
    {
        $this->state = $state ?? new State();
        $this->policyHook = new AllowPolicy();
    }

    public static function forDocumentString(string $raw, ?State $state = null): self
    {
        $bindings = new self($state);
        $document = json_decode($raw, true);
        if (!is_array($document)) {
            return $bindings;
        }
        $agent = $document['agent'] ?? [];
        foreach (($agent['tools'] ?? []) as $item) {
            if (is_array($item) && isset($item['name'])) {
                $name = (string) $item['name'];
                $bindings->toolsByName[$name] = $name;
            }
        }
        foreach (($agent['requirements'] ?? []) as $requirement) {
            if (is_string($requirement)) {
                $bindings->caps[$requirement] = true;
            }
        }
        foreach (($document['extensions'] ?? []) as $extension) {
            if (is_array($extension) && isset($extension['id'])) {
                $bindings->extensionsSupported[(string) $extension['id']] = true;
            }
        }
        foreach (($document['mcpServers'] ?? []) as $server) {
            if (!is_array($server) || !isset($server['id'], $server['binding'])) {
                continue;
            }
            $bindings->mcpMap[(string) $server['binding']] = new McpServerBinding(
                (string) $server['id'],
                (string) $server['binding'],
                $server['capabilities'] ?? [],
            );
        }
        return $bindings;
    }

    public function model(string $adapter, string $name): ?Model
    {
        if ($this->modelFactory !== null) {
            $model = ($this->modelFactory)($adapter, $name);
            return $model instanceof Model ? $model : null;
        }
        $this->state->modelFactoryCalls++;
        $state = $this->state;
        return new HostModel(static function () use ($state): Response {
            $state->modelCalls++;
            return new Response(Message::assistant('configured'));
        });
    }

    public function tool(string $name, string $binding): ?Tool
    {
        if ($this->toolFactory !== null) {
            $tool = ($this->toolFactory)($name, $binding);
            return $tool instanceof Tool ? $tool : null;
        }
        if (!isset($this->toolsByName[$name])) {
            return null;
        }
        $state = $this->state;
        return new HostTool($name, static function (array $arguments) use ($state): array {
            $state->toolCalls++;
            return $arguments;
        });
    }

    public function policy(string $binding): ?PolicyHook
    {
        if ($this->policyFactory !== null) {
            $policy = ($this->policyFactory)($binding);
            return $policy instanceof PolicyHook ? $policy : null;
        }
        return $binding === '' ? null : $this->policyHook;
    }

    public function supportsCapability(string $id): bool
    {
        return !empty($this->caps[$id]);
    }

    public function supportsExtension(string $id): bool
    {
        return !empty($this->extensionsSupported[$id]);
    }

    public function mcpServer(string $id, string $binding): ?McpServerBinding
    {
        return $this->mcpMap[$binding] ?? null;
    }

    public function extension(string $id, \stdClass $config): mixed
    {
        $this->state->events[] = 'extension:' . $id;
        return true;
    }

    public function extensionInstaller(): mixed
    {
        return $this->installer;
    }
}
