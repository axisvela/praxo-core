<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationHandle
{
    public function __construct(
        private readonly DelegationManager $manager,
        private readonly DelegationNode $node,
        public readonly string $id,
        private readonly object $token,
    ) {
    }

    public function manager(): DelegationManager
    {
        return $this->manager;
    }

    public function node(): DelegationNode
    {
        return $this->node;
    }

    public function token(): object
    {
        return $this->token;
    }

    public function depth(): int
    {
        return $this->node->depth;
    }

    public function scopeNames(): array
    {
        return $this->node->scopeNames();
    }
}
