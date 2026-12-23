<?php

declare(strict_types=1);

namespace Praxo\Core;

interface PortableConfigBindings
{
    public function model(string $adapter, string $name): Model;

    public function tool(string $name, string $binding): Tool;

    public function policy(string $binding): ?PolicyHook;

    public function supportsCapability(string $id): bool;

    public function supportsExtension(string $id): bool;

    public function extension(string $id, \stdClass $config): void;
}

final class PortableConfigException extends \RuntimeException
{
    /** @var list<array{stage: string, code: string, path: list<string>, message: string}> */
    public readonly array $diagnostics;

    public function __construct(array $diagnostics)
    {
        parent::__construct(implode('; ', array_map(
            static fn (array $item): string => $item['code'],
            $diagnostics,
        )));
        $this->diagnostics = $diagnostics;
    }
}

final class PortableConfigMCPServerBinding
{
    /** @param list<string> $capabilities */
    public function __construct(
        public readonly string $id,
        public readonly string $binding,
        public readonly array $capabilities = [],
    ) {
    }
}

final class PortableConfigLoadResult
{
    /**
     * @param list<string> $extensions
     * @param list<string> $skippedExtensions
     * @param list<string> $mcpServers
     * @param list<string> $skippedMcpServers
     */
    public function __construct(
        public readonly Agent $agent,
        public readonly array $extensions,
        public readonly array $skippedExtensions,
        public readonly array $mcpServers = [],
        public readonly array $skippedMcpServers = [],
    ) {
    }
}

/**
 * Experimental portable-configuration loader. Not loaded by autoload.php and not
 * part of the declared public API snapshot.
 */
final class PortableConfig
{
    private const API_VERSION = 'praxo.config/v1';
    private const MAX_PORTABLE_INT = 2147483647;
    private const MAX_INPUT_BYTES = 1048576;
    private const MAX_DEPTH = 64;

    private static function semver(): string
    {
        return '/^[0-9]+\.[0-9]+\.[0-9]+$/D';
    }

    private static function envName(): string
    {
        return '/^[A-Za-z_][A-Za-z0-9_]*$/D';
    }

    private static function requirement(): string
    {
        return '/^[a-z0-9][a-z0-9.-]*$/D';
    }

    private static function extensionId(): string
    {
        return '/^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$/D';
    }

    public static function validate(string $data, bool $allowNoPolicy = false): array
    {
        try {
            $document = self::parse($data);
        } catch (PortableConfigException $error) {
            return $error->diagnostics;
        }
        $out = array_merge(self::schema($document), self::semantics($document, $allowNoPolicy));
        usort($out, static fn (array $left, array $right): int => [
            self::stageOrder($left['stage']),
            implode('.', $left['path']),
            $left['code'],
        ] <=> [
            self::stageOrder($right['stage']),
            implode('.', $right['path']),
            $right['code'],
        ]);
        return $out;
    }

    public static function validateFile(string $path, bool $allowNoPolicy = false): array
    {
        $size = @filesize($path);
        if ($size !== false && $size > self::MAX_INPUT_BYTES) {
            return [[
                'stage' => 'parse',
                'code' => 'CONFIG_JSON_TOO_LARGE',
                'path' => [],
                'message' => 'configuration exceeds the input limit',
            ]];
        }
        return self::validate((string) file_get_contents($path), $allowNoPolicy);
    }

    public static function load(
        string $data,
        PortableConfigBindings $bindings,
        bool $allowNoPolicy = false,
        ?int $maxStepsCeiling = null,
    ): PortableConfigLoadResult {
        $diagnostics = self::validate($data, $allowNoPolicy);
        if ($diagnostics !== []) {
            throw new PortableConfigException($diagnostics);
        }
        $document = self::parse($data);
        $agentSpec = $document->agent;
        $extensions = [];
        $skippedExtensions = [];
        $pendingExtensions = [];
        $mcpServers = [];
        $skippedMcpServers = [];

        foreach (self::field($document, 'mcpServers', []) as $index => $server) {
            $id = self::string(self::field($server, 'id'));
            $binding = self::string(self::field($server, 'binding'));
            $required = self::bool(self::field($server, 'required'), true);
            $instance = method_exists($bindings, 'mcpServer')
                ? $bindings->mcpServer($id ?? '', $binding ?? '')
                : null;
            $matched = $instance instanceof PortableConfigMCPServerBinding
                && $instance->id === $id
                && $instance->binding === $binding;
            if (!$matched) {
                if ($required) {
                    throw self::bindingFailure('CONFIG_BINDING_UNRESOLVED',
                        ['mcpServers', (string) $index],
                        'MCP server binding is not supplied by the host');
                }
                $skippedMcpServers[] = $id;
                continue;
            }
            $missingCapability = null;
            foreach (self::field($server, 'capabilities', []) as $capability) {
                if (!in_array($capability, $instance->capabilities, true)) {
                    $missingCapability = $capability;
                    break;
                }
            }
            if ($missingCapability !== null) {
                if ($required) {
                    throw self::bindingFailure('CONFIG_BINDING_UNRESOLVED',
                        ['mcpServers', (string) $index, 'capabilities'],
                        'MCP server capability is not supplied by the host');
                }
                $skippedMcpServers[] = $id;
                continue;
            }
            $mcpServers[] = $id;
        }

        foreach (self::field($agentSpec, 'requirements', []) as $requirement) {
            if (!is_string($requirement) || !$bindings->supportsCapability($requirement)) {
                throw self::failure('CONFIG_CAPABILITY_UNSUPPORTED', ['agent', 'requirements'],
                    'mandatory capability is not supported by the selected implementation');
            }
        }
        foreach (self::field($document, 'extensions', []) as $extension) {
            $id = self::string(self::field($extension, 'id'));
            $required = self::bool(self::field($extension, 'required'), true);
            if (!$bindings->supportsExtension($id)) {
                if ($required) {
                    throw self::failure('CONFIG_EXTENSION_UNSUPPORTED', ['extensions'],
                        'required extension is not supported by the selected implementation');
                }
                $skippedExtensions[] = $id;
                continue;
            }
            $config = self::field($extension, 'config');
            $pendingExtensions[] = [$id, $config instanceof \stdClass ? $config : new \stdClass()];
        }

        $modelSpec = $agentSpec->model;
        $model = $bindings->model(
            self::string(self::field($modelSpec, 'adapter')),
            self::string(self::field($modelSpec, 'model')),
        );
        $registry = new ToolRegistry();
        foreach (self::field($agentSpec, 'tools', []) as $item) {
            $name = self::string(self::field($item, 'name'));
            $tool = $bindings->tool($name, self::string(self::field($item, 'binding')));
            if ($tool->name() !== $name) {
                throw self::failure('CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'],
                    'declared tool binding is not supplied by the host');
            }
            $registry->register($tool);
        }

        $governance = $agentSpec->governance;
        $policySpec = self::field($governance, 'policy');
        $policy = null;
        if ($policySpec instanceof \stdClass && self::string(self::field($policySpec, 'mode')) === 'required') {
            $policy = $bindings->policy(self::string(self::field($policySpec, 'binding')));
            if ($policy === null) {
                throw self::failure('CONFIG_BINDING_UNRESOLVED', ['agent', 'governance', 'policy'],
                    'policy binding is not supplied by the host');
            }
        }
        $allowWithoutPolicy = $policySpec instanceof \stdClass
            && self::string(self::field($policySpec, 'mode')) === 'none';

        $options = new AgentOptions($model);
        $options->tools = $registry;
        $options->policy = $policy;
        $scope = self::field($governance, 'toolScope');
        $mode = self::string(self::field($scope, 'mode'));
        $allRegistered = false;
        $toolScope = null;
        if ($mode === 'none') {
            $toolScope = [];
        } elseif ($mode === 'named') {
            $toolScope = array_map(
                static fn (mixed $name): string => (string) $name,
                self::field($scope, 'names', []),
            );
        } else {
            $allRegistered = true;
        }
        $limit = self::field(self::field($agentSpec, 'limits'), 'maxSteps');
        $effectiveMaxSteps = is_int($limit) ? $limit : 8;
        if ($maxStepsCeiling !== null && $effectiveMaxSteps > $maxStepsCeiling) {
            throw self::failure('CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'],
                'maxSteps exceeds the host ceiling');
        }
        $options->maxSteps = $effectiveMaxSteps;
        $controls = new ExecutionControls($toolScope, $allowWithoutPolicy, $allRegistered);
        try {
            $agent = new Agent($options, $controls);
        } catch (\Throwable $error) {
            throw self::failure('CONFIG_ASSEMBLY_FAILED', ['agent'],
                'governed assembly rejected the resolved configuration');
        }
        foreach ($pendingExtensions as [$id, $config]) {
            try {
                $bindings->extension($id, $config);
            } catch (\Throwable $error) {
                throw self::failure('CONFIG_EXTENSION_UNRESOLVED', ['extensions'],
                    'extension binding is not supplied by the host');
            }
            $extensions[] = $id;
        }
        return new PortableConfigLoadResult(
            $agent,
            $extensions,
            $skippedExtensions,
            $mcpServers,
            $skippedMcpServers,
        );
    }

    private static function parse(string $data): \stdClass
    {
        if (strlen($data) > self::MAX_INPUT_BYTES) {
            throw self::parseError('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit');
        }
        if (preg_match('//u', $data) !== 1) {
            throw self::parseError('CONFIG_JSON_INVALID_UTF8', 'input is not valid UTF-8');
        }
        $scan = self::scan($data);
        if ($scan === 'duplicate') {
            throw self::parseError('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key');
        }
        if ($scan === 'trailing') {
            throw self::parseError('CONFIG_JSON_TRAILING', 'trailing data after the JSON object');
        }
        try {
            $decoded = json_decode($data, false, self::MAX_DEPTH, JSON_THROW_ON_ERROR);
        } catch (\JsonException $error) {
            $code = match ($error->getCode()) {
                JSON_ERROR_DEPTH => 'CONFIG_JSON_TOO_DEEP',
                JSON_ERROR_UTF8 => 'CONFIG_JSON_INVALID_UTF8',
                default => 'CONFIG_JSON_INVALID',
            };
            throw self::parseError($code, 'configuration is not valid JSON');
        }
        if (!$decoded instanceof \stdClass) {
            throw self::parseError('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object');
        }
        return $decoded;
    }

    private static function scan(string $text): string
    {
        $stack = [];
        $index = 0;
        $length = strlen($text);
        $finished = false;
        while ($index < $length) {
            $character = $text[$index];
            if ($finished) {
                if (!ctype_space($character)) {
                    return 'trailing';
                }
                $index++;
                continue;
            }
            if ($character === '"') {
                $start = $index;
                $end = $index + 1;
                while ($end < $length) {
                    if ($text[$end] === '\\') {
                        $end += 2;
                        continue;
                    }
                    if ($text[$end] === '"') {
                        break;
                    }
                    $end++;
                }
                if ($end >= $length) {
                    return 'ok';
                }
                $raw = substr($text, $start, $end - $start + 1);
                $decoded = json_decode($raw);
                if (!is_string($decoded)) {
                    return 'ok';
                }
                $index = $end + 1;
                $top = count($stack) - 1;
                if ($top >= 0 && $stack[$top]['object'] && $stack[$top]['expect']) {
                    $next = $index;
                    while ($next < $length && ctype_space($text[$next])) {
                        $next++;
                    }
                    if ($next < $length && $text[$next] === ':') {
                        if (isset($stack[$top]['keys'][$decoded])) {
                            return 'duplicate';
                        }
                        $stack[$top]['keys'][$decoded] = true;
                        $stack[$top]['expect'] = false;
                    }
                }
                continue;
            }
            switch ($character) {
                case '{':
                    $stack[] = ['object' => true, 'keys' => [], 'expect' => true];
                    break;
                case '[':
                    $stack[] = ['object' => false, 'keys' => [], 'expect' => false];
                    break;
                case '}':
                case ']':
                    array_pop($stack);
                    if ($stack === []) {
                        $finished = true;
                    }
                    break;
                case ',':
                    $top = count($stack) - 1;
                    if ($top >= 0 && $stack[$top]['object']) {
                        $stack[$top]['expect'] = true;
                    }
                    break;
            }
            $index++;
        }
        return 'ok';
    }

    private static function schema(\stdClass $document): array
    {
        $out = [];
        self::unknown($document, ['apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers'], [], $out);
        if (self::hasNull($document)) {
            self::add($out, [], 'null is not a supported value');
        }
        if (self::string(self::field($document, 'apiVersion')) !== self::API_VERSION) {
            self::add($out, ['apiVersion'], 'unsupported apiVersion');
        }
        $contract = self::string(self::field($document, 'contractVersion'));
        if ($contract === null || preg_match(self::semver(), $contract) !== 1) {
            self::add($out, ['contractVersion'], 'contractVersion must be a semantic version');
        }
        $agent = self::field($document, 'agent');
        if (!$agent instanceof \stdClass) {
            self::add($out, ['agent'], 'agent is required');
            return $out;
        }
        self::unknown($agent, ['model', 'governance', 'tools', 'limits', 'requirements'], ['agent'], $out);

        $model = self::field($agent, 'model');
        if (!$model instanceof \stdClass) {
            self::add($out, ['agent', 'model'], 'model is required');
            $model = new \stdClass();
        }
        self::unknown($model, ['adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs'], ['agent', 'model'], $out);
        if (!self::nonEmpty(self::string(self::field($model, 'adapter')))) {
            self::add($out, ['agent', 'model', 'adapter'], 'adapter is required');
        }
        if (!self::nonEmpty(self::string(self::field($model, 'model')))) {
            self::add($out, ['agent', 'model', 'model'], 'model is required');
        }
        if (property_exists($model, 'baseUrl')) {
            $base = self::string($model->baseUrl);
            if ($base === null || !(str_starts_with($base, 'http://') || str_starts_with($base, 'https://'))) {
                self::add($out, ['agent', 'model', 'baseUrl'], 'baseUrl must be an HTTP(S) URL');
            }
        }
        if (property_exists($model, 'credentials')) {
            $credentials = $model->credentials;
            if (!$credentials instanceof \stdClass) {
                self::add($out, ['agent', 'model', 'credentials'], 'credentials must be an object');
            } else {
                self::unknown($credentials, ['apiKeyEnv'], ['agent', 'model', 'credentials'], $out);
                $env = self::string(self::field($credentials, 'apiKeyEnv'));
                if ($env === null || preg_match(self::envName(), $env) !== 1) {
                    self::add($out, ['agent', 'model', 'credentials', 'apiKeyEnv'],
                        'apiKeyEnv must be an environment variable name');
                }
            }
        }
        if (property_exists($model, 'timeoutMs')) {
            $timeout = $model->timeoutMs;
            if (!is_int($timeout) || $timeout < 1 || $timeout > self::MAX_PORTABLE_INT) {
                self::add($out, ['agent', 'model', 'timeoutMs'], 'timeoutMs is outside the portable range');
            }
        }

        $governance = self::field($agent, 'governance');
        if (!$governance instanceof \stdClass) {
            self::add($out, ['agent', 'governance'], 'governance is required');
            $governance = new \stdClass();
        }
        self::unknown($governance, ['policy', 'toolScope'], ['agent', 'governance'], $out);
        if (property_exists($governance, 'policy')) {
            $policy = $governance->policy;
            if (!$policy instanceof \stdClass) {
                self::add($out, ['agent', 'governance', 'policy'], 'policy must be an object');
            } else {
                self::unknown($policy, ['mode', 'binding'], ['agent', 'governance', 'policy'], $out);
                $mode = self::string(self::field($policy, 'mode'));
                if ($mode === 'required') {
                    if (!self::nonEmpty(self::string(self::field($policy, 'binding')))) {
                        self::add($out, ['agent', 'governance', 'policy', 'binding'],
                            'required policy needs a binding');
                    }
                } elseif ($mode === 'none') {
                    if (self::nonEmpty(self::string(self::field($policy, 'binding')))) {
                        self::add($out, ['agent', 'governance', 'policy', 'binding'],
                            'no-policy mode must not set a binding');
                    }
                } else {
                    self::add($out, ['agent', 'governance', 'policy', 'mode'], 'unsupported policy mode');
                }
            }
        }
        $scope = self::field($governance, 'toolScope');
        if (!$scope instanceof \stdClass) {
            self::add($out, ['agent', 'governance', 'toolScope'], 'toolScope is required');
            $scope = new \stdClass();
        }
        self::unknown($scope, ['mode', 'names'], ['agent', 'governance', 'toolScope'], $out);
        $scopeMode = self::string(self::field($scope, 'mode'));
        $names = self::field($scope, 'names');
        if ($scopeMode === 'none' || $scopeMode === 'all-registered') {
            if (is_array($names) && $names !== []) {
                self::add($out, ['agent', 'governance', 'toolScope', 'names'],
                    'names are not valid for this scope mode');
            }
        } elseif ($scopeMode === 'named') {
            $valid = is_array($names) && $names !== []
                && count(array_filter(
                    $names,
                    static fn (mixed $name): bool => !self::nonEmpty(self::string($name)),
                )) === 0;
            if (!$valid) {
                self::add($out, ['agent', 'governance', 'toolScope', 'names'],
                    'named scope needs non-empty names');
            } elseif (count(array_unique($names)) !== count($names)) {
                self::add($out, ['agent', 'governance', 'toolScope', 'names'],
                    'named scope names must be unique');
            }
        } else {
            self::add($out, ['agent', 'governance', 'toolScope', 'mode'], 'unsupported tool scope mode');
        }

        if (property_exists($agent, 'tools')) {
            $tools = $agent->tools;
            if (!is_array($tools)) {
                self::add($out, ['agent', 'tools'], 'tools must be an array');
            } else {
                foreach ($tools as $index => $item) {
                    $path = ['agent', 'tools', (string) $index];
                    if (!$item instanceof \stdClass) {
                        self::add($out, $path, 'tool entry must be an object');
                        continue;
                    }
                    self::unknown($item, ['name', 'binding'], $path, $out);
                    if (!self::nonEmpty(self::string(self::field($item, 'name')))) {
                        self::add($out, array_merge($path, ['name']), 'tool name is required');
                    }
                    if (!self::nonEmpty(self::string(self::field($item, 'binding')))) {
                        self::add($out, array_merge($path, ['binding']), 'tool binding is required');
                    }
                }
            }
        }
        if (property_exists($agent, 'limits')) {
            $limits = $agent->limits;
            if (!$limits instanceof \stdClass) {
                self::add($out, ['agent', 'limits'], 'limits must be an object');
            } else {
                self::unknown($limits, ['maxSteps'], ['agent', 'limits'], $out);
                if (property_exists($limits, 'maxSteps')) {
                    $maxSteps = $limits->maxSteps;
                    if (!is_int($maxSteps) || $maxSteps < 1 || $maxSteps > self::MAX_PORTABLE_INT) {
                        self::add($out, ['agent', 'limits', 'maxSteps'],
                            'maxSteps is outside the portable range');
                    }
                }
            }
        }
        if (property_exists($agent, 'requirements')) {
            $requirements = $agent->requirements;
            if (!is_array($requirements)) {
                self::add($out, ['agent', 'requirements'], 'requirements must be an array');
            } else {
                $seen = [];
                foreach ($requirements as $index => $requirement) {
                    $path = ['agent', 'requirements', (string) $index];
                    if (!is_string($requirement) || preg_match(self::requirement(), $requirement) !== 1) {
                        self::add($out, $path, 'invalid capability identifier');
                        continue;
                    }
                    if (isset($seen[$requirement])) {
                        self::add($out, $path, 'duplicate capability identifier');
                    }
                    $seen[$requirement] = true;
                }
            }
        }
        if (property_exists($document, 'extensions')) {
            $extensions = $document->extensions;
            if (!is_array($extensions)) {
                self::add($out, ['extensions'], 'extensions must be an array');
            } else {
                foreach ($extensions as $index => $extension) {
                    $path = ['extensions', (string) $index];
                    if (!$extension instanceof \stdClass) {
                        self::add($out, $path, 'extension entry must be an object');
                        continue;
                    }
                    self::unknown($extension, ['id', 'required', 'config'], $path, $out);
                    $id = self::string(self::field($extension, 'id'));
                    if ($id === null || preg_match(self::extensionId(), $id) !== 1) {
                        self::add($out, array_merge($path, ['id']),
                            'extension id must be a versioned stable identifier');
                    }
                    if (property_exists($extension, 'required') && !is_bool($extension->required)) {
                        self::add($out, array_merge($path, ['required']), 'required must be a boolean');
                    }
                    if (property_exists($extension, 'config') && !$extension->config instanceof \stdClass) {
                        self::add($out, array_merge($path, ['config']),
                            'extension config must be a JSON object');
                    }
                }
            }
        }
        if (property_exists($document, 'mcpServers')) {
            $servers = $document->mcpServers;
            if (!is_array($servers)) {
                self::add($out, ['mcpServers'], 'mcpServers must be an array');
            } else {
                $allowedCapabilities = ['tools.list', 'tools.call', 'tools.read'];
                foreach ($servers as $index => $server) {
                    $path = ['mcpServers', (string) $index];
                    if (!$server instanceof \stdClass) {
                        self::add($out, $path, 'MCP server entry must be an object');
                        continue;
                    }
                    self::unknown($server, ['id', 'transport', 'required', 'capabilities', 'binding'], $path, $out);
                    $id = self::string(self::field($server, 'id'));
                    if ($id === null || preg_match(self::extensionId(), $id) !== 1) {
                        self::add($out, array_merge($path, ['id']),
                            'MCP server id must be a versioned stable identifier');
                    }
                    if (self::string(self::field($server, 'transport')) !== 'host-bound') {
                        self::add($out, array_merge($path, ['transport']),
                            'only host-bound MCP transport is supported');
                    }
                    if (property_exists($server, 'required') && !is_bool($server->required)) {
                        self::add($out, array_merge($path, ['required']), 'required must be a boolean');
                    }
                    if (!self::nonEmpty(self::string(self::field($server, 'binding')))) {
                        self::add($out, array_merge($path, ['binding']), 'MCP server binding is required');
                    }
                    if (property_exists($server, 'capabilities')) {
                        $capabilities = $server->capabilities;
                        if (!is_array($capabilities)) {
                            self::add($out, array_merge($path, ['capabilities']),
                                'capabilities must be an array');
                        } else {
                            $seen = [];
                            foreach ($capabilities as $capIndex => $capability) {
                                $capPath = array_merge($path, ['capabilities', (string) $capIndex]);
                                if (!is_string($capability) || !in_array($capability, $allowedCapabilities, true)) {
                                    self::add($out, $capPath, 'unsupported MCP capability');
                                } elseif (isset($seen[$capability])) {
                                    self::add($out, $capPath, 'duplicate MCP capability');
                                }
                                if (is_string($capability)) {
                                    $seen[$capability] = true;
                                }
                            }
                        }
                    }
                }
            }
        }
        return $out;
    }

    private static function semantics(\stdClass $document, bool $allowNoPolicy): array
    {
        $out = [];
        $agent = self::field($document, 'agent');
        if (!$agent instanceof \stdClass) {
            $agent = new \stdClass();
        }
        $governance = self::field($agent, 'governance');
        if (!$governance instanceof \stdClass) {
            $governance = new \stdClass();
        }
        $policy = self::field($governance, 'policy');
        if (!$policy instanceof \stdClass) {
            self::semantic($out, 'CONFIG_POLICY_REQUIRED', ['agent', 'governance', 'policy'],
                'policy must be explicitly configured or explicitly opted out');
        } else {
            if (self::string(self::field($policy, 'mode')) === 'none' && !$allowNoPolicy) {
                self::semantic($out, 'CONFIG_POLICY_NOT_PERMITTED',
                    ['agent', 'governance', 'policy', 'mode'],
                    'no-policy mode requires a trusted host opt-in');
            }
            $binding = self::string(self::field($policy, 'binding'));
            if (self::nonEmpty($binding) && !self::bindingSafe($binding)) {
                self::semantic($out, 'CONFIG_BINDING_INVALID',
                    ['agent', 'governance', 'policy', 'binding'],
                    'binding must be a stable identifier, not a URL or path');
            }
        }
        $declared = [];
        $duplicates = [];
        $tools = self::field($agent, 'tools');
        if (is_array($tools)) {
            foreach ($tools as $index => $tool) {
                if (!$tool instanceof \stdClass) {
                    continue;
                }
                $name = self::string(self::field($tool, 'name'));
                if ($name !== null) {
                    if (isset($declared[$name])) {
                        $duplicates[$name] = true;
                    }
                    $declared[$name] = true;
                }
                $binding = self::string(self::field($tool, 'binding'));
                if (self::nonEmpty($binding) && !self::bindingSafe($binding)) {
                    self::semantic($out, 'CONFIG_BINDING_INVALID',
                        ['agent', 'tools', (string) $index, 'binding'],
                        'binding must be a stable identifier, not a URL or path');
                }
            }
        }
        foreach (array_keys($duplicates) as $name) {
            self::semantic($out, 'CONFIG_DUPLICATE_TOOL', ['agent', 'tools'], 'duplicate tool name');
        }
        $scope = self::field($governance, 'toolScope');
        if ($scope instanceof \stdClass && self::string(self::field($scope, 'mode')) === 'named') {
            $names = self::field($scope, 'names');
            if (is_array($names)) {
                foreach ($names as $index => $name) {
                    if (is_string($name) && !isset($declared[$name])) {
                        self::semantic($out, 'CONFIG_SCOPE_UNKNOWN_TOOL',
                            ['agent', 'governance', 'toolScope', 'names', (string) $index],
                            'named scope references an undeclared tool');
                    }
                }
            }
        }
        $declaredExtensions = [];
        $duplicateExtension = false;
        $extensions = self::field($document, 'extensions');
        if (is_array($extensions)) {
            foreach ($extensions as $extension) {
                if (!$extension instanceof \stdClass) {
                    continue;
                }
                $id = self::string(self::field($extension, 'id'));
                if ($id !== null) {
                    if (isset($declaredExtensions[$id])) {
                        $duplicateExtension = true;
                    }
                    $declaredExtensions[$id] = true;
                }
            }
        }
        if ($duplicateExtension) {
            self::semantic($out, 'CONFIG_DUPLICATE_EXTENSION', ['extensions'], 'duplicate extension id');
        }
        $declaredServers = [];
        $duplicateServer = false;
        $servers = self::field($document, 'mcpServers');
        if (is_array($servers)) {
            foreach ($servers as $index => $server) {
                if (!$server instanceof \stdClass) {
                    continue;
                }
                $id = self::string(self::field($server, 'id'));
                if ($id !== null) {
                    if (isset($declaredServers[$id])) {
                        $duplicateServer = true;
                    }
                    $declaredServers[$id] = true;
                }
                $binding = self::string(self::field($server, 'binding'));
                if (self::nonEmpty($binding) && !self::bindingSafe($binding)) {
                    self::semantic($out, 'CONFIG_BINDING_INVALID',
                        ['mcpServers', (string) $index, 'binding'],
                        'binding must be a stable identifier, not a URL or path');
                }
            }
        }
        if ($duplicateServer) {
            self::semantic($out, 'CONFIG_DUPLICATE_MCP_SERVER', ['mcpServers'], 'duplicate MCP server id');
        }
        return $out;
    }

    private static function stageOrder(string $stage): int
    {
        return match ($stage) {
            'parse' => 0,
            'schema' => 1,
            'semantics' => 2,
            'binding' => 3,
            default => 4,
        };
    }

    private static function unknown(\stdClass $value, array $allowed, array $path, array &$out): void
    {
        foreach (array_keys(get_object_vars($value)) as $key) {
            if (!in_array($key, $allowed, true)) {
                self::add($out, array_merge($path, [$key]), 'unknown field');
            }
        }
    }

    private static function add(array &$out, array $path, string $message): void
    {
        $out[] = ['stage' => 'schema', 'code' => 'CONFIG_SCHEMA_INVALID', 'path' => $path, 'message' => $message];
    }

    private static function semantic(array &$out, string $code, array $path, string $message): void
    {
        $out[] = ['stage' => 'semantics', 'code' => $code, 'path' => $path, 'message' => $message];
    }

    private static function parseError(string $code, string $message): PortableConfigException
    {
        return new PortableConfigException([
            ['stage' => 'parse', 'code' => $code, 'path' => [], 'message' => $message],
        ]);
    }

    private static function failure(string $code, array $path, string $message): PortableConfigException
    {
        return new PortableConfigException([
            ['stage' => 'semantics', 'code' => $code, 'path' => $path, 'message' => $message],
        ]);
    }

    private static function bindingFailure(string $code, array $path, string $message): PortableConfigException
    {
        return new PortableConfigException([
            ['stage' => 'binding', 'code' => $code, 'path' => $path, 'message' => $message],
        ]);
    }

    private static function field(mixed $value, string $key, mixed $fallback = null): mixed
    {
        return $value instanceof \stdClass && property_exists($value, $key) ? $value->{$key} : $fallback;
    }

    private static function string(mixed $value): ?string
    {
        return is_string($value) ? $value : null;
    }

    private static function bool(mixed $value, bool $fallback): bool
    {
        return is_bool($value) ? $value : $fallback;
    }

    private static function nonEmpty(?string $value): bool
    {
        return $value !== null && $value !== '';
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

    private static function hasNull(mixed $value): bool
    {
        if ($value === null) {
            return true;
        }
        if ($value instanceof \stdClass) {
            foreach (get_object_vars($value) as $item) {
                if (self::hasNull($item)) {
                    return true;
                }
            }
            return false;
        }
        if (is_array($value)) {
            foreach ($value as $item) {
                if (self::hasNull($item)) {
                    return true;
                }
            }
        }
        return false;
    }
}
