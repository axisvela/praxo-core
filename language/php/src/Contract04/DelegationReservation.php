<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationReservation
{
    private int $state = 0;

    public function __construct(
        private readonly DelegationLedger $ledger,
        private readonly DelegationNode $owner,
        public readonly string $unit,
    ) {
    }

    public function ledger(): DelegationLedger
    {
        return $this->ledger;
    }

    public function owner(): DelegationNode
    {
        return $this->owner;
    }

    public function state(): int
    {
        return $this->state;
    }

    public function setState(int $state): void
    {
        $this->state = $state;
    }

    public function isPending(): bool
    {
        return $this->state === 0;
    }

    public function dispatch(): void
    {
        $this->ledger->dispatchReservation($this);
    }

    public function release(): void
    {
        $this->ledger->releaseReservation($this);
    }
}
