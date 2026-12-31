<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Praxo\Core\Correlation\Correlation;
use Praxo\Core\Correlation\CorrelationException;
use Praxo\Core\PraxoException;

final class OtelTraceContext
{
    public function __construct(
        public readonly string $traceId,
        public readonly string $spanId,
        public readonly string $flags = '01',
        public readonly ?string $traceState = null,
    ) {
    }

    public function sampled(): bool
    {
        return (hexdec($this->flags) & 1) === 1;
    }
}

final class OtelSpanLink
{
    public function __construct(
        public readonly string $traceId,
        public readonly string $spanId,
        public readonly bool $sampled = false,
    ) {
    }

    public static function fromTraceParent(string $traceParent, ?string $traceState = null): self
    {
        $headers = ['traceparent' => $traceParent];
        if ($traceState !== null && $traceState !== '') {
            $headers['tracestate'] = $traceState;
        }
        $context = (new OtelW3CPropagator())->extract($headers);
        if ($context === null) {
            throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid traceparent');
        }
        return new self($context->traceId, $context->spanId, $context->sampled());
    }

    public function toArray(): array
    {
        return [
            'traceId' => $this->traceId,
            'spanId' => $this->spanId,
            'flags' => $this->sampled ? 1 : 0,
        ];
    }
}

final class OtelW3CPropagator
{
    public function inject(OtelTraceContext $context): array
    {
        try {
            $traceParent = Correlation::formatTraceparent(
                $context->traceId,
                $context->spanId,
                $context->flags,
            );
        } catch (CorrelationException) {
            throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid trace context');
        }
        $headers = ['traceparent' => $traceParent];
        if ($context->traceState !== null && $context->traceState !== '') {
            try {
                $state = Correlation::validateTracestate($context->traceState);
                $normalized = $state === [] ? '' : Correlation::formatTracestate($state);
                if ($normalized !== '') {
                    $headers['tracestate'] = $normalized;
                }
            } catch (CorrelationException) {
                throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid tracestate');
            }
        }
        return $headers;
    }

    public function extract(array $headers): ?OtelTraceContext
    {
        $traceParent = null;
        $traceState = null;
        $hasTraceParent = false;
        $hasTraceState = false;
        foreach ($headers as $key => $value) {
            if (!is_string($key) || !is_string($value)) {
                throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid headers');
            }
            if (preg_match('/[\x00-\x1f\x7f]/', $value) === 1) {
                throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid headers');
            }
            $lowered = strtolower($key);
            if ($lowered === 'traceparent') {
                $traceParent = $value;
                $hasTraceParent = true;
            } elseif ($lowered === 'tracestate') {
                $traceState = $value;
                $hasTraceState = true;
            }
        }
        try {
            $state = $hasTraceState ? Correlation::validateTracestate($traceState) : [];
            if (!$hasTraceParent) {
                return null;
            }
            $parsed = Correlation::validateTraceparent($traceParent);
        } catch (CorrelationException) {
            throw new PraxoException('OTEL_INVALID_TRACEPARENT', 'otel: invalid traceparent');
        }
        $normalized = $state === [] ? null : Correlation::formatTracestate($state);
        return new OtelTraceContext(
            $parsed['traceId'],
            $parsed['spanId'],
            $parsed['flags'],
            $normalized,
        );
    }
}
