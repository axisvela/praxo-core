<?php

declare(strict_types=1);

namespace Drupal\praxo_content_copilot\Contract;

interface NodeStore
{
    /**
     * @return array{id: string, tenant: string, title: string, body: string, status: string}
     */
    public function read(string $tenant, string $nodeId): array;
}
