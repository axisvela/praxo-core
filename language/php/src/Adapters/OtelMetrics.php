<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Praxo\Core\ExecutionMetricLabels;
use Praxo\Core\Json;
use Praxo\Core\PraxoException;
use Praxo\Internal\HttpResponseReader;

final class OtelMetrics
{
    private const MAX_BODY = 512;

    public function __construct(
        private readonly string $endpoint = 'http://127.0.0.1:4318/v1/metrics',
        private readonly string $serviceName = 'praxo-core',
        private $transport = null,
        private readonly int $timeout = 10,
    ) {
    }

    public function recordFailure(array $labels): void
    {
        $bounded = ExecutionMetricLabels::project($labels);
        $nanos = sprintf('%.0f', microtime(true) * 1_000_000_000);
        $attributes = [
            $this->attribute('code', $bounded['code']),
            $this->attribute('category', $bounded['category']),
            $this->attribute('operation', $bounded['operation']),
        ];
        $point = [
            'attributes' => $attributes,
            'startTimeUnixNano' => $nanos,
            'timeUnixNano' => $nanos,
            'asInt' => '1',
        ];
        $metric = [
            'name' => 'praxo.execution.failures',
            'description' => 'Execution failures with bounded classification labels',
            'unit' => '{failure}',
            'sum' => [
                'dataPoints' => [$point],
                'aggregationTemporality' => 2,
                'isMonotonic' => true,
            ],
        ];
        $payload = [
            'resourceMetrics' => [[
                'resource' => [
                    'attributes' => [$this->attribute('service.name', $this->serviceName)],
                ],
                'scopeMetrics' => [[
                    'scope' => ['name' => 'praxo-core'],
                    'metrics' => [$metric],
                ]],
            ]],
        ];
        $body = Json::encode($payload);
        $headers = ['content-type' => 'application/json'];
        $response = $this->transport !== null
            ? ($this->transport)($this->endpoint, $body, $headers)
            : $this->post($body, $headers);
        $status = (int) ($response['status'] ?? 0);
        if ($status >= 200 && $status < 300) {
            return;
        }
        $boundedBody = substr((string) ($response['body'] ?? ''), 0, self::MAX_BODY);
        throw new PraxoException('OTEL_HTTP', "otel: HTTP {$status}: {$boundedBody}");
    }

    private function attribute(string $key, string $value): array
    {
        return ['key' => $key, 'value' => ['stringValue' => $value]];
    }

    private function post(string $body, array $headers): array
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
            $this->endpoint,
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
}
