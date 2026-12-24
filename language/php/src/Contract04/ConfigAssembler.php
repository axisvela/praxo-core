<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Agent;

final class ConfigAssembler
{
    public const API_VERSION = 'praxo.config/v1';
    private const MAX_PORTABLE_INT = 2147483647;

    public static function assemble(
        string $data,
        ConfigBindings|ConfigCandidateBindings $bindings,
        bool $hostAllowNoPolicy,
        ?int $maxStepsCeiling,
        ?ConfigLifecycleOptions $lifecycle,
        string $contractVersion,
        bool $candidateLifecycle,
    ): AssemblyResult {
        $report = new AssemblyReport(hash('sha256', $data));
        $resources = new OwnedResources($lifecycle?->cleanupTimeout ?? 1.0);
        $report->attachResources($resources);
        $base = $bindings instanceof ConfigCandidateBindings ? $bindings->base : $bindings;
        $mcpPlanner = $bindings instanceof ConfigCandidateBindings ? $bindings->mcpPlanner : null;
        $installer = $bindings instanceof ConfigCandidateBindings ? $bindings->extensionInstaller : null;
        if ($installer === null && method_exists($base, 'extensionInstaller')) {
            $installer = $base->extensionInstaller();
        }
        if ($installer === null && $base instanceof ExtensionInstaller) {
            $installer = $base;
        }
        $options = $lifecycle ?? new ConfigLifecycleOptions();

        try {
            if (!$options->valid()) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', [], 'candidate preparation bounds are invalid', $report);
            }
            if ($options->isCancelled()) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', [], 'candidate preparation was canceled', $report);
            }
            $diagnostics = ConfigValidator::validateJson($data, $hostAllowNoPolicy);
            if ($diagnostics !== []) {
                throw new ConfigException($diagnostics, $report);
            }
            $document = StrictJson::decodeObject($data);
            if ($document->contractVersion !== $contractVersion) {
                ConfigPreflight::refuse('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', ['contractVersion'], 'execution contract is not supported by this implementation', $report);
            }

            $agentSpec = $document->agent;
            $limit = 8;
            if (property_exists($agentSpec, 'limits') && $agentSpec->limits instanceof \stdClass
                && property_exists($agentSpec->limits, 'maxSteps')) {
                $limit = (int) $agentSpec->limits->maxSteps;
            }
            if ($maxStepsCeiling !== null) {
                if ($maxStepsCeiling < 1 || $maxStepsCeiling > self::MAX_PORTABLE_INT) {
                    ConfigPreflight::refuse('semantics', 'CONFIG_HOST_LIMIT_INVALID', ['agent', 'limits', 'maxSteps'], 'host ceiling is outside the supported range', $report);
                }
                if ($limit > $maxStepsCeiling) {
                    ConfigPreflight::refuse('semantics', 'CONFIG_LIMIT_EXCEEDS_CEILING', ['agent', 'limits', 'maxSteps'], 'maxSteps exceeds the host ceiling', $report);
                }
            }

            $mcpPlans = ConfigPreflight::mcp($document, $base, $mcpPlanner, $report, $candidateLifecycle);
            ConfigPreflight::capabilities($agentSpec, $base, $report);
            $resolvedExtensions = ConfigPreflight::extensions($document, $base, $installer, $report, $candidateLifecycle);
            $agent = ConfigPreflight::agent($agentSpec, $base, $limit, $report);

            self::openTransports($mcpPlans, $resources, $options, $report);
            self::installExtensions($resolvedExtensions, $base, $installer, $resources, $options, $report);

            if ($options->isCancelled()) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', [], 'candidate preparation was canceled', $report);
            }
            return new AssemblyResult($agent, $report, []);
        } catch (ConfigException $error) {
            $cleanup = $resources->release();
            return new AssemblyResult(null, $report, array_values(array_merge($error->diagnostics, $cleanup)));
        } catch (\Throwable) {
            $cleanup = $resources->release();
            $primary = ConfigValidator::diagnostic('binding', 'CONFIG_BINDING_UNRESOLVED', [], 'candidate preparation rejected the definition or host binding');
            return new AssemblyResult(null, $report, array_merge([$primary], $cleanup));
        }
    }

    private static function openTransports(
        array $mcpPlans,
        OwnedResources $resources,
        ConfigLifecycleOptions $options,
        AssemblyReport $report,
    ): void {
        foreach ($mcpPlans as $entry) {
            $plan = $entry['plan'];
            $path = $entry['path'];
            if ($plan->open === null) {
                continue;
            }
            if ($options->isCancelled()) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'candidate preparation was canceled', $report);
            }
            $open = $plan->open;
            $lease = new OwnedLease(fn (OwnedLease $l): mixed => $open($options, $l), null, $options->cleanupTimeout);
            $resources->own($path, $lease);
            $start = microtime(true);
            $done = FiberRuntime::waitFor(fn (): bool => $lease->openTask->done, $options->openTimeout);
            $elapsed = microtime(true) - $start;
            $resource = $lease->openTask->value;
            $usable = is_object($resource) && is_callable([$resource, 'close']);
            if (!$done || $elapsed > $options->openTimeout || $lease->openTask->error !== null || !$usable) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', $path, 'candidate MCP transport preparation failed', $report);
            }
        }
    }

    private static function installExtensions(
        array $resolvedExtensions,
        mixed $base,
        mixed $installer,
        OwnedResources $resources,
        ConfigLifecycleOptions $options,
        AssemblyReport $report,
    ): void {
        foreach ($resolvedExtensions as $entry) {
            if ($options->isCancelled()) {
                ConfigPreflight::refuse('binding', 'CONFIG_BINDING_UNRESOLVED', ['extensions'], 'candidate preparation was canceled', $report);
            }
            $plan = $entry['plan'];
            if ($plan instanceof ExtensionPlan) {
                $lease = new OwnedLease(
                    function () use ($installer, $plan): mixed {
                        $installed = $installer->install($plan);
                        if ($installed === null) {
                            throw new \RuntimeException('extension installation returned no owned resource');
                        }
                        try {
                            $installer->activate($installed);
                        } catch (\Throwable $error) {
                            throw new PartialResourceException($installed, $error);
                        }
                        return $installed;
                    },
                    fn (mixed $installed): mixed => $installer->cleanup($installed),
                    $options->cleanupTimeout,
                );
                $resources->own(['extensions'], $lease);
                $done = FiberRuntime::waitFor(fn (): bool => $lease->openTask->done, $options->openTimeout);
                if (!$done || $lease->openTask->error !== null || $lease->openTask->value === null) {
                    ConfigPreflight::refuse('binding', 'CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'extension installation is not supplied by the host', $report);
                }
                $report->extensions[] = $plan->id;
                continue;
            }
            try {
                $base->extension($entry['id'], $entry['config']);
            } catch (\Throwable) {
                ConfigPreflight::refuse('binding', 'CONFIG_EXTENSION_UNRESOLVED', ['extensions'], 'extension binding is not supplied by the host', $report);
            }
            $report->extensions[] = $entry['id'];
        }
    }
}
