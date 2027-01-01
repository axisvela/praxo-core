<?php

declare(strict_types=1);

namespace Praxo\LifecycleTests;

use Praxo\Core\Adapters\OtelLegacyProjectionDedup;
use Praxo\Core\Adapters\OtelLifecycle;
use Praxo\Core\Adapters\OtelSpanLink;
use Praxo\Core\Adapters\OtelTraceContext;
use Praxo\Core\Adapters\OtelW3CPropagator;
use Praxo\Core\Event;
use Praxo\Core\EventSink;
use Praxo\Core\LifecycleEvent;
use Praxo\Core\LifecycleKinds;
use Praxo\Core\LifecycleModes;
use Praxo\Core\LifecyclePhases;
use Praxo\Core\PraxoException;

function pair(OtelLifecycle $adapter, string $outcome = 'completed'): void
{
    $adapter->observeLifecycle(new LifecycleEvent(
        kind: LifecycleKinds::RUN, phase: LifecyclePhases::START,
        runId: 'run-private', rootRunId: 'root-private', parentRunId: 'parent-private',
        sessionId: 'session-private', at: 100.0,
    ));
    $adapter->observeLifecycle(new LifecycleEvent(
        kind: LifecycleKinds::RUN, phase: LifecyclePhases::END,
        runId: 'run-private', sessionId: 'session-private', at: 102.0, outcome: $outcome,
    ));
}

function runPropagationTests(): void
{
    $propagator = new OtelW3CPropagator();
    $traceId = str_repeat('a', 32);
    $parentId = str_repeat('b', 16);
    $headers = ['traceparent' => "00-$traceId-$parentId-00", 'tracestate' => 'vendor=state'];
    $context = $propagator->extract(['TraceParent' => $headers['traceparent'],
        'TraceState' => $headers['tracestate'], 'baggage' => 'secret=private']);
    check($context !== null && !$context->sampled(), 'extract unsampled context');
    check($propagator->inject($context) === $headers, 'roundtrip without baggage');
    check($propagator->extract([]) === null, 'absent parent');
    foreach ([
        ['traceparent' => 'invalid'],
        ['traceparent' => '00-' . str_repeat('0', 32) . "-$parentId-01"],
        ['traceparent' => $headers['traceparent'], 'tracestate' => 'vendor=a,vendor=b'],
        ['traceparent' => $headers['traceparent'] . "\r\nbaggage: secret"],
    ] as $invalid) {
        try {
            $propagator->extract($invalid);
            throw new \RuntimeException('expected invalid propagation rejection');
        } catch (PraxoException $error) {
            check($error->praxoCode === 'OTEL_INVALID_TRACEPARENT', 'invalid propagation code');
        }
    }
    try {
        $propagator->inject(new OtelTraceContext('bad', $parentId));
        throw new \RuntimeException('expected invalid injection rejection');
    } catch (PraxoException $error) {
        check($error->praxoCode === 'OTEL_INVALID_TRACEPARENT', 'invalid injection code');
    }
    try {
        new OtelLifecycle(mode: LifecycleModes::LEGACY_EVENT_PROJECTION);
        throw new \RuntimeException('expected invalid mode rejection');
    } catch (PraxoException $error) {
        check($error->praxoCode === 'OTEL_LIFECYCLE_MODE', 'explicit lifecycle mode');
    }

    $link = OtelSpanLink::fromTraceParent("00-$traceId-$parentId-01");
    $capture = new Capture();
    $adapter = new OtelLifecycle(
        transport: $capture, traceparent: $headers['traceparent'], tracestate: $headers['tracestate'],
        includeCorrelationIds: true, links: static fn (): array => [$link, ['traceparent' => 'invalid']],
        metricsEnabled: false,
    );
    pair($adapter, 'unknown');
    $adapter->flush();
    $span = $capture->spans()[0];
    check($span['traceId'] === $traceId && $span['parentSpanId'] === $parentId, 'incoming parent');
    check($span['flags'] === 0 && $span['traceState'] === 'vendor=state', 'incoming flags and state');
    check($span['links'] === [$link->toArray()], 'valid links retained, invalid links dropped');
    check($span['status']['code'] === 0, 'unknown status');
    check($span['startTimeUnixNano'] === '100000000000' && $span['endTimeUnixNano'] === '102000000000',
        'real duration');
    $attrs = attributes($span['attributes']);
    check($attrs['praxo.run.id'] === 'run-private' && $attrs['praxo.root_run.id'] === 'root-private'
        && $attrs['praxo.parent_run.id'] === 'parent-private'
        && $attrs['praxo.session.id'] === 'session-private', 'correlation opt-in');
    check($capture->metrics() === [], 'metrics opt-out');
    $adapter->observeLifecycle(new LifecycleEvent(
        kind: LifecycleKinds::RUN, phase: LifecyclePhases::END, runId: 'missing',
    ));
    check($adapter->pending() === 0, 'unmatched end ignored');

    $capture = new Capture();
    $adapter = new OtelLifecycle(transport: $capture);
    pair($adapter);
    unset($adapter);
    check(count($capture->spans()) === 1, 'destructor flush');

    $inner = new class implements EventSink {
        public array $events = [];

        public function emit(Event $event): void
        {
            $this->events[] = $event;
        }
    };
    $dedup = new OtelLegacyProjectionDedup($inner, skipLifecycleCoveredEvents: true);
    foreach (['run.started', 'run.completed', 'run.failed', 'tool.call'] as $type) {
        $dedup->emit(new Event($type, 's', 'r'));
    }
    $event = new Event('tool.interrupt', 's', 'r', ['name' => 'echo']);
    $dedup->emit($event);
    $dedup->emit($event);
    check(count($inner->events) === 1 && $inner->events[0] === $event, 'legacy coverage and dedup');
    $dedup = new OtelLegacyProjectionDedup($inner, maxSeen: 1);
    $other = new Event('custom.event', 's', 'r');
    $dedup->emit($event);
    $dedup->emit($other);
    $dedup->emit($event);
    check(count($inner->events) === 4, 'bounded dedup eviction');
}
