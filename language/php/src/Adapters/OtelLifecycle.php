<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Praxo\Core\Correlation\Correlation;
use Praxo\Core\Correlation\CorrelationException;
use Praxo\Core\LifecycleEvent;
use Praxo\Core\LifecycleKinds;
use Praxo\Core\LifecycleModes;
use Praxo\Core\LifecycleObserver;
use Praxo\Core\LifecycleOutcomes;
use Praxo\Core\LifecyclePhases;
use Praxo\Core\PraxoException;
use Praxo\Internal\HttpResponseReader;

final class OtelLifecycle implements LifecycleObserver
{
    use OtelLifecyclePayload;

    private const MAX_BODY = 512;

    private array $active = [];
    private array $queue = [];
    private ?OtelTraceContext $incoming = null;
    private string $traceState = '';

    public function __construct(
        private readonly string $endpoint = 'http://127.0.0.1:4318/v1/traces',
        private readonly string $serviceName = 'praxo-core',
        private $transport = null,
        private readonly int $timeout = 10,
        private readonly bool $includeCorrelationIds = false,
        private readonly string $mode = LifecycleModes::LIFECYCLE_V1,
        private readonly string $metricsEndpoint = 'http://127.0.0.1:4318/v1/metrics',
        ?string $traceparent = null,
        ?string $tracestate = null,
        private $links = null,
        private readonly bool $metricsEnabled = true,
    ) {
        if ($mode !== LifecycleModes::LIFECYCLE_V1) {
            throw new PraxoException('OTEL_LIFECYCLE_MODE', 'otel: lifecycle mode must be lifecycle-v1');
        }
        if ($traceparent !== null && $traceparent !== '') {
            $headers = ['traceparent' => $traceparent];
            if ($tracestate !== null && $tracestate !== '') {
                $headers['tracestate'] = $tracestate;
            }
            $this->incoming = (new OtelW3CPropagator())->extract($headers);
            $this->traceState = $this->incoming?->traceState ?? '';
        } elseif ($tracestate !== null && $tracestate !== '') {
            try {
                $state = Correlation::validateTracestate($tracestate);
                $this->traceState = $state === [] ? '' : Correlation::formatTracestate($state);
            } catch (CorrelationException) {
                throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid tracestate');
            }
        }
    }

    public function pending(): int
    {
        return count($this->queue);
    }

    public function flush(): int
    {
        $sent = 0;
        while ($this->queue !== []) {
            $request = array_shift($this->queue);
            try {
                $response = $this->transport !== null
                    ? ($this->transport)($request['url'], $request['body'], $request['headers'])
                    : $this->post($request['url'], $request['body'], $request['headers']);
                $sent++;
            } catch (\Throwable) {
            }
        }
        return $sent;
    }

    public function __destruct()
    {
        try {
            $this->flush();
        } catch (\Throwable) {
        }
    }

    public function observeLifecycle(LifecycleEvent $event): void
    {
        try {
            if ($event->phase === LifecyclePhases::START) {
                $this->start($event);
            } elseif ($event->phase === LifecyclePhases::END) {
                $this->end($event);
            }
        } catch (\Throwable) {
        }
    }

    private function start(LifecycleEvent $event): void
    {
        $key = self::spanKey($event);
        $parent = $this->parentFor($key, $event);
        $traceId = $parent?->traceId ?? $this->newHex(16);
        $parentSpanId = $parent?->spanId;
        $flags = $parent?->flags ?? '01';
        $traceState = $parent?->traceState ?? $this->traceState;
        $spanId = $this->newHex(8);
        $startNanos = $this->nanos($event->at);
        $attributes = [];
        $attributes[] = self::attribute('praxo.lifecycle.kind', $event->kind);
        $attributes[] = self::attribute('praxo.lifecycle.mode', LifecycleModes::LIFECYCLE_V1);
        if ($this->includeCorrelationIds) {
            self::optionalAttribute($attributes, 'praxo.session.id', $event->sessionId);
            self::optionalAttribute($attributes, 'praxo.run.id', $event->runId);
            self::optionalAttribute($attributes, 'praxo.root_run.id', $event->rootRunId);
            self::optionalAttribute($attributes, 'praxo.parent_run.id', $event->parentRunId);
            self::optionalAttribute($attributes, 'praxo.action.id', $event->actionId);
            self::optionalAttribute($attributes, 'praxo.attempt.id', $event->attemptId);
        }
        $span = [
            'traceId' => $traceId,
            'spanId' => $spanId,
            'name' => self::spanName($event->kind),
            'kind' => 1,
            'flags' => (hexdec($flags) & 1) === 1 ? 1 : 0,
            'startTimeUnixNano' => (string) $startNanos,
            'attributes' => $attributes,
        ];
        if ($parentSpanId !== null && $parentSpanId !== '') {
            $span['parentSpanId'] = $parentSpanId;
        }
        if ($traceState !== '') {
            $span['traceState'] = $traceState;
        }
        $links = $this->linksFor($event);
        if ($links !== []) {
            $span['links'] = $links;
        }
        $this->active[$key] = [
            'span' => $span,
            'startNanos' => $startNanos,
            'flags' => $flags,
            'traceState' => $traceState,
            'event' => $event,
        ];
    }

    private function end(LifecycleEvent $event): void
    {
        $key = self::spanKey($event);
        if (!array_key_exists($key, $this->active)) {
            return;
        }
        $active = $this->active[$key];
        unset($this->active[$key]);
        $span = $active['span'];
        $startNanos = $active['startNanos'];
        $endNanos = max($startNanos, $this->nanos($event->at));
        $span['attributes'][] = self::attribute('praxo.outcome', $event->outcome);
        if ($event->error !== null) {
            self::optionalAttribute($span['attributes'], 'praxo.error.code', $event->error->code);
            self::optionalAttribute($span['attributes'], 'praxo.error.category', $event->error->category);
            self::optionalAttribute($span['attributes'], 'praxo.error.operation', $event->error->operation);
        }
        $status = ['code' => self::statusCode($event->outcome)];
        $message = self::statusMessage($event);
        if ($message !== '') {
            $status['message'] = $message;
        }
        $span['endTimeUnixNano'] = (string) $endNanos;
        $span['status'] = $status;
        $this->enqueueSpans($span);
        if ($this->metricsEnabled) {
            $this->recordMetrics($active, $event, $endNanos);
        }
    }

    private function parentFor(string $key, LifecycleEvent $event): ?OtelTraceContext
    {
        if ($event->kind === LifecycleKinds::RUN) {
            return $this->incoming;
        }
        $candidates = [];
        if ($event->kind === LifecycleKinds::MODEL_ATTEMPT) {
            $candidates[] = self::key(
                LifecycleKinds::MODEL_ACTION,
                $event->runId,
                $event->actionId,
                '',
            );
        } elseif ($event->kind === LifecycleKinds::TOOL_ATTEMPT) {
            $candidates[] = self::key(
                LifecycleKinds::TOOL_ACTION,
                $event->runId,
                $event->actionId,
                '',
            );
        } elseif ($event->kind === LifecycleKinds::POLICY) {
            $candidates[] = self::key(
                LifecycleKinds::MODEL_ACTION,
                $event->runId,
                $event->actionId,
                '',
            );
            $candidates[] = self::key(
                LifecycleKinds::TOOL_ACTION,
                $event->runId,
                $event->actionId,
                '',
            );
            $candidates[] = self::key(LifecycleKinds::RUN, $event->runId, '', '');
        } elseif ($event->kind === LifecycleKinds::MODEL_ACTION
            || $event->kind === LifecycleKinds::TOOL_ACTION) {
            $candidates[] = self::key(LifecycleKinds::RUN, $event->runId, '', '');
        }
        foreach ($candidates as $candidate) {
            if (!array_key_exists($candidate, $this->active)) {
                continue;
            }
            $active = $this->active[$candidate];
            $span = $active['span'];
            return new OtelTraceContext(
                $span['traceId'],
                $span['spanId'],
                $active['flags'],
                $active['traceState'] !== '' ? $active['traceState'] : null,
            );
        }
        return null;
    }

    private function linksFor(LifecycleEvent $event): array
    {
        if (!is_callable($this->links)) {
            return [];
        }
        try {
            $items = ($this->links)($event);
        } catch (\Throwable) {
            return [];
        }
        if (!is_array($items)) {
            return [];
        }
        $links = [];
        foreach ($items as $item) {
            try {
                if ($item instanceof OtelSpanLink) {
                    $link = $item;
                } elseif (is_array($item) && isset($item['traceparent'])) {
                    $link = OtelSpanLink::fromTraceParent(
                        (string) $item['traceparent'],
                        isset($item['tracestate']) ? (string) $item['tracestate'] : null,
                    );
                } elseif (is_array($item) && isset($item['traceId'], $item['spanId'])) {
                    $link = new OtelSpanLink(
                        (string) $item['traceId'],
                        (string) $item['spanId'],
                        (bool) ($item['sampled'] ?? false),
                    );
                } else {
                    continue;
                }
                if (!self::isHex($link->traceId, 32) || !self::isHex($link->spanId, 16)) {
                    continue;
                }
                $links[] = $link->toArray();
            } catch (\Throwable) {
            }
        }
        return $links;
    }

    private function recordMetrics(array $active, LifecycleEvent $event, int $endNanos): void
    {
        if ($event->kind === LifecycleKinds::RUN) {
            $attributes = $this->metricAttributes($event, true);
            $this->enqueueMetric(
                'praxo.execution.runs',
                'Execution runs with bounded outcome labels',
                '{run}',
                'sum',
                $attributes,
                $endNanos,
                1.0,
            );
            $elapsed = max(0.0, ($endNanos - $active['startNanos']) / 1_000_000_000.0);
            $this->enqueueMetric(
                'praxo.execution.run.duration',
                'Execution run duration in seconds',
                's',
                'histogram',
                $attributes,
                $endNanos,
                $elapsed,
            );
            return;
        }
        if ($event->kind === LifecycleKinds::MODEL_ATTEMPT
            || $event->kind === LifecycleKinds::TOOL_ATTEMPT) {
            $attributes = [
                self::attribute('kind', $event->kind),
                self::attribute('outcome', $event->outcome),
            ];
            $this->enqueueMetric(
                'praxo.execution.attempts',
                'Execution attempts with bounded kind and outcome labels',
                '{attempt}',
                'sum',
                $attributes,
                $endNanos,
                1.0,
            );
        }
    }

    private function metricAttributes(LifecycleEvent $event, bool $includeError): array
    {
        $attributes = [self::attribute('outcome', $event->outcome)];
        if ($includeError && $event->error !== null) {
            self::optionalAttribute($attributes, 'code', $event->error->code);
            self::optionalAttribute($attributes, 'category', $event->error->category);
            self::optionalAttribute($attributes, 'operation', $event->error->operation);
        }
        return $attributes;
    }

    private static function serviceNameFallback(): string
    {
        return 'praxo-core';
    }

    private function post(string $url, string $body, array $headers): array
    {
        $headerLines = '';
        foreach ($headers as $name => $value) {
            $headerLines .= $name . ': ' . $value . "\r\n";
        }
        $context = stream_context_create([
            'http' => [
                'method' => 'POST',
                'header' => $headerLines,
                'content' => $body,
                'timeout' => $this->timeout,
                'ignore_errors' => true,
                'follow_location' => 0,
                'max_redirects' => 0,
            ],
        ]);
        $responseBody = HttpResponseReader::read(
            $url,
            $context,
            HttpResponseReader::DEFAULT_LIMIT,
            'OTEL_HTTP',
            'otel: request failed',
        );
        $statusLine = HttpResponseReader::lastStatusLine();
        $status = preg_match('/\s(\d{3})\s/', $statusLine, $matches) === 1
            ? (int) $matches[1] : 0;
        return ['status' => $status, 'body' => $responseBody];
    }

    private static function spanKey(LifecycleEvent $event): string
    {
        $actionId = $event->actionId;
        $attemptId = $event->attemptId;
        if ($event->kind === LifecycleKinds::RUN) {
            $actionId = '';
            $attemptId = '';
        } elseif ($event->kind === LifecycleKinds::MODEL_ACTION
            || $event->kind === LifecycleKinds::TOOL_ACTION) {
            $attemptId = '';
        }
        return self::key($event->kind, $event->runId, $actionId, $attemptId);
    }

    private static function key(string $kind, string $runId, string $actionId, string $attemptId): string
    {
        return $kind . "\0" . $runId . "\0" . $actionId . "\0" . $attemptId;
    }

    private static function spanName(string $kind): string
    {
        return match ($kind) {
            LifecycleKinds::RUN => 'agent.run',
            LifecycleKinds::POLICY => 'policy.evaluate',
            LifecycleKinds::MODEL_ACTION => 'model.generate',
            LifecycleKinds::MODEL_ATTEMPT => 'model.attempt',
            LifecycleKinds::TOOL_ACTION => 'tool.invoke',
            LifecycleKinds::TOOL_ATTEMPT => 'tool.attempt',
            default => 'execution.unknown',
        };
    }

    private static function statusCode(string $outcome): int
    {
        return match ($outcome) {
            LifecycleOutcomes::COMPLETED => 1,
            LifecycleOutcomes::FAILED, LifecycleOutcomes::TIMEOUT, LifecycleOutcomes::CANCELLED => 2,
            default => 0,
        };
    }

    private static function statusMessage(LifecycleEvent $event): string
    {
        if ($event->outcome === LifecycleOutcomes::CANCELLED) {
            return 'AGENT_CANCELLED';
        }
        if ($event->outcome === LifecycleOutcomes::FAILED
            || $event->outcome === LifecycleOutcomes::TIMEOUT) {
            if ($event->error !== null && $event->error->code !== '') {
                return $event->error->code;
            }
            return $event->outcome === LifecycleOutcomes::TIMEOUT
                ? 'AGENT_DEADLINE_EXCEEDED'
                : 'EXECUTION_FAILED';
        }
        return '';
    }

    private static function attribute(string $key, string $value): array
    {
        return ['key' => $key, 'value' => ['stringValue' => $value]];
    }

    private static function optionalAttribute(array &$attributes, string $key, string $value): void
    {
        if ($value !== '') {
            $attributes[] = self::attribute($key, $value);
        }
    }

    private function newHex(int $bytes): string
    {
        do {
            $value = bin2hex(random_bytes($bytes));
        } while (trim($value, '0') === '');
        return $value;
    }

    private function nanos(float $at): int
    {
        return (int) round($at * 1_000_000_000);
    }

    private static function isHex(string $value, int $length): bool
    {
        return strlen($value) === $length
            && preg_match('/^[0-9a-f]+$/D', $value) === 1
            && trim($value, '0') !== '';
    }
}
