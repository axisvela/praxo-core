<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigValidator
{
    private const STAGE_ORDER = ['parse' => 0, 'schema' => 1, 'semantics' => 2, 'binding' => 3];

    public static function validateJson(string $json, bool $hostAllowNoPolicy = false): array
    {
        try {
            $document = StrictJson::decodeObject($json);
        } catch (StrictJsonException $error) {
            return [self::diagnostic('parse', $error->errorCode, [], $error->getMessage())];
        }
        return self::validateDocument($document, $hostAllowNoPolicy);
    }

    public static function validateFile(string $path, bool $hostAllowNoPolicy = false): array
    {
        $handle = @fopen($path, 'rb');
        if ($handle === false) {
            return [self::diagnostic('parse', 'CONFIG_JSON_INVALID', [], 'configuration file is not readable')];
        }
        try {
            $data = fread($handle, StrictJson::MAX_BYTES + 1);
            if ($data === false || strlen($data) > StrictJson::MAX_BYTES) {
                return [self::diagnostic('parse', 'CONFIG_JSON_TOO_LARGE', [], 'configuration exceeds the input limit')];
            }
        } finally {
            fclose($handle);
        }
        return self::validateJson($data, $hostAllowNoPolicy);
    }

    public static function validateDocument(\stdClass $document, bool $hostAllowNoPolicy = false): array
    {
        $diagnostics = array_merge(
            ConfigSchema::validate($document),
            self::semantics($document, $hostAllowNoPolicy),
        );
        usort($diagnostics, static function (array $left, array $right): int {
            $leftKey = [
                self::STAGE_ORDER[$left['stage']] ?? 9,
                self::pathKey($left['path']),
                $left['code'],
            ];
            $rightKey = [
                self::STAGE_ORDER[$right['stage']] ?? 9,
                self::pathKey($right['path']),
                $right['code'],
            ];
            return $leftKey <=> $rightKey;
        });
        return array_values($diagnostics);
    }

    private static function semantics(\stdClass $document, bool $hostAllowNoPolicy): array
    {
        $out = [];
        $agent = self::mapping($document->agent ?? null);
        $governance = self::mapping($agent->governance ?? null);
        $policyValue = property_exists($governance, 'policy') ? $governance->policy : null;
        if ($policyValue === null) {
            self::semantic($out, 'CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'], 'policy must be explicitly configured or explicitly opted out');
        }
        $policy = self::mapping($policyValue);
        if (($policy->mode ?? null) === 'none' && !$hostAllowNoPolicy) {
            self::semantic($out, 'CONFIG_POLICY_NOT_PERMITTED', ['agent', 'governance', 'policy', 'mode'], 'no-policy mode requires a trusted host opt-in');
        }
        $policyBinding = $policy->binding ?? null;
        if (is_string($policyBinding) && !self::bindingSafe($policyBinding)) {
            self::semantic($out, 'CONFIG_BINDING_INVALID', ['agent', 'governance', 'policy', 'binding'], 'binding must be a stable identifier, not a URL or path');
        }

        $declarations = [];
        $duplicateNames = [];
        foreach (self::sequence($agent->tools ?? null) as $index => $toolValue) {
            $tool = self::mapping($toolValue);
            $name = $tool->name ?? null;
            if (is_string($name)) {
                if (isset($declarations[$name])) {
                    $duplicateNames[$name] = true;
                } else {
                    $declarations[$name] = $index;
                }
            }
            $binding = $tool->binding ?? null;
            if (is_string($binding) && !self::bindingSafe($binding)) {
                self::semantic($out, 'CONFIG_BINDING_INVALID', ['agent', 'tools', (int) $index, 'binding'], 'binding must be a stable identifier, not a URL or path');
            }
        }
        $duplicates = array_keys($duplicateNames);
        sort($duplicates, SORT_STRING);
        foreach ($duplicates as $name) {
            self::semantic($out, 'CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], 'duplicate tool name');
        }

        $scope = self::mapping($governance->toolScope ?? null);
        if (($scope->mode ?? null) === 'named') {
            foreach (self::sequence($scope->names ?? null) as $index => $name) {
                if (is_string($name) && !array_key_exists($name, $declarations)) {
                    self::semantic($out, 'CONFIG_SCOPE_UNKNOWN_TOOL', ['agent', 'governance', 'toolScope', 'names', (int) $index], 'named scope references an undeclared tool');
                }
            }
        }

        $declaredExtensions = [];
        $duplicateExtensions = [];
        foreach (self::sequence($document->extensions ?? null) as $entryValue) {
            $extensionId = self::mapping($entryValue)->id ?? null;
            if (is_string($extensionId)) {
                if (isset($declaredExtensions[$extensionId])) {
                    $duplicateExtensions[$extensionId] = true;
                } else {
                    $declaredExtensions[$extensionId] = true;
                }
            }
        }
        if ($duplicateExtensions !== []) {
            self::semantic($out, 'CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id');
        }

        $declaredServers = [];
        $duplicateServers = [];
        foreach (self::sequence($document->mcpServers ?? null) as $index => $serverValue) {
            $server = self::mapping($serverValue);
            $serverId = $server->id ?? null;
            if (is_string($serverId)) {
                if (isset($declaredServers[$serverId])) {
                    $duplicateServers[$serverId] = true;
                } else {
                    $declaredServers[$serverId] = true;
                }
            }
            $binding = $server->binding ?? null;
            if (is_string($binding) && $binding !== '' && !self::bindingSafe($binding)) {
                self::semantic($out, 'CONFIG_BINDING_INVALID', ['mcpServers', (int) $index, 'binding'], 'binding must be a stable identifier, not a URL or path');
            }
        }
        if ($duplicateServers !== []) {
            self::semantic($out, 'CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'], 'duplicate MCP server id');
        }
        return $out;
    }

    private static function bindingSafe(string $value): bool
    {
        return $value !== ''
            && !str_starts_with($value, '.')
            && !str_contains($value, '://')
            && !str_contains($value, '/')
            && !str_contains($value, '\\')
            && !str_contains($value, ' ')
            && !str_contains($value, "\t")
            && !str_contains($value, "\n");
    }

    private static function mapping(mixed $value): \stdClass
    {
        return $value instanceof \stdClass ? $value : new \stdClass();
    }

    private static function sequence(mixed $value): array
    {
        return is_array($value) ? $value : [];
    }

    private static function pathKey(array $path): string
    {
        return implode("\x1F", array_map(static fn ($part): string => (string) $part, $path));
    }

    public static function diagnostic(string $stage, string $code, array $path, string $message): array
    {
        return [
            'stage' => $stage,
            'code' => $code,
            'path' => array_values($path),
            'message' => $message,
        ];
    }

    private static function semantic(array &$out, string $code, array $path, string $message): void
    {
        $out[] = self::diagnostic('semantics', $code, $path, $message);
    }
}
