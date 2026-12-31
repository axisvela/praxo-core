<?php

declare(strict_types=1);

namespace Praxo\LifecycleTests;

require_once __DIR__ . '/../src/autoload.php';

use Praxo\Core\Adapters\OtelLifecycle;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\Decision;
use Praxo\Core\FuncTool;
use Praxo\Core\LifecycleEvent;
use Praxo\Core\LifecycleKinds;
use Praxo\Core\LifecycleObserver;
use Praxo\Core\LifecyclePhases;
use Praxo\Core\Message;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Action;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;

function check(bool $condition, string $message): void
{
    if (!$condition) {
        throw new \RuntimeException('PHP lifecycle: ' . $message);
    }
}

final class Capture
{
    public array $requests = [];

    public function __invoke(string $url, string $body, array $headers): array
    {
        check($headers === ['content-type' => 'application/json'], 'transport headers');
        $this->requests[] = ['url' => $url, 'payload' => json_decode($body, true, 512, JSON_THROW_ON_ERROR)];
        return ['status' => 200, 'body' => ''];
    }

    public function spans(): array
    {
        $spans = [];
        foreach ($this->requests as $request) {
            foreach ($request['payload']['resourceSpans'] ?? [] as $resource) {
                foreach ($resource['scopeSpans'] as $scope) {
                    array_push($spans, ...$scope['spans']);
                }
            }
        }
        return $spans;
    }

    public function metrics(): array
    {
        $metrics = [];
        foreach ($this->requests as $request) {
            foreach ($request['payload']['resourceMetrics'] ?? [] as $resource) {
                foreach ($resource['scopeMetrics'] as $scope) {
                    array_push($metrics, ...$scope['metrics']);
                }
            }
        }
        return $metrics;
    }
}

function attributes(array $items): array
{
    $result = [];
    foreach ($items as $item) {
        $result[$item['key']] = $item['value']['stringValue'];
    }
    return $result;
}

final class ScriptModel implements Model
{
    private int $calls = 0;

    public function __construct(private readonly ?\Throwable $error = null)
    {
    }

    public function generate(Request $request): Response
    {
        if ($this->error !== null) {
            throw $this->error;
        }
        if ($this->calls++ === 0) {
            return new Response(Message::assistant('', [
                new ToolCall('call-private', 'echo', ['text' => 'argument-private']),
            ]));
        }
        return new Response(Message::assistant('result-private'));
    }
}

function options(mixed $observer, bool $allow = true, ?\Throwable $error = null): AgentOptions
{
    $options = new AgentOptions(new ScriptModel($error));
    $options->tools = new ToolRegistry();
    $options->tools->register(new FuncTool('echo', 'Echo', static fn (array $args): string => $args['text']));
    $options->allowedTools = ['echo'];
    $options->policy = new class ($allow) implements PolicyHook {
        public function __construct(private readonly bool $allow)
        {
        }

        public function authorize(Action $action): Decision
        {
            return new Decision($this->allow, 'decision-private');
        }
    };
    $options->lifecycle = $observer;
    return $options;
}

function runLifecycleOtelTests(): void
{
    $events = [];
    $capture = new Capture();
    $adapter = new OtelLifecycle(transport: $capture);
    $observer = static function (LifecycleEvent $event) use (&$events, $adapter): void {
        $events[] = $event;
        $adapter->observeLifecycle($event);
    };
    $result = (new Agent(options($observer)))->run(new Session('session-private'), 'prompt-private');
    check($result->output === 'result-private', 'successful execution');
    check($capture->requests === [] && $adapter->pending() > 0, 'observer performs no transport IO');
    $pending = $adapter->pending();
    check($adapter->flush() === $pending && $adapter->pending() === 0, 'explicit flush drains queue');
    check($adapter->flush() === 0, 'empty flush');

    $starts = [];
    $ends = [];
    foreach ($events as $event) {
        $key = implode('|', [$event->kind, $event->runId, $event->actionId, $event->attemptId]);
        check($event->runId === $result->runId && $event->rootRunId === $result->runId, 'event correlation');
        if ($event->phase === LifecyclePhases::START) {
            check(!isset($starts[$key]), 'unique start');
            $starts[$key] = $event;
        } else {
            check(isset($starts[$key]) && !isset($ends[$key]), 'one terminal per start');
            check($event->outcome === 'completed' && $event->error === null, 'success outcome');
            check($event->at >= $starts[$key]->at, 'ordered timestamps');
            $ends[$key] = $event;
        }
    }
    check(count($starts) === count($ends), 'balanced lifecycle');
    $spans = $capture->spans();
    check(count($spans) === count($starts), 'one span per lifecycle pair');
    $byId = [];
    $byName = [];
    foreach ($spans as $span) {
        check(preg_match('/^[0-9a-f]{32}$/D', $span['traceId']) === 1, 'trace id shape');
        check(preg_match('/^[0-9a-f]{16}$/D', $span['spanId']) === 1, 'span id shape');
        check(!isset($byId[$span['spanId']]), 'unique span ids');
        check((int) $span['endTimeUnixNano'] >= (int) $span['startTimeUnixNano'], 'span timing');
        check($span['status']['code'] === 1, 'OK span');
        $byId[$span['spanId']] = $span;
        $byName[$span['name']][] = $span;
    }
    foreach (['agent.run' => 1, 'model.generate' => 2, 'model.attempt' => 2,
        'tool.invoke' => 1, 'tool.attempt' => 1, 'policy.evaluate' => 3] as $name => $count) {
        check(count($byName[$name] ?? []) === $count, 'span count ' . $name);
    }
    $root = $byName['agent.run'][0];
    check(!isset($root['parentSpanId']), 'local run is root');
    foreach ($spans as $span) {
        check($span['traceId'] === $root['traceId'], 'shared trace');
        if ($span['name'] === 'agent.run') {
            continue;
        }
        $parent = $byId[$span['parentSpanId']] ?? null;
        check($parent !== null, 'existing parent');
        $expected = match ($span['name']) {
            'model.attempt' => ['model.generate'],
            'tool.attempt' => ['tool.invoke'],
            'policy.evaluate' => ['model.generate', 'tool.invoke'],
            default => ['agent.run'],
        };
        check(in_array($parent['name'], $expected, true), 'parent topology ' . $span['name']);
    }
    $metricCounts = [];
    foreach ($capture->metrics() as $metric) {
        $metricCounts[$metric['name']] = ($metricCounts[$metric['name']] ?? 0) + 1;
        $point = ($metric['sum'] ?? $metric['histogram'])['dataPoints'][0];
        $labels = attributes($point['attributes']);
        check(array_diff(array_keys($labels), ['kind', 'outcome', 'code', 'category', 'operation']) === [],
            'bounded metric keys');
        if ($metric['name'] === 'praxo.execution.run.duration') {
            check($metric['histogram']['aggregationTemporality'] === 2, 'histogram temporality');
            check($point['count'] === '1' && $point['sum'] >= 0, 'duration histogram');
        } else {
            check($metric['sum']['isMonotonic'] && $point['asInt'] === '1', 'monotonic counter');
        }
    }
    check($metricCounts === ['praxo.execution.attempts' => 3,
        'praxo.execution.runs' => 1, 'praxo.execution.run.duration' => 1], 'lifecycle metrics, no legacy failure');
    $serialized = json_encode($capture->requests, JSON_THROW_ON_ERROR);
    foreach (['session-private', $result->runId, 'prompt-private', 'argument-private',
        'result-private', 'decision-private', 'call-private'] as $private) {
        check(!str_contains($serialized, $private), 'privacy default ' . $private);
    }

    foreach ([
        [false, null, 'policy-denied', 'AGENT_POLICY_DENIED', 0],
        [true, new PraxoException('AGENT_MODEL_FAILED', 'provider-body-private'), 'failed', 'AGENT_MODEL_FAILED', 2],
        [true, new PraxoException('AGENT_CANCELLED', 'cancel-private'), 'cancelled', 'AGENT_CANCELLED', 2],
        [true, new PraxoException('AGENT_DEADLINE_EXCEEDED', 'deadline-private'), 'timeout', 'AGENT_DEADLINE_EXCEEDED', 2],
    ] as [$allow, $error, $outcome, $code, $status]) {
        $capture = new Capture();
        $adapter = new OtelLifecycle(transport: $capture);
        try {
            (new Agent(options($adapter, $allow, $error)))->run(new Session('session-private'), 'prompt-private');
            throw new \RuntimeException('expected execution failure');
        } catch (PraxoException $caught) {
            check($caught->praxoCode === $code, 'primary error unchanged');
        }
        $adapter->flush();
        $run = array_values(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'agent.run'))[0];
        $attrs = attributes($run['attributes']);
        check($attrs['praxo.outcome'] === $outcome && $attrs['praxo.error.code'] === $code, 'failure classification');
        check($run['status']['code'] === $status, 'failure status');
        check(!str_contains(json_encode($capture->requests), 'private'), 'failure privacy');
        if (!$allow) {
            check(count(array_filter($capture->spans(), static fn (array $s): bool => $s['name'] === 'model.attempt')) === 0,
                'denied model is not attempted');
        }
    }

    $throwing = new class implements LifecycleObserver {
        public function observeLifecycle(LifecycleEvent $event): void
        {
            throw new \RuntimeException('observer unavailable');
        }
    };
    check((new Agent(options($throwing)))->run(new Session('s'), 'p')->output === 'result-private',
        'observer failure does not change result');
    $adapter = new OtelLifecycle(transport: static function (): never {
        throw new \RuntimeException('collector unavailable');
    });
    check((new Agent(options($adapter)))->run(new Session('s'), 'p')->output === 'result-private',
        'export failure does not change result');
    check($adapter->flush() === 0 && $adapter->pending() === 0, 'throwing exporter drains without retry');

    require_once __DIR__ . '/lifecycle_otel_propagation.php';
    runPropagationTests();
    require_once __DIR__ . '/lifecycle_tool_paths.php';
    runToolPathTests();
    echo "PHP lifecycle OTLP tests passed\n";
}

if (realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
    runLifecycleOtelTests();
}
