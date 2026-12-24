<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Tool;

final class BindingRegistry implements ConfigBindings
{
    public array $mcpServers = [];
    private mixed $modelFactory = null;
    private array $tools = [];
    private array $policies = [];
    private array $extensions = [];
    private array $supportedExtensions = [];
    private array $capabilities = [];
    private mixed $extensionInstaller = null;

    public function setModelFactory(callable $factory): self
    {
        $this->modelFactory = $factory;
        return $this;
    }

    public function registerTool(string $binding, string $name, Tool $tool): self
    {
        if ($binding === '' || $name === '') {
            throw new \InvalidArgumentException('tool binding requires an id and name');
        }
        $this->tools[$binding] = ['name' => $name, 'tool' => $tool];
        return $this;
    }

    public function registerPolicy(string $binding, PolicyHook $hook): self
    {
        if ($binding === '') {
            throw new \InvalidArgumentException('policy binding requires an id');
        }
        $this->policies[$binding] = $hook;
        return $this;
    }

    public function registerExtension(string $id, callable $resolver): self
    {
        $this->extensions[$id] = $resolver;
        return $this;
    }

    public function addSupportedExtension(string $id): self
    {
        $this->supportedExtensions[$id] = true;
        return $this;
    }

    public function addCapability(string $id): self
    {
        if ($id === '') {
            throw new \InvalidArgumentException('capability id must not be empty');
        }
        $this->capabilities[$id] = true;
        return $this;
    }

    public function registerMcpServer(McpServerBinding $binding): self
    {
        $this->mcpServers[$binding->binding] = $binding;
        return $this;
    }

    public function setMcpServers(array $servers): self
    {
        $this->mcpServers = $servers;
        return $this;
    }

    public function setExtensionInstaller(mixed $installer): self
    {
        $this->extensionInstaller = $installer;
        return $this;
    }

    public function extensionInstaller(): mixed
    {
        return $this->extensionInstaller;
    }

    public function candidateBindings(mixed $mcpPlanner = null, mixed $extensionInstaller = null): ConfigCandidateBindings
    {
        return new ConfigCandidateBindings(
            $this,
            $mcpPlanner,
            $extensionInstaller ?? $this->extensionInstaller,
        );
    }

    public function model(string $adapter, string $name): ?Model
    {
        if ($this->modelFactory === null) {
            return null;
        }
        $model = ($this->modelFactory)($adapter, $name);
        return $model instanceof Model ? $model : null;
    }

    public function tool(string $name, string $binding): ?Tool
    {
        $entry = $this->tools[$binding] ?? null;
        if ($entry === null || $entry['name'] !== $name) {
            return null;
        }
        return $entry['tool'];
    }

    public function policy(string $binding): ?PolicyHook
    {
        return $this->policies[$binding] ?? null;
    }

    public function supportsCapability(string $id): bool
    {
        return isset($this->capabilities[$id]);
    }

    public function supportsExtension(string $id): bool
    {
        return isset($this->extensions[$id]) || isset($this->supportedExtensions[$id]);
    }

    public function mcpServer(string $id, string $binding): ?McpServerBinding
    {
        if (!array_key_exists($binding, $this->mcpServers)) {
            return null;
        }
        $instance = $this->mcpServers[$binding];
        return $instance instanceof McpServerBinding ? $instance : null;
    }

    public function extension(string $id, \stdClass $config): mixed
    {
        if (!isset($this->extensions[$id])) {
            throw new \RuntimeException('unknown extension');
        }
        return ($this->extensions[$id])($config);
    }
}
