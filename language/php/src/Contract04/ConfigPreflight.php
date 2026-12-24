<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\ExecutionControls;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Tool;
use Praxo\Core\ToolRegistry;

final class ConfigPreflight
{
    public static function mcp(
        \stdClass $document,
        ConfigBindings $base,
        mixed $mcpPlanner,
        AssemblyReport $report,
        bool $candidateLifecycle,
    ): array {
        $plans = [];
        $servers = is_array($document->mcpServers ?? null) ? $document->mcpServers : [];
        foreach ($servers as $index => $server) {
            $path = ['mcpServers', (int) $index];
            $id = (string) $server->id;
            $binding = (string) $server->binding;
            $required = !property_exists($server, 'required') || $server->required !== false;
            $resolved = null;
            $absent = false;

            if ($mcpPlanner !== null) {
                try {
                    $candidate = ($mcpPlanner)($id, $binding);
                } catch (McpBindingAbsentException $error) {
                    if ($error->instance !== null && !$error->instance->isAbsent()) {
                        self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                    }
                    $candidate = null;
                    $absent = true;
                } catch (\Throwable) {
                    self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                }
                if (!$absent) {
                    if ($candidate === null) {
                        $absent = true;
                    } elseif (!$candidate instanceof McpServerPlan
                        || ($candidate->open !== null && !is_callable($candidate->open))) {
                        self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                    } else {
                        $resolved = $candidate;
                        $absent = $candidate->binding->isAbsent() && $candidate->open === null;
                    }
                }
            } else {
                $hasMap = property_exists($base, 'mcpServers') && is_array($base->mcpServers);
                if ($hasMap) {
                    if (!array_key_exists($binding, $base->mcpServers)) {
                        $absent = true;
                    } else {
                        $raw = $base->mcpServers[$binding];
                        if (!$raw instanceof McpServerBinding) {
                            self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                        }
                        $resolved = new McpServerPlan($raw, null);
                    }
                } else {
                    try {
                        $raw = $base->mcpServer($id, $binding);
                    } catch (McpBindingAbsentException) {
                        $raw = null;
                    } catch (\Throwable) {
                        self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                    }
                    if ($raw === null || ($raw instanceof McpServerBinding && $raw->isAbsent())) {
                        $absent = true;
                    } elseif ($raw instanceof McpServerBinding) {
                        $resolved = new McpServerPlan($raw, null);
                    } else {
                        self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                    }
                }
            }

            if ($absent) {
                if ($required) {
                    self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
                }
                $report->skippedMcpServers[] = $id;
                continue;
            }

            $instance = $resolved->binding;
            if ($instance->id !== $id || $instance->binding !== $binding) {
                self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'MCP server binding is not supplied by the host', $report);
            }
            $capabilities = is_array($server->capabilities ?? null) ? $server->capabilities : [];
            foreach ($capabilities as $capability) {
                if (!in_array($capability, $instance->capabilities, true)) {
                    $codePath = array_merge($path, ['capabilities']);
                    self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $codePath, 'MCP server capability is not supplied by the host', $report);
                }
            }
            $report->mcpServers[] = $id;
            $plans[] = ['path' => $path, 'plan' => $resolved];
        }
        return $plans;
    }

    public static function capabilities(\stdClass $agentSpec, ConfigBindings $base, AssemblyReport $report): void
    {
        $requirements = is_array($agentSpec->requirements ?? null) ? $agentSpec->requirements : [];
        foreach ($requirements as $requirement) {
            if (!is_string($requirement) || !$base->supportsCapability($requirement)) {
                self::refuse(
                    'semantics',
                    'CONFIG_CAPABILITY_UNSUPPORTED',
                    ['agent', 'requirements'],
                    'mandatory capability is not supported by the selected implementation',
                    $report,
                );
            }
        }
    }

    public static function extensions(
        \stdClass $document,
        ConfigBindings $base,
        mixed $installer,
        AssemblyReport $report,
        bool $candidateLifecycle,
    ): array {
        $resolved = [];
        $extensions = is_array($document->extensions ?? null) ? $document->extensions : [];
        foreach ($extensions as $extension) {
            $id = (string) $extension->id;
            $required = !property_exists($extension, 'required') || $extension->required !== false;
            $config = property_exists($extension, 'config') && $extension->config instanceof \stdClass
                ? $extension->config
                : new \stdClass();
            if (!$base->supportsExtension($id)) {
                if ($required) {
                    self::refuse('semantics', 'CONFIG_EXTENSION_UNSUPPORTED', ['extensions'], 'required extension is not supported by the selected implementation', $report);
                }
                $report->skippedExtensions[] = $id;
                continue;
            }
            $hasLifecycle = $installer !== null
                && is_callable([$installer, 'plan'])
                && is_callable([$installer, 'verify'])
                && is_callable([$installer, 'install'])
                && is_callable([$installer, 'activate'])
                && is_callable([$installer, 'cleanup']);
            if (!$hasLifecycle) {
                if ($candidateLifecycle) {
                    self::refuse('binding', 'CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', ['extensions'], 'candidate extension requires planning, verification and owned cleanup', $report);
                }
                $resolved[] = ['id' => $id, 'plan' => null, 'config' => $config];
                continue;
            }
            try {
                $plan = $installer->plan($id, $config);
            } catch (\Throwable) {
                if (!$required) {
                    $report->skippedExtensions[] = $id;
                    continue;
                }
                self::refuse('semantics', 'CONFIG_EXTENSION_UNSUPPORTED', ['extensions'], 'required extension is not supported by the selected implementation', $report);
            }
            if (!$plan instanceof ExtensionPlan || $plan->id !== $id) {
                self::refuse('binding', 'CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'extension plan does not match the declared identifier', $report);
            }
            try {
                $verified = $installer->verify($plan) !== false;
            } catch (\Throwable) {
                $verified = false;
            }
            if (!$verified) {
                self::refuse('binding', 'CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'extension digest or provenance verification failed', $report);
            }
            $resolved[] = ['id' => $id, 'plan' => $plan, 'config' => $config];
        }
        return $resolved;
    }

    public static function agent(\stdClass $agentSpec, ConfigBindings $base, int $limit, AssemblyReport $report): Agent
    {
        $registry = new ToolRegistry();
        $declared = [];
        $tools = is_array($agentSpec->tools ?? null) ? $agentSpec->tools : [];
        foreach ($tools as $item) {
            $name = (string) $item->name;
            $binding = (string) $item->binding;
            $tool = null;
            try {
                $tool = $base->tool($name, $binding);
            } catch (\Throwable) {
                $tool = null;
            }
            if (!$tool instanceof Tool || $tool->name() !== $name) {
                self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', ['agent', 'tools'], 'declared tool binding is not supplied by the host', $report);
            }
            $registry->register($tool);
            $declared[] = $name;
        }

        $governance = $agentSpec->governance;
        $policySpec = property_exists($governance, 'policy') && $governance->policy instanceof \stdClass
            ? $governance->policy
            : new \stdClass();
        $policyMode = $policySpec->mode ?? '';
        $policy = null;
        if ($policyMode === 'required') {
            try {
                $policy = $base->policy((string) ($policySpec->binding ?? ''));
            } catch (\Throwable) {
                $policy = null;
            }
            if (!$policy instanceof PolicyHook) {
                self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', ['agent', 'governance', 'policy'], 'policy binding is not supplied by the host', $report);
            }
        }

        $modelSpec = $agentSpec->model;
        $hints = new ModelHints(
            property_exists($modelSpec, 'baseUrl') && is_string($modelSpec->baseUrl) ? $modelSpec->baseUrl : null,
            property_exists($modelSpec, 'credentials') && $modelSpec->credentials instanceof \stdClass
                ? ($modelSpec->credentials->apiKeyEnv ?? null)
                : null,
            property_exists($modelSpec, 'timeoutMs') && is_numeric($modelSpec->timeoutMs)
                ? (int) $modelSpec->timeoutMs
                : null,
        );
        $model = null;
        try {
            if (method_exists($base, 'modelWithHints')) {
                $model = $base->modelWithHints((string) $modelSpec->adapter, (string) $modelSpec->model, $hints);
            } else {
                $model = $base->model((string) $modelSpec->adapter, (string) $modelSpec->model);
            }
        } catch (\Throwable) {
            $model = null;
        }
        if (!$model instanceof Model) {
            self::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', ['agent', 'model'], 'model binding is not supplied by the host', $report);
        }

        $scopeSpec = $governance->toolScope;
        $scopeMode = $scopeSpec->mode ?? 'none';
        $toolScope = [];
        if ($scopeMode === 'named') {
            $toolScope = array_map('strval', array_values($scopeSpec->names ?? []));
        } elseif ($scopeMode === 'all-registered') {
            $toolScope = array_values(array_unique($declared));
        }

        $options = new AgentOptions($model);
        $options->tools = $registry;
        $options->policy = $policy;
        $options->maxSteps = $limit;
        try {
            return new Agent($options, new ExecutionControls($toolScope, $policyMode === 'none', false));
        } catch (\Throwable) {
            self::refuse('binding', 'CONFIG_ASSEMBLY_FAILED', ['agent'], 'governed assembly rejected the resolved configuration', $report);
        }
    }

    public static function refuse(string $stage, string $code, array $path, string $message, AssemblyReport $report): never
    {
        throw new ConfigException([ConfigValidator::diagnostic($stage, $code, $path, $message)], $report);
    }
}
