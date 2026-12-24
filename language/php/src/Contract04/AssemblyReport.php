<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

final class AssemblyReport
{
    public array $extensions = [];
    public array $skippedExtensions = [];
    public array $mcpServers = [];
    public array $skippedMcpServers = [];
    public string $revision = '';

    private ?OwnedResources $resources = null;

    public function __construct(string $revision = '')
    {
        $this->revision = $revision;
    }

    public function attachResources(?OwnedResources $resources): void
    {
        $this->resources = $resources;
    }

    public function release(?float $timeout = null): array
    {
        return $this->resources !== null ? $this->resources->release($timeout) : [];
    }
}
