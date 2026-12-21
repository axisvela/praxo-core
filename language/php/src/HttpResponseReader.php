<?php

declare(strict_types=1);

namespace Praxo\Internal;

use Praxo\Core\PraxoException;

final class HttpResponseReader
{
    public const DEFAULT_LIMIT = 16 * 1024 * 1024;
    public const STREAM_LIMIT = 64 * 1024 * 1024;

    /** @var list<string> */
    private static array $lastHeaders = [];

    public static function read(
        string $url,
        mixed $context,
        int $limit,
        string $errorCode = 'PROVIDER_HTTP',
        string $failureMessage = 'provider request failed',
    ): string {
        $body = @file_get_contents($url, false, $context, 0, $limit + 1);
        self::$lastHeaders = function_exists('http_get_last_response_headers')
            ? (http_get_last_response_headers() ?? [])
            : ($http_response_header ?? []);
        if ($body === false) {
            throw new PraxoException($errorCode, $failureMessage);
        }
        if (strlen($body) > $limit) {
            throw new PraxoException($errorCode, 'response exceeds size limit');
        }
        return $body;
    }

    public static function lastStatusLine(): string
    {
        return self::$lastHeaders[0] ?? '';
    }

    /** @return list<string> */
    public static function lastHeaders(): array
    {
        return self::$lastHeaders;
    }
}
