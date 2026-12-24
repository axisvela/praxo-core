<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigSchema
{
    private const SEMVER = '/^[0-9]+\.[0-9]+\.[0-9]+\z/';
    private const ENV_NAME = '/^[A-Za-z_][A-Za-z0-9_]*\z/';
    private const REQUIREMENT = '/^[a-z0-9][a-z0-9.-]*\z/';
    private const EXTENSION_ID = '/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+\z/';
    private const MCP_ID = '/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+\z/';
    private const MAX_INT = 2147483647;

    public static function validate(\stdClass $document): array
    {
        $out = [];
        self::objectFields(
            $document,
            ['apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'],
            ['apiVersion', 'contractVersion', 'agent'],
            [],
            $out,
        );
        if (!property_exists($document, 'apiVersion') || $document->apiVersion !== 'praxo.config/v1') {
            self::add($out, ['apiVersion'], 'unsupported apiVersion');
        }
        $contract = $document->contractVersion ?? null;
        if (!is_string($contract) || preg_match(self::SEMVER, $contract) !== 1) {
            self::add($out, ['contractVersion'], 'contractVersion must be a semantic version');
        }
        if (property_exists($document, 'agent')) {
            self::agent($document->agent, ['agent'], $out);
        }
        if (property_exists($document, 'extensions')) {
            $extensions = $document->extensions;
            if (!is_array($extensions)) {
                self::add($out, ['extensions'], 'extensions must be an array');
            } else {
                foreach ($extensions as $index => $extension) {
                    self::extension($extension, (int) $index, $out);
                }
            }
        }
        if (property_exists($document, 'mcpServers')) {
            $servers = $document->mcpServers;
            if (!is_array($servers)) {
                self::add($out, ['mcpServers'], 'mcpServers must be an array');
            } else {
                foreach ($servers as $index => $server) {
                    self::mcpServer($server, (int) $index, $out);
                }
            }
        }
        return $out;
    }

    private static function agent(mixed $value, array $path, array &$out): void
    {
        $agent = self::objectFields(
            $value,
            ['model', 'governance', 'tools', 'limits', 'requirements'],
            ['model', 'governance'],
            $path,
            $out,
        );
        if ($agent === null) {
            return;
        }
        if (property_exists($agent, 'model')) {
            self::model($agent->model, array_merge($path, ['model']), $out);
        }
        if (property_exists($agent, 'governance')) {
            self::governance($agent->governance, array_merge($path, ['governance']), $out);
        }
        if (property_exists($agent, 'tools')) {
            $tools = $agent->tools;
            if (!is_array($tools)) {
                self::add($out, array_merge($path, ['tools']), 'tools must be an array');
            } else {
                foreach ($tools as $index => $tool) {
                    self::tool($tool, (int) $index, array_merge($path, ['tools']), $out);
                }
            }
        }
        if (property_exists($agent, 'limits')) {
            $limits = self::objectFields($agent->limits, ['maxSteps'], [], array_merge($path, ['limits']), $out);
            if ($limits !== null && property_exists($limits, 'maxSteps')
                && !self::boundedInteger($limits->maxSteps, 1, self::MAX_INT)) {
                self::add($out, array_merge($path, ['limits', 'maxSteps']), 'maxSteps is outside the portable range');
            }
        }
        if (property_exists($agent, 'requirements')) {
            $requirements = $agent->requirements;
            if (!is_array($requirements)) {
                self::add($out, array_merge($path, ['requirements']), 'requirements must be an array');
            } else {
                $seen = [];
                foreach ($requirements as $index => $requirement) {
                    $itemPath = array_merge($path, ['requirements', (int) $index]);
                    if (!is_string($requirement) || preg_match(self::REQUIREMENT, $requirement) !== 1) {
                        self::add($out, $itemPath, 'invalid capability identifier');
                        continue;
                    }
                    if (isset($seen[$requirement])) {
                        self::add($out, $itemPath, 'duplicate capability identifier');
                    }
                    $seen[$requirement] = true;
                }
            }
        }
    }

    private static function model(mixed $value, array $path, array &$out): void
    {
        $model = self::objectFields(
            $value,
            ['adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'],
            ['adapter', 'model'],
            $path,
            $out,
        );
        if ($model === null) {
            return;
        }
        foreach (['adapter', 'model'] as $field) {
            if (property_exists($model, $field)
                && (!is_string($model->{$field}) || $model->{$field} === '')) {
                self::add($out, array_merge($path, [$field]), "{$field} must be a non-empty string");
            }
        }
        if (property_exists($model, 'baseUrl')) {
            $base = $model->baseUrl;
            if (!is_string($base) || preg_match('/^https?:\/\//', $base) !== 1) {
                self::add($out, array_merge($path, ['baseUrl']), 'baseUrl must be an HTTP(S) URI');
            }
        }
        if (property_exists($model, 'credentials')) {
            $credentials = self::objectFields(
                $model->credentials,
                ['apiKeyEnv'],
                ['apiKeyEnv'],
                array_merge($path, ['credentials']),
                $out,
            );
            if ($credentials !== null && property_exists($credentials, 'apiKeyEnv')) {
                $env = $credentials->apiKeyEnv;
                if (!is_string($env) || preg_match(self::ENV_NAME, $env) !== 1) {
                    self::add($out, array_merge($path, ['credentials', 'apiKeyEnv']), 'apiKeyEnv must be an environment variable name');
                }
            }
        }
        if (property_exists($model, 'timeoutMs')
            && !self::boundedInteger($model->timeoutMs, 1, self::MAX_INT)) {
            self::add($out, array_merge($path, ['timeoutMs']), 'timeoutMs is outside the portable range');
        }
    }

    private static function governance(mixed $value, array $path, array &$out): void
    {
        $governance = self::objectFields($value, ['policy', 'toolScope'], ['toolScope'], $path, $out);
        if ($governance === null) {
            return;
        }
        if (property_exists($governance, 'policy')) {
            self::policy($governance->policy, array_merge($path, ['policy']), $out);
        }
        self::toolScope($governance->toolScope ?? null, array_merge($path, ['toolScope']), $out);
    }

    private static function policy(mixed $value, array $path, array &$out): void
    {
        $policy = self::objectFields($value, ['mode', 'binding'], ['mode'], $path, $out);
        if ($policy === null) {
            return;
        }
        $mode = $policy->mode ?? null;
        if (!is_string($mode) || !in_array($mode, ['required', 'none'], true)) {
            self::add($out, array_merge($path, ['mode']), 'unsupported policy mode');
        }
        $isRequired = $mode === 'required';
        $bindingOk = $isRequired
            ? (property_exists($policy, 'binding') && is_string($policy->binding) && $policy->binding !== '')
            : !property_exists($policy, 'binding');
        if (!$bindingOk) {
            self::add($out, array_merge($path, ['binding']), 'policy binding does not match policy mode');
        }
    }

    private static function toolScope(mixed $value, array $path, array &$out): void
    {
        $scope = self::objectFields($value, ['mode', 'names'], ['mode'], $path, $out);
        if ($scope === null) {
            return;
        }
        $mode = $scope->mode ?? null;
        if (!is_string($mode) || !in_array($mode, ['none', 'named', 'all-registered'], true)) {
            self::add($out, array_merge($path, ['mode']), 'unsupported tool scope mode');
        }
        $namesOk = true;
        if ($mode === 'named') {
            $names = property_exists($scope, 'names') ? $scope->names : null;
            $namesOk = is_array($names) && $names !== []
                && self::uniqueValues($names)
                && self::allNonEmptyStrings($names);
        } else {
            $namesOk = !property_exists($scope, 'names');
        }
        if (!$namesOk) {
            self::add($out, array_merge($path, ['names']), 'tool scope names do not match scope mode');
        }
    }

    private static function tool(mixed $value, int $index, array $basePath, array &$out): void
    {
        $path = array_merge($basePath, [$index]);
        $tool = self::objectFields($value, ['name', 'binding'], ['name', 'binding'], $path, $out);
        if ($tool === null) {
            return;
        }
        foreach (['name', 'binding'] as $field) {
            if (property_exists($tool, $field)
                && (!is_string($tool->{$field}) || $tool->{$field} === '')) {
                self::add($out, array_merge($path, [$field]), "{$field} must be a non-empty string");
            }
        }
    }

    private static function extension(mixed $value, int $index, array &$out): void
    {
        $path = ['extensions', $index];
        $extension = self::objectFields($value, ['id', 'required', 'config'], ['id'], $path, $out);
        if ($extension === null) {
            return;
        }
        if (property_exists($extension, 'id')) {
            $id = $extension->id;
            if (!is_string($id) || preg_match(self::EXTENSION_ID, $id) !== 1) {
                self::add($out, array_merge($path, ['id']), 'extension id must be a versioned stable identifier');
            }
        }
        if (property_exists($extension, 'required') && !is_bool($extension->required)) {
            self::add($out, array_merge($path, ['required']), 'required must be a boolean');
        }
        if (property_exists($extension, 'config') && !$extension->config instanceof \stdClass) {
            self::add($out, array_merge($path, ['config']), 'extension config must be a JSON object');
        }
    }

    private static function mcpServer(mixed $value, int $index, array &$out): void
    {
        $path = ['mcpServers', $index];
        $server = self::objectFields(
            $value,
            ['id', 'transport', 'required', 'capabilities', 'binding'],
            ['id', 'transport', 'binding'],
            $path,
            $out,
        );
        if ($server === null) {
            return;
        }
        if (property_exists($server, 'id')) {
            $id = $server->id;
            if (!is_string($id) || preg_match(self::MCP_ID, $id) !== 1) {
                self::add($out, array_merge($path, ['id']), 'MCP server id must be a versioned stable identifier');
            }
        }
        if (property_exists($server, 'transport') && $server->transport !== 'host-bound') {
            self::add($out, array_merge($path, ['transport']), 'only host-bound MCP transport is supported');
        }
        if (property_exists($server, 'required') && !is_bool($server->required)) {
            self::add($out, array_merge($path, ['required']), 'required must be a boolean');
        }
        if (property_exists($server, 'binding')
            && (!is_string($server->binding) || $server->binding === '')) {
            self::add($out, array_merge($path, ['binding']), 'MCP server binding is required');
        }
        if (property_exists($server, 'capabilities')) {
            $capabilities = $server->capabilities;
            if (!is_array($capabilities)) {
                self::add($out, array_merge($path, ['capabilities']), 'capabilities must be an array');
            } else {
                $allowed = ['tools.list', 'tools.call', 'tools.read'];
                foreach ($capabilities as $capIndex => $capability) {
                    if (!is_string($capability) || !in_array($capability, $allowed, true)) {
                        self::add($out, array_merge($path, ['capabilities', (int) $capIndex]), 'unsupported MCP capability');
                    }
                }
                if (!self::uniqueValues($capabilities)) {
                    self::add($out, array_merge($path, ['capabilities']), 'MCP capabilities must be unique');
                }
            }
        }
    }

    private static function objectFields(
        mixed $value,
        array $allowed,
        array $required,
        array $path,
        array &$out,
    ): ?\stdClass {
        if (!$value instanceof \stdClass) {
            self::add($out, $path, 'expected JSON object');
            return null;
        }
        foreach (array_keys(get_object_vars($value)) as $key) {
            if (!in_array((string) $key, $allowed, true)) {
                self::add($out, array_merge($path, [(string) $key]), 'unknown field');
            }
        }
        foreach ($required as $field) {
            if (!property_exists($value, $field)) {
                self::add($out, array_merge($path, [$field]), 'required field is missing');
            }
        }
        return $value;
    }

    private static function boundedInteger(mixed $value, int $min, int $max): bool
    {
        $integer = is_int($value) || (is_float($value) && is_finite($value) && floor($value) === $value);
        return $integer && $value >= $min && $value <= $max;
    }

    private static function allNonEmptyStrings(array $values): bool
    {
        foreach ($values as $value) {
            if (!is_string($value) || $value === '') {
                return false;
            }
        }
        return true;
    }

    private static function uniqueValues(array $values): bool
    {
        $seen = [];
        foreach ($values as $value) {
            $key = (is_int($value) || is_float($value) ? 'n:' : gettype($value) . ':') . json_encode($value);
            if (isset($seen[$key])) {
                return false;
            }
            $seen[$key] = true;
        }
        return true;
    }

    private static function add(array &$out, array $path, string $message): void
    {
        $out[] = [
            'stage' => 'schema',
            'code' => 'CONFIG_SCHEMA_INVALID',
            'path' => array_values($path),
            'message' => $message,
        ];
    }
}
