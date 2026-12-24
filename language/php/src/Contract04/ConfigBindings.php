<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Tool;

interface ConfigBindings
{
    public function model(string $adapter, string $name): ?Model;

    public function tool(string $name, string $binding): ?Tool;

    public function policy(string $binding): ?PolicyHook;

    public function supportsCapability(string $id): bool;

    public function supportsExtension(string $id): bool;

    public function mcpServer(string $id, string $binding): ?McpServerBinding;

    public function extension(string $id, \stdClass $config): mixed;
}
