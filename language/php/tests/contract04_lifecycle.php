<?php

declare(strict_types=1);

namespace Praxo\Contract04Tests;

require_once __DIR__ . '/contract04_support.php';

use Praxo\Core\Contract04\ConfigAssembler;
use Praxo\Core\Contract04\ConfigCandidateBindings;
use Praxo\Core\Contract04\ConfigLifecycleOptions;
use Praxo\Core\Contract04\FiberRuntime;
use Praxo\Core\Contract04\McpBindingAbsentException;
use Praxo\Core\Contract04\McpServerBinding;
use Praxo\Core\Contract04\McpServerPlan;
use Praxo\Core\Contract04\PartialResourceException;
use Praxo\Core\Message;
use Praxo\Core\Response;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;

final class LifecycleContext
{
    public array $servers = [];
    public array $events = [];
    public int $opens = 0;
    public int $closes = 0;
    public int $borrowedCloses = 0;
    public ?TestInstaller $installer = null;
    public bool $noInstaller = false;
}

function lifecycleDocument(): array
{
    $raw = to04Json(fixturePath('spec/proposals/portable-config/valid/with-mcp-servers.json'));
    $document = json_decode($raw, true, 512, JSON_THROW_ON_ERROR);
    $document['mcpServers'][] = [
        'id' => 'calendar.secondary.v1',
        'transport' => 'host-bound',
        'binding' => 'calendar.other.v1',
        'capabilities' => ['tools.list'],
        'required' => true,
    ];
    $extensions = json_decode(to04Json(
        fixturePath('spec/proposals/portable-config/valid/with-extensions.json')
    ), true, 512, JSON_THROW_ON_ERROR);
    foreach ($extensions['extensions'] as &$extension) {
        $extension['required'] = true;
    }
    unset($extension);
    $document['extensions'] = $extensions['extensions'];
    return $document;
}

function lifecycleBindings(array $document, LifecycleContext $context): ConfigCandidateBindings
{
    $raw = json_encode($document, JSON_THROW_ON_ERROR);
    $state = new State();
    $bindings = SupportBindings::forDocumentString($raw, $state);
    $context->installer = new TestInstaller($state);
    $context->installer->cleanupBehavior = static function (mixed $installed) use ($context): void {
        $context->events[] = 'cleanup:' . $installed;
    };
    if ($context->noInstaller) {
        $bindings->installer = null;
    } else {
        $bindings->installer = $context->installer;
    }
    $planner = static function (string $id, string $binding) use ($context): McpServerPlan {
        $context->events[] = 'mcp-plan:' . $binding;
        $entry = $context->servers[$binding] ?? [];
        if (!empty($entry['absent'])) {
            throw new McpBindingAbsentException();
        }
        if (!empty($entry['fail'])) {
            throw new \RuntimeException('mcp planner failed');
        }
        $instance = new McpServerBinding(
            (string) ($entry['id'] ?? $id),
            (string) ($entry['binding'] ?? $binding),
            $entry['capabilities'] ?? ['tools.list', 'tools.call'],
            $entry['value'] ?? null,
        );
        $open = null;
        if (empty($entry['omitOpen'])) {
            $open = static function () use ($context, $binding, $entry): object {
                $context->opens++;
                $context->events[] = 'open:' . $binding;
                if (!empty($entry['invalidOpen'])) {
                    return new \stdClass();
                }
                return new class ($context, $binding, $entry) {
                    public function __construct(
                        private readonly LifecycleContext $context,
                        private readonly string $binding,
                        private readonly array $entry,
                    ) {
                    }

                    public function close(): void
                    {
                        $this->context->closes++;
                        $this->context->events[] = 'close:' . $this->binding;
                        if (isset($this->entry['closeBehavior'])) {
                            ($this->entry['closeBehavior'])($this->context);
                        }
                    }
                };
            };
        }
        return new McpServerPlan($instance, $open);
    };
    return new ConfigCandidateBindings($bindings, $planner);
}

function defaultServers(): array
{
    return [
        'calendar.remote.v1' => [],
        'calendar.other.v1' => ['capabilities' => ['tools.list']],
    ];
}

$baseline = lifecycleDocument();
$context = new LifecycleContext();
$context->servers = defaultServers();
$bindings = lifecycleBindings($baseline, $context);
$result = ConfigAssembler::assemble(json_encode($baseline), $bindings, false, null, null, '0.4.0', true);
check($result->isSuccess(), 'successful lifecycle assembly failed: '
    . implode(',', diagKeys($result->diagnostics)));
check($context->opens === 2 && $context->closes === 0, 'owned transports not retained');
$before = count($context->events);
for ($index = 0; $index < 8; $index++) {
    check($result->release() === [], 'release diagnostics should be empty');
}
check($context->closes === 2 && $context->installer->state->extCleanups === 2,
    'owned resources closed wrong number of times');
$tail = array_slice($context->events, $before);
check($tail === [
    'cleanup:memory.vector.v1',
    'cleanup:middleware.pii-redaction.v1',
    'close:calendar.other.v1',
    'close:calendar.remote.v1',
], 'reverse cleanup order mismatch: ' . json_encode($tail));

$borrowed = new LifecycleContext();
$borrowed->servers = defaultServers();
$borrowed->servers['calendar.remote.v1'] = [
    'omitOpen' => true,
    'value' => new class ($borrowed) {
        public function __construct(private readonly LifecycleContext $context)
        {
        }

        public function close(): void
        {
            $this->context->borrowedCloses++;
        }
    },
];
$borrowedDocument = lifecycleDocument();
$borrowedDocument['extensions'] = [];
$borrowedBindings = lifecycleBindings($borrowedDocument, $borrowed);
$borrowedResult = ConfigAssembler::assemble(
    json_encode($borrowedDocument), $borrowedBindings, false, null, null, '0.4.0', true
);
check($borrowedResult->isSuccess(), 'borrowed assembly failed');
check($borrowedResult->release() === [] && $borrowed->opens === 1 && $borrowed->closes === 1
    && $borrowed->borrowedCloses === 0, 'borrowed resource closed or owned resource leaked');

$failureDocument = lifecycleDocument();
$failureTypes = [
    'server', 'identity', 'capability', 'model', 'tool', 'policy',
    'extension-plan', 'extension-verify', 'extension-lifecycle', 'ceiling',
];
foreach ($failureTypes as $failure) {
    $document = $failureDocument;
    if ($failure === 'ceiling') {
        $document['agent']['limits'] = ['maxSteps' => 20];
    }
    $context = new LifecycleContext();
    $context->servers = defaultServers();
    if ($failure === 'server') {
        $context->servers['calendar.other.v1']['absent'] = true;
    } elseif ($failure === 'identity') {
        $context->servers['calendar.other.v1']['id'] = 'wrong.v1';
    } elseif ($failure === 'capability') {
        $context->servers['calendar.other.v1']['capabilities'] = [];
    } elseif ($failure === 'extension-lifecycle') {
        $context->noInstaller = true;
    }
    $bindings = lifecycleBindings($document, $context);
    $base = $bindings->base;
    $state = $base->state;
    if ($failure === 'extension-plan') {
        $context->installer->failPlan = ['memory.vector.v1' => true];
    } elseif ($failure === 'extension-verify') {
        $context->installer->failVerify = ['memory.vector.v1' => true];
    } elseif ($failure === 'model') {
        $base->modelFactory = static fn (): mixed => null;
    } elseif ($failure === 'tool') {
        $base->toolFactory = static fn (string $name): mixed => new HostTool('wrong', static fn (): array => []);
    } elseif ($failure === 'policy') {
        $base->policyFactory = static fn (): mixed => null;
    }
    $options = $failure === 'ceiling' ? null : null;
    $result = ConfigAssembler::assemble(
        json_encode($document),
        $bindings,
        false,
        $failure === 'ceiling' ? 4 : null,
        $options,
        '0.4.0',
        true,
    );
    check(!$result->isSuccess() && $result->diagnostics !== [], 'preflight failure accepted: ' . $failure);
    check($context->opens === 0 && $context->closes === 0, 'transport opened before preflight: ' . $failure);
    check($state->modelFactoryCalls === 0, 'model factory called on preflight failure: ' . $failure);
    check($state->installs === 0 && $state->activates === 0 && $state->extCleanups === 0,
        'extension side effect before preflight: ' . $failure);
}

$partial = new LifecycleContext();
$partial->servers = defaultServers();
$partial->servers['calendar.other.v1']['invalidOpen'] = true;
$partialDocument = lifecycleDocument();
$partialDocument['extensions'] = [];
$partialBindings = lifecycleBindings($partialDocument, $partial);
$partialResult = ConfigAssembler::assemble(
    json_encode($partialDocument), $partialBindings, false, null, null, '0.4.0', true
);
check(!$partialResult->isSuccess(), 'invalid owned open accepted');
check($partialResult->diagnostics[0]['code'] === 'CONFIG_BINDING_UNRESOLVED',
    'primary preparation diagnostic was overwritten');
check($partial->opens === 2 && $partial->closes === 1, 'partial owned open cleanup count');
check(hasDiag($partialResult->diagnostics, 'binding', 'CONFIG_CLEANUP_FAILED'),
    'missing internal cleanup diagnostic');

$cleanupFailure = new LifecycleContext();
$cleanupFailure->servers = defaultServers();
$cleanupFailure->servers['calendar.remote.v1']['closeBehavior'] = static function (): void {
    throw new \RuntimeException('close failed');
};
$cleanupDocument = lifecycleDocument();
$cleanupDocument['extensions'] = [];
$cleanupBindings = lifecycleBindings($cleanupDocument, $cleanupFailure);
$cleanupResult = ConfigAssembler::assemble(
    json_encode($cleanupDocument), $cleanupBindings, false, null, null, '0.4.0', true
);
check($cleanupResult->isSuccess(), 'cleanup failure should surface on release');
$firstCleanup = $cleanupResult->release();
check(hasDiag($firstCleanup, 'binding', 'CONFIG_CLEANUP_FAILED'), 'cleanup failure diagnostic missing');
$secondCleanup = $cleanupResult->release();
check(hasDiag($secondCleanup, 'binding', 'CONFIG_CLEANUP_FAILED'), 'repeated release lost cleanup diagnostic');
check($cleanupFailure->closes === 2, 'cleanup retried an uncertain close');

$timeoutContext = new LifecycleContext();
$timeoutContext->servers = defaultServers();
$timeoutContext->servers['calendar.remote.v1']['closeBehavior'] = static function (): void {
    FiberRuntime::sleep(0.2);
};
$timeoutDocument = lifecycleDocument();
$timeoutDocument['extensions'] = [];
$timeoutBindings = lifecycleBindings($timeoutDocument, $timeoutContext);
$timeoutResult = ConfigAssembler::assemble(
    json_encode($timeoutDocument),
    $timeoutBindings,
    false,
    null,
    new ConfigLifecycleOptions(cleanupTimeout: 0.01),
    '0.4.0',
    true,
);
check($timeoutResult->isSuccess(), 'timeout assembly failed before release');
$timeoutDiagnostics = $timeoutResult->release(0.5);
check(hasDiag($timeoutDiagnostics, 'binding', 'CONFIG_CLEANUP_INCOMPLETE'),
    'bounded cleanup timeout was not reported');
check($timeoutContext->closes === 2, 'bounded cleanup retried uncertain close: '
    . $timeoutContext->closes);

$frozenContext = new LifecycleContext();
$frozenContext->servers = defaultServers();
$frozenDocument = lifecycleDocument();
$frozenDocument['extensions'] = [];
$frozenRaw = json_encode($frozenDocument, JSON_THROW_ON_ERROR);
$frozenBindings = lifecycleBindings($frozenDocument, $frozenContext);
$callCount = 0;
$frozenBindings->base->modelFactory = static function () use (&$callCount): HostModel {
    return new HostModel(static function () use (&$callCount): Response {
        $callCount++;
        if ($callCount === 1) {
            return new Response(Message::assistant('', [new ToolCall('c1', 'catalog.lookup', [])]));
        }
        return new Response(Message::assistant('done'));
    });
};
$frozenResult = ConfigAssembler::assemble($frozenRaw, $frozenBindings, false, null, null, '0.4.0', true);
check($frozenResult->isSuccess(), 'frozen assembly failed');
check($frozenResult->report->revision === hash('sha256', $frozenRaw), 'revision digest mismatch');
$run = $frozenResult->agent()->run(new Session('frozen'), 'go');
check($run->output === 'done', 'frozen tool run failed');
$frozenBindings->base->toolFactory = static function (): mixed {
    throw new \RuntimeException('must not be used after assembly');
};
$frozenResult->release();
$secondBindings = lifecycleBindings($frozenDocument, new LifecycleContext());
$secondBindings->base->modelFactory = $frozenBindings->base->modelFactory;
$secondResult = ConfigAssembler::assemble($frozenRaw, $secondBindings, false, null, null, '0.4.0', true);
check($secondResult->isSuccess() && $secondResult->report->revision === $frozenResult->report->revision,
    'revision digest not stable');
$secondResult->release();

echo "php contract04 lifecycle tests passed\n";
