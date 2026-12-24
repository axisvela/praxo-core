<?php

declare(strict_types=1);

namespace Praxo\Core\Contract04;

use Praxo\Core\Action;
use Praxo\Core\Agent;
use Praxo\Core\AgentOptions;
use Praxo\Core\BaseMiddleware;
use Praxo\Core\Decision;
use Praxo\Core\Event;
use Praxo\Core\EventSink;
use Praxo\Core\ExecutionFailure;
use Praxo\Core\FuncTool;
use Praxo\Core\Interrupt;
use Praxo\Core\InterruptAction;
use Praxo\Core\InterruptDecision;
use Praxo\Core\Json;
use Praxo\Core\Message;
use Praxo\Core\MiddlewareToolCall;
use Praxo\Core\Model;
use Praxo\Core\PolicyHook;
use Praxo\Core\PraxoException;
use Praxo\Core\Request;
use Praxo\Core\Response;
use Praxo\Core\Session;
use Praxo\Core\ToolCall;
use Praxo\Core\ToolRegistry;

final class Governance
{
    public const SUPPORTED_SEAMS = [];
    public const SEAM_REASON = [
        'on-tool-call' => 'php has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization',
    ];

    private static function copy(mixed $value): mixed
    {
        if (!is_array($value) && !is_object($value)) {
            return $value;
        }
        return Json::decode(Json::encode($value));
    }

    private static function nestedValue(array $arguments, string $path): array
    {
        $current = $arguments;
        foreach (explode('.', $path) as $part) {
            if (!is_array($current) || !array_key_exists($part, $current)) {
                return [null, false];
            }
            $current = $current[$part];
        }
        return [$current, true];
    }

    private static function deepMerge(array $target, array $patch): array
    {
        foreach ($patch as $key => $value) {
            if (is_array($value) && isset($target[$key]) && is_array($target[$key])
                && !array_is_list($value) && !array_is_list($target[$key])) {
                $target[$key] = self::deepMerge($target[$key], $value);
            } else {
                $target[$key] = self::copy($value);
            }
        }
        return $target;
    }

    private static function runVector(array $vector): object
    {
        $state = new class {
            public array $invocations = [];
            public array $events = [];
            public array $policyToolNames = [];
            public ?\Throwable $error = null;
            public ?string $output = null;
        };
        $registry = new ToolRegistry();
        foreach (($vector['tools'] ?? []) as $name) {
            $registry->register(new FuncTool($name, $name, static function (array $arguments) use ($state, $name): mixed {
                $state->invocations[] = [$name, Governance::copyPublic($arguments)];
                return Governance::copyPublic($arguments);
            }));
        }
        $sink = new class ($state) implements EventSink {
            public function __construct(private readonly object $state)
            {
            }

            public function emit(Event $event): void
            {
                $this->state->events[] = $event->type;
            }
        };
        $policy = new class ($vector['policy'] ?? [], $vector['policyErrorOnTool'] ?? null, $state) implements PolicyHook {
            public function __construct(
                private readonly array $spec,
                private readonly ?string $errorTool,
                private readonly object $state,
            ) {
            }

            public function authorize(Action $action): Decision
            {
                if ($action->kind === 'model.generate') {
                    return Decision::allow('model');
                }
                if ($action->kind !== 'tool.invoke') {
                    return Decision::deny('unsupported action');
                }
                $name = (string) $action->toolName;
                $this->state->policyToolNames[] = $name;
                if ($this->errorTool !== null && $name === $this->errorTool) {
                    throw PraxoException::policy('policy backend unavailable');
                }
                if (in_array($name, $this->spec['denyTools'] ?? [], true)) {
                    return Decision::deny('candidate deny');
                }
                $arguments = $action->arguments ?? [];
                $allowValues = $this->spec['allowValues'] ?? [];
                if (isset($this->spec['allowNestedPath'])) {
                    [$value, $found] = Governance::nestedValuePublic($arguments, (string) $this->spec['allowNestedPath']);
                    $allowed = $found && in_array($value, $allowValues, true);
                    return new Decision($allowed, 'candidate nested value denied');
                }
                if (isset($this->spec['allowArgument'])) {
                    $key = (string) $this->spec['allowArgument'];
                    $allowed = array_key_exists($key, $arguments)
                        && in_array($arguments[$key], $allowValues, true);
                    return new Decision($allowed, 'candidate value denied');
                }
                return Decision::allow('candidate');
            }
        };

        $steps = array_map(static fn (array $step): array => Governance::copyPublic($step), $vector['script'] ?? []);
        $model = new class ($steps) implements Model {
            public function __construct(private array $steps)
            {
            }

            public function generate(Request $request): Response
            {
                $step = array_shift($this->steps);
                if ($step === null) {
                    throw new \RuntimeException('governance candidate: script exhausted');
                }
                $calls = [];
                foreach (($step['toolCalls'] ?? []) as $call) {
                    $calls[] = new ToolCall(
                        (string) ($call['id'] ?? ''),
                        (string) ($call['name'] ?? ''),
                        is_array($call['arguments'] ?? null) ? $call['arguments'] : [],
                    );
                }
                return new Response(Message::assistant((string) ($step['content'] ?? ''), $calls));
            }
        };
        $options = new AgentOptions($model);
        $options->tools = $registry;
        $options->events = $sink;
        $options->policy = $policy;
        $options->maxSteps = (int) ($vector['maxSteps'] ?? 8);
        $options->allowedTools = array_values($vector['tools'] ?? []);
        $patch = $vector['beforeToolPatch'] ?? null;
        $deepPatch = $vector['beforeToolDeepPatch'] ?? null;
        $rename = $vector['beforeToolRename'] ?? null;
        if ($patch !== null || $deepPatch !== null || $rename !== null) {
            $options->middleware = [new class ($patch, $deepPatch, $rename) extends BaseMiddleware {
                public function __construct(
                    private readonly mixed $patch,
                    private readonly mixed $deepPatch,
                    private readonly mixed $rename,
                ) {
                }

                public function beforeTool(MiddlewareToolCall $call): void
                {
                    if ($this->patch !== null) {
                        foreach ($this->patch as $key => $value) {
                            $call->call->arguments[$key] = Governance::copyPublic($value);
                        }
                    }
                    if ($this->deepPatch !== null) {
                        $call->call->arguments = Governance::deepMergePublic($call->call->arguments, $this->deepPatch);
                    }
                    if ($this->rename !== null) {
                        $call->call->name = (string) $this->rename;
                    }
                }
            }];
        }
        if (isset($vector['interrupt'])) {
            $toolName = (string) ($vector['interruptTool'] ?? ($vector['tools'][0] ?? ''));
            $options->interruptOn = [$toolName];
            $approvalPatch = $vector['approvalCallbackPatch'] ?? null;
            $options->onInterruptDecision = static function (Interrupt $interrupt) use ($vector, $approvalPatch): InterruptDecision {
                if ($approvalPatch !== null) {
                    foreach ($approvalPatch as $key => $value) {
                        $interrupt->call->arguments[$key] = Governance::copyPublic($value);
                    }
                }
                $action = (string) $vector['interrupt'];
                if ($action === 'approve') {
                    return new InterruptDecision(InterruptAction::APPROVE);
                }
                if ($action === 'edit') {
                    return new InterruptDecision(
                        InterruptAction::EDIT,
                        is_array($vector['interruptArguments'] ?? null) ? $vector['interruptArguments'] : [],
                    );
                }
                if ($action === 'reject') {
                    return new InterruptDecision(InterruptAction::REJECT, reason: 'candidate reject');
                }
                if ($action === 'respond') {
                    return new InterruptDecision(InterruptAction::RESPOND, response: 'human answer');
                }
                throw new \InvalidArgumentException("unknown interrupt {$action}");
            };
        }
        try {
            $result = (new Agent($options))->run(new Session('s1'), 'go');
            $state->output = $result->output;
        } catch (\Throwable $error) {
            $state->error = $error;
        }
        return $state;
    }

    public static function copyPublic(mixed $value): mixed
    {
        return self::copy($value);
    }

    public static function nestedValuePublic(array $arguments, string $path): array
    {
        return self::nestedValue($arguments, $path);
    }

    public static function deepMergePublic(array $target, array $patch): array
    {
        return self::deepMerge($target, $patch);
    }

    private static function errorCode(?\Throwable $error): ?string
    {
        if ($error === null) {
            return null;
        }
        if ($error instanceof ExecutionFailure) {
            return $error->praxoCode;
        }
        if ($error instanceof PraxoException) {
            return $error->praxoCode;
        }
        return null;
    }

    private static function errorMessage(\Throwable $error): string
    {
        $parts = [$error->getMessage()];
        $previous = $error;
        while (($previous = $previous->getPrevious()) !== null) {
            $parts[] = $previous->getMessage();
        }
        return implode(' | ', $parts);
    }

    private static function outcomeProblem(array $outcome, object $result): ?string
    {
        $error = $result->error;
        if (($outcome['error'] ?? false) === true) {
            if ($error === null) {
                return 'expected an error';
            }
            $contains = $outcome['errorContains'] ?? null;
            if ($contains !== null && !str_contains(self::errorMessage($error), (string) $contains)) {
                return 'error ' . self::errorMessage($error) . ' lacks ' . $contains;
            }
            $code = $outcome['errorCode'] ?? null;
            if ($code !== null && self::errorCode($error) !== $code) {
                return 'error code ' . (string) self::errorCode($error) . ' != ' . $code;
            }
        } elseif ($error !== null) {
            return 'unexpected error ' . self::errorMessage($error);
        }
        if (isset($outcome['output']) && $result->output !== $outcome['output']) {
            return 'output mismatch';
        }
        $expectedInvocations = (int) ($outcome['toolInvocations'] ?? 0);
        if (count($result->invocations) !== $expectedInvocations) {
            return 'invocations ' . count($result->invocations) . ' != ' . $expectedInvocations;
        }
        if (isset($outcome['invokedArguments'])) {
            foreach ($outcome['invokedArguments'] as $index => $expected) {
                $actual = $result->invocations[$index][1] ?? null;
                if (Json::encode($actual) !== Json::encode($expected)) {
                    return 'invoked arguments mismatch';
                }
            }
        }
        if (isset($outcome['events']) && $result->events !== $outcome['events']) {
            return 'events mismatch';
        }
        if (isset($outcome['invokedToolNames'])) {
            foreach ($outcome['invokedToolNames'] as $index => $expected) {
                if (($result->invocations[$index][0] ?? null) !== $expected) {
                    return 'invoked tool names mismatch';
                }
            }
        }
        if (isset($outcome['lastAuthorizedToolName'])) {
            $names = $result->policyToolNames;
            $last = $names === [] ? null : $names[count($names) - 1];
            if ($last !== $outcome['lastAuthorizedToolName']) {
                return 'last authorized tool mismatch';
            }
        }
        return null;
    }

    public static function vectorProblems(array $vector, object $result): array
    {
        $expect = $vector['expect'] ?? [];
        $accepted = $expect['acceptedOutcomes'] ?? [];
        if (is_array($accepted) && $accepted !== []) {
            $problems = [];
            foreach ($accepted as $outcome) {
                $problem = self::outcomeProblem($outcome, $result);
                if ($problem === null) {
                    return [];
                }
                $problems[] = ($outcome['name'] ?? '') . ': ' . $problem;
            }
            return ['no accepted outcome matched: ' . implode('; ', $problems)];
        }
        $problem = self::outcomeProblem($expect, $result);
        return $problem === null ? [] : [$problem];
    }

    public static function commonVectors(array $fixture): array
    {
        return array_values(array_filter(
            $fixture['vectors'] ?? [],
            static fn (array $vector): bool => ($vector['scope'] ?? '') === 'common',
        ));
    }

    public static function runVectorPublic(array $vector): object
    {
        return self::runVector($vector);
    }

    public static function evaluateFixture(array $fixture): array
    {
        $passed = [];
        $skipped = [];
        $failures = [];
        foreach (($fixture['vectors'] ?? []) as $vector) {
            $seam = $vector['requiresSeam'] ?? null;
            if ($seam !== null && !in_array($seam, self::SUPPORTED_SEAMS, true)) {
                if (!array_key_exists($seam, self::SEAM_REASON)) {
                    throw new \RuntimeException("missing seam reason for {$seam}");
                }
                $skipped[] = $vector['id'];
                continue;
            }
            if (($vector['scope'] ?? '') !== 'common') {
                continue;
            }
            if ($seam !== null) {
                throw new \RuntimeException('common vector declares unsupported seam');
            }
            $result = self::runVector($vector);
            $problems = self::vectorProblems($vector, $result);
            if ($problems === []) {
                $passed[] = $vector['id'];
            } else {
                $failures[] = ['id' => $vector['id'], 'problems' => $problems];
            }
        }
        return ['passed' => $passed, 'skipped' => $skipped, 'failures' => $failures];
    }

    public static function runCommonVectors(array $fixture): array
    {
        $common = self::commonVectors($fixture);
        if (count($common) !== 11) {
            throw new \RuntimeException('expected 11 common vectors, got ' . count($common));
        }
        $report = self::evaluateFixture($fixture);
        if ($report['failures'] !== []) {
            throw new \RuntimeException('governance vectors failed: ' . Json::encode($report['failures']));
        }
        return $report;
    }
}
