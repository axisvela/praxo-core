<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\Decision;
use Praxo\Core\ExecutionControls;
use Praxo\Core\Json;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\RunResult;
use Praxo\Core\Session;
use Praxo\Core\SpecProvider;
use Praxo\Core\Tool;
use Praxo\Core\ToolRegistry;
use Praxo\Core\ToolSpec;

final class DelegationNode
{
    public readonly int $depth;
    private bool $cancelled = false;

    private function __construct(
        private readonly Model $model,
        private readonly array $scope,
        private readonly array $delegable,
        private readonly array $ceiling,
        private readonly array $policies,
        private readonly DelegationLimits $limits,
        private readonly DelegationLedger $ledger,
        int $depth,
        private readonly ?DelegationNode $parent,
    ) {
        $this->depth = $depth;
    }

    public static function root(
        Model $model,
        array $tools,
        array $delegable,
        array $ceiling,
        PolicyHook $policy,
        DelegationLimits $limits,
    ): self {
        $scope = [];
        foreach ($tools as $tool) {
            if (!$tool instanceof Tool) {
                throw new DelegationException('scope-denied', 'invalid root tool');
            }
            $name = $tool->name();
            if ($name === '' || isset($scope[$name])) {
                throw new DelegationException('scope-denied', 'invalid or duplicate tool');
            }
            $scope[$name] = $tool;
        }
        $delegableSet = self::nameSet($delegable);
        foreach (array_keys($delegableSet) as $name) {
            if (!isset($scope[$name])) {
                throw new DelegationException('scope-denied', 'delegable tool missing from frozen scope');
            }
        }
        return new self(
            $model,
            $scope,
            $delegableSet,
            self::nameSet($ceiling),
            [$policy],
            $limits,
            new DelegationLedger($limits),
            0,
            null,
        );
    }

    public function isRoot(): bool
    {
        return $this->parent === null && $this->depth === 0;
    }

    public function limits(): DelegationLimits
    {
        return $this->limits;
    }

    public function ledger(): DelegationLedger
    {
        return $this->ledger;
    }

    public function scopeNames(): array
    {
        $names = array_map('strval', array_keys($this->scope));
        sort($names, SORT_STRING);
        return $names;
    }

    public function hasTool(string $name): bool
    {
        return isset($this->scope[$name]);
    }

    public function isCancelled(): bool
    {
        for ($node = $this; $node !== null; $node = $node->parent) {
            if ($node->cancelled) {
                return true;
            }
        }
        return false;
    }

    public function cancel(): void
    {
        $this->cancelled = true;
        $this->ledger->releaseCancelled();
    }

    public function usage(): array
    {
        return $this->ledger->usage();
    }

    public function usageTuple(): array
    {
        return $this->ledger->usageTuple();
    }

    public function child(array $scope, ?PolicyHook $additionalPolicy = null): self
    {
        if ($this->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        if ($this->depth >= $this->limits->maxDepth) {
            throw new DelegationException('depth-denied', 'delegation depth limit reached');
        }
        $childScope = [];
        foreach ($scope as $name) {
            if (!is_string($name) || !isset($this->delegable[$name])
                || !isset($this->ceiling[$name]) || !isset($this->scope[$name])) {
                throw new DelegationException('scope-denied', 'child tool exceeds delegable scope');
            }
            $childScope[$name] = $this->scope[$name];
        }
        $reservation = $this->ledger->reserve($this, 'childRuns');
        $reservation->dispatch();
        $policies = $this->policies;
        if ($additionalPolicy !== null) {
            $policies[] = $additionalPolicy;
        }
        $delegable = [];
        foreach (array_keys($childScope) as $name) {
            $delegable[(string) $name] = true;
        }
        return new self(
            $this->model,
            $childScope,
            $delegable,
            $this->ceiling,
            $policies,
            $this->limits,
            $this->ledger,
            $this->depth + 1,
            $this,
        );
    }

    public function authorize(Action $action): void
    {
        if ($this->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        if ($action->kind === 'tool.invoke' && !isset($this->scope[(string) $action->toolName])) {
            throw new DelegationException('scope-denied', 'tool is outside frozen delegation scope');
        }
        foreach ($this->policies as $hook) {
            $arguments = Json::decode(Json::encode($action->arguments ?? []));
            $owned = new Action($action->kind, $action->sessionId, $action->toolName, is_array($arguments) ? $arguments : []);
            try {
                $decision = $hook->authorize($owned);
            } catch (\Throwable $error) {
                throw new DelegationException('policy-error', 'delegation policy hook failed', $error);
            }
            if (!$decision->allowed) {
                throw new DelegationException('policy-denied', 'policy denied delegation operation');
            }
        }
    }

    public function prepareModel(Request $request): PreparedDelegationCall
    {
        if ($this->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        $reservation = $this->ledger->reserve($this, 'modelCalls');
        return new PreparedDelegationCall(
            $reservation,
            null,
            fn (): Response => $this->model->generate($request),
        );
    }

    public function prepareTool(string $name, array $arguments = [], string $sessionId = ''): PreparedDelegationCall
    {
        if ($this->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        $decoded = Json::decode(Json::encode($arguments));
        $owned = is_array($decoded) ? $decoded : [];
        $authorize = function () use ($name, $owned, $sessionId): void {
            $this->authorize(new Action('tool.invoke', $sessionId, $name, $owned));
        };
        $authorize();
        $reservation = $this->ledger->reserve($this, 'toolCalls');
        return new PreparedDelegationCall(
            $reservation,
            $authorize,
            fn (): mixed => $this->scope[$name]->invoke($owned),
        );
    }

    public function run(Session $session, string $prompt): RunResult
    {
        if ($this->isCancelled()) {
            throw new DelegationException('cancelled', 'delegation node is canceled');
        }
        $node = $this;
        $sessionId = $session->id;
        $registry = new ToolRegistry();
        foreach ($this->scopeNames() as $name) {
            $tool = $this->scope[$name];
            $registry->register(new class ($tool, $node, $sessionId) implements Tool, SpecProvider {
                public function __construct(
                    private readonly Tool $inner,
                    private readonly DelegationNode $node,
                    private readonly string $sessionId,
                ) {
                }

                public function name(): string
                {
                    return $this->inner->name();
                }

                public function description(): string
                {
                    return $this->inner->description();
                }

                public function spec(): ToolSpec
                {
                    if ($this->inner instanceof SpecProvider || method_exists($this->inner, 'spec')) {
                        return $this->inner->spec();
                    }
                    return new ToolSpec($this->inner->name(), $this->inner->description());
                }

                public function invoke(array $arguments): mixed
                {
                    return $this->node->prepareTool($this->inner->name(), $arguments, $this->sessionId)->dispatch();
                }
            });
        }
        $budgetModel = new class ($node) implements Model {
            public function __construct(private readonly DelegationNode $node)
            {
            }

            public function generate(Request $request): Response
            {
                $response = $this->node->prepareModel($request)->dispatch();
                if (!$response instanceof Response) {
                    throw new \RuntimeException('delegation model returned an invalid response');
                }
                return $response;
            }
        };
        $policyAdapter = new class ($node) implements PolicyHook {
            public function __construct(private readonly DelegationNode $node)
            {
            }

            public function authorize(Action $action): Decision
            {
                try {
                    $this->node->authorize($action);
                    return Decision::allow('delegation policy allowed');
                } catch (DelegationException $error) {
                    if ($error->reason === 'policy-denied') {
                        return Decision::deny('delegation policy denied');
                    }
                    throw $error;
                }
            }
        };
        $options = new AgentOptions($budgetModel);
        $options->tools = $registry;
        $options->policy = $policyAdapter;
        $options->maxSteps = 8;
        $options->cancellation = fn (): bool => $this->isCancelled();
        $agent = new Agent($options, new ExecutionControls($this->scopeNames(), false, false));
        return $agent->run($session, $prompt);
    }

    private static function nameSet(array $names): array
    {
        $set = [];
        foreach ($names as $name) {
            if (!is_string($name) || $name === '') {
                throw new DelegationException('scope-denied', 'tool names must be non-empty strings');
            }
            $set[$name] = true;
        }
        return $set;
    }
}
