<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class PreparedDelegationCall
{
    public function __construct(
        public readonly DelegationReservation $reservation,
        private readonly mixed $authorize = null,
        private readonly mixed $invoke = null,
    ) {
    }

    public function dispatch(): mixed
    {
        if ($this->authorize !== null) {
            try {
                ($this->authorize)();
            } catch (\Throwable $error) {
                if ($this->reservation->isPending()) {
                    try {
                        $this->reservation->release();
                    } catch (\Throwable) {
                    }
                }
                throw $error;
            }
        }
        $this->reservation->dispatch();
        return ($this->invoke)();
    }
}
