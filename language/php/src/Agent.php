<?php

declare(strict_types=1);

namespace Praxo\Core;

final class Agent
{
    use AgentLifecycle;

    private static int $runSequence = 0;

    private string $systemPrompt;
    /** @var list<BaseMiddleware> */
    private array $middleware;
    /** @var list<callable> */
    private array $modelMiddleware;
    private ?array $governedTools = null;

    public function __construct(private AgentOptions $options, private ?ExecutionControls $candidate = null)
    {
        if ($candidate !== null) {
            $this->governedTools = $candidate->toolScope
                ?? ($candidate->allowAllRegisteredTools ? ($options->tools?->names() ?? []) : null);
            return;
        }
        if ($options->requirePolicy && $options->policy === null) {
            throw new PraxoException(
                'AGENT_INVALID_OPTIONS',
                'agent: require policy: policy is required',
            );
        }
        if ($options->requireToolScope && $options->allowedTools === []) {
            throw new PraxoException(
                'AGENT_INVALID_OPTIONS',
                'agent: require tool scope: allowedTools must not be empty',
            );
        }
        $memory = self::loadAgentsMd($options->memoryFiles);
        $this->systemPrompt = $memory === ''
            ? $options->systemPrompt
            : trim($options->systemPrompt . "\n\n" . $memory);
        $middleware = $options->middleware;
        if ($options->structuredOutput !== null) {
            $middleware[] = $options->structuredOutput;
        }
        if ($options->toolSelector !== null) {
            $middleware[] = new ToolSelectionMiddleware($options->toolSelector);
        }
        if ($options->piiRedactor !== null) {
            $middleware[] = new PiiMiddleware($options->piiRedactor);
        }
        if ($options->modelCallLimit > 0 || $options->toolCallLimit > 0) {
            $middleware[] = new CallLimitMiddleware($options->modelCallLimit, $options->toolCallLimit);
        }
        $this->middleware = self::mergeMiddleware($middleware);
        $this->modelMiddleware = $options->modelMiddleware;
        if ($options->fallbackModel !== null) {
            $this->modelMiddleware[] = ModelFallback::fallback($options->fallbackModel);
        }
    }

    public function run(Session $session, string $prompt): RunResult
    {
        return $this->runInternal($session, $prompt, null);
    }

    public function runStream(Session $session, string $prompt, callable $onDelta): RunResult
    {
        return $this->runInternal($session, $prompt, $onDelta);
    }

    private function executeRun(Session $session, string $prompt, mixed $onDelta): RunResult
    {
        $this->throwIfCancelled();
        $maxSteps = $this->options->maxSteps > 0 ? $this->options->maxSteps : 8;
        $runId = 'run-' . getmypid() . '-' . hrtime(true) . '-' . (++self::$runSequence);
        $messages = array_map(self::cloneMessage(...), $session->messages);
        if ($this->systemPrompt !== '') {
            array_unshift($messages, Message::text(Roles::SYSTEM, $this->systemPrompt));
        }
        $messages[] = Message::text(Roles::USER, $prompt);
        $usage = new Usage();

        $entered = [];
        try {
            $this->beforeRun($runId, $prompt, $entered);
        } catch (\Throwable $startupError) {
            $this->afterRun($entered, null, self::asPraxoException($startupError));
            throw $startupError;
        }
        $afterRunInvoked = false;
        $completionStarted = false;
        try {
            $this->emit('run.started', $session->id, $runId);
            for ($step = 1; $step <= $maxSteps; $step++) {
                $this->throwIfCancelled();
                $this->authorize(new Action('model.generate', $session->id));
                $messages = $this->compact($messages);
                $request = new Request(
                    messages: $messages,
                    tools: $this->toolSpecs(),
                    toolChoice: $this->options->toolChoice,
                    responseFormat: $this->options->responseFormat,
                );
                $call = new ModelCall(runId: $runId, sessionId: $session->id, request: $request);
                $this->beforeModel($call);
                if ($call->skip) {
                    $response = $call->response
                        ?? throw new PraxoException('AGENT_MIDDLEWARE', 'agent: model middleware skipped without a response');
                } elseif ($onDelta !== null) {
                    if (!$this->options->model instanceof StreamingModel) {
                        throw $this->candidate !== null ? ExecutionFailure::at('model.unsupported')
                            : new PraxoException('AGENT_STREAM', 'agent: model does not support streaming');
                    }
                    $deliver = $this->candidate === null ? $onDelta : static function (string $delta) use ($onDelta): void {
                        try {
                            $onDelta($delta);
                        } catch (\Throwable $error) {
                            throw ExecutionFailure::at('stream.deliver', $error);
                        }
                    };
                    try {
                        $response = $this->options->model->generateStream($call->request, $deliver);
                    } catch (\Throwable $error) {
                        throw $this->candidate !== null ? ExecutionFailure::at('model.stream', $error) : $error;
                    }
                } else {
                    $response = $this->generate($call->request);
                }
                $this->throwIfCancelled();
                $this->afterModel($call, $response);
                $usage = $usage->plus($response->usage);
                if ($this->options->maxTokens > 0
                    && $usage->inputTokens + $usage->outputTokens > $this->options->maxTokens) {
                    throw PraxoException::maxTokens();
                }
                $messages[] = $response->message;
                if ($response->message->toolCalls === []) {
                    $result = new RunResult(
                        runId: $runId,
                        output: $response->message->content ?? '',
                        steps: $step,
                        usage: $usage,
                    );
                    $afterRunInvoked = true;
                    $cleanupError = $this->afterRun($entered, $result, null);
                    if ($cleanupError !== null) {
                        throw $cleanupError;
                    }
                    $completionStarted = true;
                    $this->emit('run.completed', $session->id, $runId);
                    return $result;
                }
                $toolCalls = $response->message->toolCalls;
                if ($this->options->batchToolInvoker !== null) {
                    $prepared = [];
                    foreach ($toolCalls as $toolCall) {
                        $this->throwIfCancelled();
                        $prepared[] = $this->prepareTool($toolCall, $runId, $session->id);
                    }
                    $invocable = [];
                    $invocableIndexes = [];
                    foreach ($prepared as $index => $entry) {
                        if (!$entry['skip']) {
                            $invocable[] = $entry;
                            $invocableIndexes[] = $index;
                        }
                    }
                    $values = ($this->options->batchToolInvoker)(
                        $invocable,
                        $this->options->maxParallelTools,
                    );
                    $byIndex = [];
                    foreach ($invocable as $position => $entry) {
                        $byIndex[$invocableIndexes[$position]] = $values[$position] ?? null;
                    }
                    foreach ($prepared as $index => $entry) {
                        if ($entry['skip']) {
                            $messages[] = $this->completePreparedTool(
                                $entry,
                                $entry['value'],
                                $entry['error'],
                            );
                        } else {
                            $messages[] = $this->completePreparedTool(
                                $entry,
                                $byIndex[$index],
                            );
                        }
                    }
                } else {
                    foreach ($toolCalls as $toolCall) {
                        $this->throwIfCancelled();
                        $messages[] = $this->invokeTool($toolCall, $runId, $session->id);
                    }
                }
            }
            throw PraxoException::maxSteps();
        } catch (\Throwable $error) {
            if (!$afterRunInvoked) {
                $this->afterRun($entered, null, self::asPraxoException($error));
            }
            if ($this->candidate !== null && !$completionStarted) {
                try {
                    $this->emit('run.failed', $session->id, $runId, ExecutionFailure::project($error));
                } catch (\Throwable) {
                }
            } elseif ($this->candidate === null) {
                $this->emit('run.failed', $session->id, $runId, ['error' => $error->getMessage()]);
            }
            throw $error;
        }
    }

    /** @param list<Message> $messages @return list<Message> */
    private function compact(array $messages): array
    {
        if ($this->options->context === null || $this->options->context->maxTokens === 0) {
            return $messages;
        }
        [$output, $ok] = $this->options->context->compact($messages);
        if (!$ok) {
            throw PraxoException::contextBudget();
        }
        return $output;
    }

    /** @return list<ToolSpec> */
    private function toolSpecs(): array
    {
        if ($this->options->tools === null) {
            return [];
        }
        $specs = $this->options->tools->specs();
        if ($this->governedTools === null && $this->options->allowedTools === []) {
            return $specs;
        }
        return array_values(array_filter(
            $specs,
            fn (ToolSpec $spec): bool => $this->toolAllowed($spec->name),
        ));
    }

    private function toolAllowed(string $name): bool
    {
        if ($this->governedTools !== null) {
            return in_array($name, $this->governedTools, true)
                && ($this->options->allowedTools === [] || in_array($name, $this->options->allowedTools, true));
        }
        return $this->options->allowedTools === []
            || in_array($name, $this->options->allowedTools, true);
    }

    private function generate(Request $request): Response
    {
        $handler = function (Request $req): Response {
            try {
                return $this->options->model->generate($req);
            } catch (\Throwable $error) {
                throw $this->candidate !== null ? ExecutionFailure::at('model.generate', $error) : $error;
            }
        };
        foreach (array_reverse($this->modelMiddleware) as $middleware) {
            $handler = $middleware($handler);
        }
        return $handler($request);
    }

    private function invokeTool(ToolCall $call, string $runId, string $sessionId): Message
    {
        return $this->executePreparedTool($this->prepareTool($call, $runId, $sessionId));
    }

    /** @return array<string, mixed> */
    private function prepareTool(ToolCall $call, string $runId, string $sessionId): array
    {
        $this->throwIfCancelled();
        if (!$this->toolAllowed($call->name)) {
            throw new PraxoException('AGENT_TOOL_NOT_ALLOWED', "agent: tool {$call->name} is not allowed");
        }
        $originalName = $call->name;
        $originalArguments = self::copyArguments($call->arguments);
        $this->authorize(new Action('tool.invoke', $sessionId, $originalName, $originalArguments));
        $middlewareCall = new MiddlewareToolCall($runId, $sessionId, $call);
        $this->beforeTool($middlewareCall);
        $finalCall = $middlewareCall->call;
        if (!$this->toolAllowed($finalCall->name)) {
            throw new PraxoException(
                'AGENT_TOOL_NOT_ALLOWED',
                "agent: tool {$finalCall->name} is not allowed",
            );
        }
        if ($middlewareCall->skip) {
            return [
                'middleware' => $middlewareCall,
                'call' => $finalCall,
                'skip' => true,
                'value' => $middlewareCall->result,
                'error' => $middlewareCall->error,
            ];
        }
        $interrupt = $this->applyInterrupt($middlewareCall, $runId, $sessionId);
        $finalCall = $middlewareCall->call;
        if ($interrupt['skip']) {
            return [
                'middleware' => $middlewareCall,
                'call' => $finalCall,
                'skip' => true,
                'value' => $interrupt['value'],
                'error' => null,
            ];
        }
        if (!$this->toolAllowed($finalCall->name)) {
            throw new PraxoException(
                'AGENT_TOOL_NOT_ALLOWED',
                "agent: tool {$finalCall->name} is not allowed",
            );
        }
        $changed = $finalCall->name !== $originalName
            || Json::encode($finalCall->arguments) !== Json::encode($originalArguments);
        if ($changed) {
            $this->authorize(new Action(
                'tool.invoke',
                $sessionId,
                $finalCall->name,
                $finalCall->arguments,
            ));
        }
        $this->throwIfCancelled();
        $execution = new ToolCall(
            $finalCall->id,
            $finalCall->name,
            self::copyArguments($finalCall->arguments),
        );
        $tools = $this->options->tools
            ?? throw PraxoException::toolNotFound("tool {$execution->name} is not registered");
        $tool = $tools->get($execution->name);
        $this->emit('tool.call', $sessionId, $runId, [
            'name' => $execution->name,
            'arguments' => $execution->arguments,
        ]);
        return [
            'middleware' => $middlewareCall,
            'call' => $execution,
            'skip' => false,
            'tool' => $tool,
        ];
    }

    /** @return array<string, mixed> */
    private function applyInterrupt(
        MiddlewareToolCall $middlewareCall,
        string $runId,
        string $sessionId,
    ): array {
        $call = $middlewareCall->call;
        if (!in_array($call->name, $this->options->interruptOn, true)) {
            return ['skip' => false];
        }
        if ($this->options->onInterruptDecision === null && $this->options->onInterrupt === null) {
            throw PraxoException::interruptUnhandled();
        }
        $this->emit('tool.interrupt', $sessionId, $runId, [
            'name' => $call->name,
            'arguments' => $call->arguments,
        ]);
        $interrupt = new Interrupt($runId, $sessionId, $call);
        if ($this->options->onInterruptDecision !== null) {
            $decision = ($this->options->onInterruptDecision)($interrupt);
            if (!$decision instanceof InterruptDecision) {
                throw PraxoException::interruptDecisionInvalid('agent: invalid interrupt decision');
            }
            switch ($decision->action) {
                case InterruptAction::APPROVE:
                    return ['skip' => false];
                case InterruptAction::EDIT:
                    if ($decision->arguments === null) {
                        throw PraxoException::interruptDecisionInvalid('agent: edit requires arguments');
                    }
                    $middlewareCall->call = new ToolCall(
                        $call->id,
                        $call->name,
                        $decision->arguments,
                    );
                    return ['skip' => false];
                case InterruptAction::REJECT:
                    throw PraxoException::approvalDenied(
                        "agent: tool call denied by approval: {$call->name}: {$decision->reason}",
                    );
                case InterruptAction::RESPOND:
                    return ['skip' => true, 'value' => $decision->response];
                default:
                    throw PraxoException::interruptDecisionInvalid(
                        "agent: invalid interrupt decision: {$decision->action}",
                    );
            }
        }
        if (!($this->options->onInterrupt)($interrupt)) {
            throw PraxoException::approvalDenied(
                "agent: tool call denied by approval: {$call->name}",
            );
        }
        return ['skip' => false];
    }

    /** @param array<string, mixed> $prepared */
    private function executePreparedTool(array $prepared): Message
    {
        if ($prepared['skip']) {
            return $this->completePreparedTool(
                $prepared,
                $prepared['value'],
                $prepared['error'],
            );
        }
        try {
            $value = $prepared['tool']->invoke($prepared['call']->arguments);
            $error = null;
        } catch (PraxoException $exception) {
            $value = null;
            $error = $exception;
        } catch (\Throwable $exception) {
            throw $this->candidate !== null ? ExecutionFailure::at('tool.invoke', $exception) : $exception;
        }
        return $this->completePreparedTool($prepared, $value, $error);
    }

    /** @param array<string, mixed> $prepared */
    private function completePreparedTool(
        array $prepared,
        mixed $value,
        ?PraxoException $error = null,
    ): Message {
        $result = new ToolResult($value, $error);
        $this->afterTool($prepared['middleware'], $result);
        if ($result->error !== null) {
            throw $result->error;
        }
        try {
            return Message::tool(Json::encode($result->value), $prepared['call']->id);
        } catch (\Throwable $error) {
            throw $this->candidate !== null ? ExecutionFailure::at('tool.result', $error) : $error;
        }
    }

    private static function copyArguments(array $arguments): array
    {
        return Json::decode(Json::encode($arguments)) ?? [];
    }

    private function throwIfCancelled(): void
    {
        if ($this->options->cancellation !== null && ($this->options->cancellation)()) {
            throw new PraxoException('AGENT_CANCELLED', 'agent: cancelled');
        }
    }

    private function authorize(Action $action): void
    {
        if ($this->options->policy === null) {
            return;
        }
        try {
            $decision = $this->options->policy->authorize($action);
        } catch (\Throwable $error) {
            throw $this->candidate !== null ? ExecutionFailure::at('policy.authorize', $error) : $error;
        }
        if (!$decision->allowed) {
            throw new PraxoException(
                'AGENT_POLICY_DENIED',
                "agent: {$action->kind} denied: {$decision->reason}",
            );
        }
    }

}
