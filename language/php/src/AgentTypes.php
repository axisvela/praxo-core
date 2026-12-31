<?php

declare(strict_types=1);

namespace Praxo\Core;

interface Model
{
    public function generate(Request $request): Response;
}

interface StreamingModel extends Model
{
    public function generateStream(Request $request, callable $onDelta): Response;
}

interface Tool
{
    public function name(): string;
    public function description(): string;
    public function invoke(array $arguments): mixed;
}

interface SpecProvider
{
    public function spec(): ToolSpec;
}

final class FuncTool implements Tool, SpecProvider
{
    private \Closure $function;

    public function __construct(
        private string $toolName,
        private string $toolDescription,
        callable $function,
        private ?array $parameters = null,
        private ?string $risk = null,
    ) {
        $this->function = \Closure::fromCallable($function);
    }

    public function name(): string
    {
        return $this->toolName;
    }

    public function description(): string
    {
        return $this->toolDescription;
    }

    public function spec(): ToolSpec
    {
        return new ToolSpec(
            $this->toolName,
            $this->toolDescription,
            $this->parameters,
            $this->risk,
        );
    }

    public function invoke(array $arguments): mixed
    {
        return ($this->function)($arguments);
    }
}

final class ToolRegistry
{
    private array $tools = [];

    public function register(Tool $tool): void
    {
        $this->tools[$tool->name()] = $tool;
    }

    public function get(string $name): Tool
    {
        if (!isset($this->tools[$name])) {
            throw PraxoException::toolNotFound("tool not found: {$name}");
        }
        return $this->tools[$name];
    }

    public function contains(string $name): bool
    {
        return isset($this->tools[$name]);
    }

    public function specs(): array
    {
        $specs = array_map(
            static function (Tool $tool): ToolSpec {
                if ($tool instanceof SpecProvider) {
                    return $tool->spec();
                }
                if (method_exists($tool, 'spec')) {
                    return $tool->spec();
                }
                return new ToolSpec(
                    $tool->name(),
                    $tool->description(),
                    property_exists($tool, 'parameters') ? $tool->parameters : null,
                    property_exists($tool, 'risk') ? $tool->risk : null,
                );
            },
            array_values($this->tools),
        );
        usort($specs, static fn (ToolSpec $left, ToolSpec $right): int => strcmp($left->name, $right->name));
        return $specs;
    }

    public function count(): int
    {
        return count($this->tools);
    }

    public function names(): array
    {
        $names = array_map(strval(...), array_keys($this->tools));
        sort($names, SORT_STRING);
        return $names;
    }
}

final class StaticModel implements Model
{
    public function __construct(private string $content)
    {
    }

    public function generate(Request $request): Response
    {
        return new Response(Message::assistant($this->content));
    }
}

final class AgentOptions
{
    public ?ToolRegistry $tools = null;
    public ?EventSink $events = null;
    public ?PolicyHook $policy = null;
    public string $systemPrompt = '';
    public array $memoryFiles = [];
    public ?ContextBudget $context = null;
    public array $middleware = [];
    public array $modelMiddleware = [];
    public ?StructuredOutput $structuredOutput = null;
    public array $allowedTools = [];
    public ?ToolSelector $toolSelector = null;
    public ?PiiRedactor $piiRedactor = null;
    public int $modelCallLimit = 0;
    public int $toolCallLimit = 0;
    public ?Model $fallbackModel = null;
    public ?string $toolChoice = null;
    public ?array $responseFormat = null;
    public int $maxSteps = 8;
    public int $maxTokens = 0;
    public mixed $cancellation = null;
    public int $maxParallelTools = 1;
    public mixed $batchToolInvoker = null;
    public array $interruptOn = [];
    public mixed $onInterruptDecision = null;
    public mixed $onInterrupt = null;
    public mixed $onStream = null;
    public bool $requirePolicy = false;
    public bool $requireToolScope = false;
    public ?float $deadline = null;
    public mixed $outcomeLedger = null;
    public mixed $lifecycle = null;

    public function __construct(public Model $model)
    {
    }
}
