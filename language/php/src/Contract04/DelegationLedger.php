<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class DelegationLedger
{
    public readonly DelegationLimits $limits;
    private array $used = ['childRuns' => 0, 'modelCalls' => 0, 'toolCalls' => 0];
    private array $reserved = ['childRuns' => 0, 'modelCalls' => 0, 'toolCalls' => 0];
    private array $pending = [];
    private array $namedPending = [];
    private array $usedKeys = [];

    public function __construct(DelegationLimits $limits)
    {
        $this->limits = $limits;
    }

    public function reserveNamed(DelegationNode $owner, string $unit, string $key): DelegationReservation
    {
        if (isset($this->usedKeys[$key])) {
            throw new DelegationException('reservation-denied', 'reservation key was already used');
        }
        $reservation = $this->reserve($owner, $unit);
        $this->usedKeys[$key] = true;
        $this->namedPending[$key] = $reservation;
        return $reservation;
    }

    public function dispatchNamed(string $key): void
    {
        $reservation = $this->namedPending[$key] ?? null;
        if ($reservation === null) {
            throw new DelegationException('reservation-denied', 'unknown named reservation');
        }
        unset($this->namedPending[$key]);
        $this->dispatchReservation($reservation);
    }

    public function releaseNamed(string $key): void
    {
        $reservation = $this->namedPending[$key] ?? null;
        if ($reservation === null) {
            throw new DelegationException('reservation-denied', 'unknown named reservation');
        }
        unset($this->namedPending[$key]);
        if ($reservation->state() !== 0) {
            throw new DelegationException('reservation-denied', 'reservation cannot be released');
        }
        $this->releaseReservation($reservation);
    }

    public function reserve(DelegationNode $owner, string $unit): DelegationReservation
    {
        $limit = $this->limits->limitFor($unit);
        if ($owner->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        if ($this->used[$unit] + $this->reserved[$unit] >= $limit) {
            throw new DelegationException('budget-denied', 'shared delegation budget exhausted');
        }
        $reservation = new DelegationReservation($this, $owner, $unit);
        $this->reserved[$unit]++;
        $this->pending[spl_object_id($reservation)] = $reservation;
        return $reservation;
    }

    public function dispatchReservation(DelegationReservation $reservation): void
    {
        if ($reservation->state() !== 0) {
            throw new DelegationException('reservation-denied', 'reservation is no longer pending');
        }
        if ($reservation->owner()->isCancelled()) {
            $this->releaseHold($reservation);
            throw new DelegationException('cancelled', 'owner is canceled');
        }
        $unit = $reservation->unit;
        $this->reserved[$unit]--;
        $this->used[$unit]++;
        unset($this->pending[spl_object_id($reservation)]);
        $reservation->setState(1);
    }

    public function releaseReservation(DelegationReservation $reservation): void
    {
        if ($reservation->state() !== 0) {
            throw new DelegationException('reservation-denied', 'reservation cannot be released');
        }
        $this->releaseHold($reservation);
    }

    public function releaseCancelled(): void
    {
        foreach (array_values($this->pending) as $reservation) {
            if ($reservation->state() === 0 && $reservation->owner()->isCancelled()) {
                $this->releaseHold($reservation);
            }
        }
        foreach ($this->namedPending as $key => $reservation) {
            if ($reservation->state() !== 0) {
                unset($this->namedPending[$key]);
            }
        }
    }

    public function usage(): array
    {
        return [
            'childRuns' => $this->used['childRuns'],
            'modelCalls' => $this->used['modelCalls'],
            'toolCalls' => $this->used['toolCalls'],
        ];
    }

    public function usageTuple(): array
    {
        return [$this->used['childRuns'], $this->used['modelCalls'], $this->used['toolCalls']];
    }

    private function releaseHold(DelegationReservation $reservation): void
    {
        $this->reserved[$reservation->unit]--;
        unset($this->pending[spl_object_id($reservation)]);
        $reservation->setState(2);
    }
}
