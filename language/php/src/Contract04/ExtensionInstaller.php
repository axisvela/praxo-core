<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

interface ExtensionInstaller
{
    public function plan(string $id, \stdClass $config): ExtensionPlan;

    public function verify(ExtensionPlan $plan): bool;

    public function install(ExtensionPlan $plan): mixed;

    public function activate(mixed $installed): void;

    public function cleanup(mixed $installed): void;
}
