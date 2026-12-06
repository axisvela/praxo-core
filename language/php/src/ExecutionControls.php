<?php

declare(strict_types=1);

namespace Praxo\Core;

final class ExecutionControls
{
    public readonly ?array $toolScope;

    public function __construct(
        ?array $toolScope = null,
        public readonly bool $allowWithoutPolicy = false,
        public readonly bool $allowAllRegisteredTools = false,
    ) {
        if ($toolScope !== null && $allowAllRegisteredTools) {
            throw new PraxoException('AGENT_INVALID_OPTIONS', 'candidate: scope and all-tools opt-out conflict');
        }
        foreach ($toolScope ?? [] as $name) {
            if (!is_string($name) || $name === '') {
                throw new PraxoException('AGENT_INVALID_OPTIONS', 'candidate: scope names must be nonempty strings');
            }
        }
        $this->toolScope = $toolScope === null ? null
            : array_map(static fn (string $name): string => $name, array_values($toolScope));
    }
}
