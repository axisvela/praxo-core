<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class ConfigLoader
{
    public const SPEC_VERSION = '0.4.0';
    public const SUPPORTED_CONTRACT = '0.4.0';

    public static function validate(string $data, bool $hostAllowNoPolicy = false): array
    {
        return ConfigValidator::validateJson($data, $hostAllowNoPolicy);
    }

    public static function validateFile(string $path, bool $hostAllowNoPolicy = false): array
    {
        return ConfigValidator::validateFile($path, $hostAllowNoPolicy);
    }

    public static function loadDocument(string $data): \stdClass
    {
        try {
            return StrictJson::decodeObject($data);
        } catch (StrictJsonException $error) {
            throw new ConfigException([
                ConfigValidator::diagnostic('parse', $error->errorCode, [], $error->getMessage()),
            ], null, $error);
        }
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
            true,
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
