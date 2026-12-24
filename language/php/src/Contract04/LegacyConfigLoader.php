<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class LegacyConfigLoader
{
    public const SUPPORTED_CONTRACT = '0.3.0';

    public static function validate(string $data, bool $hostAllowNoPolicy = false): array
    {
        return ConfigValidator::validateJson($data, $hostAllowNoPolicy);
    }

    public static function assemble(
        string $data,
        ConfigBindings|ConfigCandidateBindings $bindings,
        bool $hostAllowNoPolicy = false,
        ?int $maxStepsCeiling = null,
        ?ConfigLifecycleOptions $lifecycle = null,
    ): AssemblyResult {
        return ConfigAssembler::assemble(
            $data,
            $bindings,
            $hostAllowNoPolicy,
            $maxStepsCeiling,
            $lifecycle,
            self::SUPPORTED_CONTRACT,
            false,
        );
    }

    public static function load(
        string $data,
        ConfigBindings|ConfigCandidateBindings $bindings,
        bool $hostAllowNoPolicy = false,
        ?int $maxStepsCeiling = null,
        ?ConfigLifecycleOptions $lifecycle = null,
    ): AssemblyResult {
        $result = self::assemble($data, $bindings, $hostAllowNoPolicy, $maxStepsCeiling, $lifecycle);
        if (!$result->isSuccess()) {
            throw new ConfigException($result->diagnostics, $result->report);
        }
        return $result;
    }
}
