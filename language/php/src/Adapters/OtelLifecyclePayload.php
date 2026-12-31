<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Praxo\Core\Json;

trait OtelLifecyclePayload
{
    private function enqueueMetric(
        string $name,
        string $description,
        string $unit,
        string $kind,
        array $attributes,
        int $timeNanos,
        float $value,
    ): void {
        $point = [
            'attributes' => $attributes,
            'startTimeUnixNano' => (string) $timeNanos,
            'timeUnixNano' => (string) $timeNanos,
        ];
        if ($kind === 'sum') {
            $point['asInt'] = '1';
        } else {
            $point['count'] = '1';
            $point['sum'] = $value;
        }
        $metric = [
            'name' => $name,
            'description' => $description,
            'unit' => $unit,
        ];
        if ($kind === 'sum') {
            $metric['sum'] = [
                'dataPoints' => [$point],
                'aggregationTemporality' => 2,
                'isMonotonic' => true,
            ];
        } else {
            $metric['histogram'] = [
                'dataPoints' => [$point],
                'aggregationTemporality' => 2,
            ];
        }
        $payload = [
            'resourceMetrics' => [[
                'resource' => [
                    'attributes' => [$this->serviceAttribute()],
                ],
                'scopeMetrics' => [[
                    'scope' => ['name' => 'praxo-core'],
                    'metrics' => [$metric],
                ]],
            ]],
        ];
        $this->queue[] = [
            'url' => $this->metricsEndpoint !== ''
                ? $this->metricsEndpoint
                : 'http://127.0.0.1:4318/v1/metrics',
            'headers' => ['content-type' => 'application/json'],
            'body' => Json::encode($payload),
        ];
    }

    private function enqueueSpans(array $span): void
    {
        $payload = [
            'resourceSpans' => [[
                'resource' => [
                    'attributes' => [$this->serviceAttribute()],
                ],
                'scopeSpans' => [[
                    'scope' => ['name' => 'praxo-core'],
                    'spans' => [$span],
                ]],
            ]],
        ];
        $this->queue[] = [
            'url' => $this->endpoint !== ''
                ? $this->endpoint
                : 'http://127.0.0.1:4318/v1/traces',
            'headers' => ['content-type' => 'application/json'],
            'body' => Json::encode($payload),
        ];
    }

    private function serviceAttribute(): array
    {
        return self::attribute(
            'service.name',
            $this->serviceName !== '' ? $this->serviceName : 'praxo-core',
        );
    }
}
