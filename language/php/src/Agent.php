<?php

declare(strict_types=1);

namespace Praxo\Core;

final class Agent
{
    use AgentLifecycle;
    use AgentObservation;

    private static int $runSequence = 0;

    private string $systemPrompt;
    /** @var list<BaseMiddleware> */
    private array $middleware;
    /** @var list<callable> */
    private array $modelMiddleware;
    private ?array $governedTools = null;
    /** @var array<string, Tool>|null */
    private ?array $governedToolBinding = null;

    public function __construct(private AgentOptions $options, private ?ExecutionControls $candidate = null)
    {
        if ($candidate !== null) {
            $this->governedTools = $candidate->toolScope
                ?? ($candidate->allowAllRegisteredTools ? ($options->tools?->names() ?? []) : null);
            if ($this->governedTools !== null) {
                $bindings = [];
                if ($options->tools !== null) {
                    foreach ($this->governedTools as $name) {
                        if ($options->tools->contains($name)) {
                            $bindings[$name] = $options->tools->get($name);
                        }
                    }
                }
                $this->governedToolBinding = $bindings;
            }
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

    private function executeRun(Session $session, string $prompt, mixed $onDelta, string $runId): RunResult
    {
        $maxSteps = $this->options->maxSteps > 0 ? $this->options->maxSteps : 8;
        $this->initializeLifecycleRun($runId, $session->id);
        $lifecycleStarted = false;
        $endLifecycleRun = function (?\Throwable $error = null) use (&$lifecycleStarted): void {
            if (!$lifecycleStarted) {
                return;
            }
            $lifecycleStarted = false;
            $this->observeLifecycle(
                LifecycleKinds::RUN,
                LifecyclePhases::END,
                '',
                '',
                $error,
            );
        };
        try {
            $this->throwIfCancelled();
        } catch (\Throwable $error) {
            $code = $error instanceof ExecutionFailure || $error instanceof PraxoException
                ? $error->praxoCode
                : ExecutionFailure::project($error)['code'];
            try {
                $this->recordOutcome(
                    $runId,
                    $session->id,
                    $code === 'AGENT_CANCELLED' ? 'cancelled' : 'failed',
                    $code,
                );
            } catch (\Throwable $ledgerError) {
                ExecutionSecondaryErrors::attach($error, self::secondaryError($ledgerError));
            }
            throw $error;
        }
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
            $afterRunError = $this->afterRun($entered, null, self::asPraxoException($startupError));
            ExecutionSecondaryErrors::attach($startupError, self::secondaryError($afterRunError));
            throw $startupError;
        }
        $afterRunInvoked = false;
        $completionStarted = false;
        try {
            $this->emitStream($runId, $session->id, StreamKinds::VALUES, 0, [
                'prompt' => $prompt,
                'messages' => count($messages),
            ]);
            $this->emit('run.started', $session->id, $runId);
            $lifecycleStarted = true;
            $this->observeLifecycle(LifecycleKinds::RUN, LifecyclePhases::START);
            for ($step = 1; $step <= $maxSteps; $step++) {
                $modelActionId = $runId . ':model:' . $step;
                $this->observeLifecycle(
                    LifecycleKinds::MODEL_ACTION,
                    LifecyclePhases::START,
                    $modelActionId,
                );
                $modelActionEnded = false;
                $endModelAction = function (?\Throwable $error = null) use (
                    &$modelActionEnded,
                    $modelActionId,
                ): void {
                    if ($modelActionEnded) {
                        return;
                    }
                    $modelActionEnded = true;
                    $this->observeLifecycle(
                        LifecycleKinds::MODEL_ACTION,
                        LifecyclePhases::END,
                        $modelActionId,
                        '',
                        $error,
                    );
                };
                try {
                    $this->throwIfCancelled();
                    $this->authorize(new Action('model.generate', $session->id), $modelActionId);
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
                    } else {
                        $attemptId = $this->nextLifecycleAttemptId($modelActionId, 'model');
                        $this->observeLifecycle(
                            LifecycleKinds::MODEL_ATTEMPT,
                            LifecyclePhases::START,
                            $modelActionId,
                            $attemptId,
                        );
                        try {
                            if ($onDelta !== null) {
                                $deliver = $this->candidate === null ? $onDelta : static function (string $delta) use ($onDelta): void {
                                    try {
                                        $onDelta($delta);
                                    } catch (\Throwable $error) {
                                        throw ExecutionFailure::at('stream.deliver', $error);
                                    }
                                };
                                $response = $this->generateStream($call->request, $deliver);
                            } else {
                                $response = $this->generate($call->request);
                            }
                            $this->observeLifecycle(
                                LifecycleKinds::MODEL_ATTEMPT,
                                LifecyclePhases::END,
                                $modelActionId,
                                $attemptId,
                            );
                        } catch (\Throwable $attemptError) {
                            $this->observeLifecycle(
                                LifecycleKinds::MODEL_ATTEMPT,
                                LifecyclePhases::END,
                                $modelActionId,
                                $attemptId,
                                $attemptError,
                            );
                            throw $attemptError;
                        }
                    }
                    $this->throwIfCancelled();
                    $this->afterModel($call, $response);
                    $this->emitStream($runId, $session->id, StreamKinds::MESSAGES, $step, $response->message);
                    $usage = $usage->plus($response->usage);
                    if ($this->options->maxTokens > 0
                        && $usage->inputTokens + $usage->outputTokens > $this->options->maxTokens) {
                        throw PraxoException::maxTokens();
                    }
                    if ($response->message->toolCalls === []) {
                        $messages[] = $response->message;
                        $result = new RunResult(
                            runId: $runId,
                            output: $response->message->content ?? '',
                            steps: $step,
                            usage: $usage,
                        );
                        $endModelAction();
                        $afterRunInvoked = true;
                        $cleanupError = $this->afterRun($entered, $result, null);
                        if ($cleanupError !== null) {
                            throw $cleanupError;
                        }
                        $this->throwIfCancelled();
                        $this->emitStream(
                            $runId,
                            $session->id,
                            StreamKinds::CHECKPOINT,
                            $result->steps,
                            $result,
                        );
                        $completionStarted = true;
                        $this->emit('run.completed', $session->id, $runId);
                        try {
                            $this->recordOutcome($runId, $session->id, 'succeeded', 'OK');
                        } catch (\Throwable $ledgerError) {
                            ExecutionSecondaryErrors::attachResult($result, self::secondaryError($ledgerError));
                        }
                        $endLifecycleRun();
                        return $result;
                    }
                    $endModelAction();
                } catch (\Throwable $modelError) {
                    $endModelAction($modelError);
                    throw $modelError;
                }
                $toolCalls = $response->message->toolCalls;
                $prepared = [];
                foreach ($toolCalls as $toolIndex => $toolCall) {
                    $this->throwIfCancelled();
                    $prepared[] = $this->prepareTool($toolCall, $runId, $session->id, $step, $toolIndex);
                }
                $messages[] = self::effectiveAssistantMessage($response->message, $prepared);
                $outcomes = $this->runPreparedTools($prepared);
                $firstError = null;
                foreach ($prepared as $index => $entry) {
                    $outcome = $outcomes[$index];
                    $result = new ToolResult($outcome['value'], $outcome['error']);
                    $afterToolError = null;
                    try {
                        $this->afterTool($entry['middleware'], $result);
                    } catch (\Throwable $error) {
                        $afterToolError = $error;
                        $firstError ??= $error;
                    }
                    $taskData = [
                        'status' => 'end',
                        'name' => $entry['call']->name,
                        'result' => $result->value,
                    ];
                    if ($result->error !== null) {
                        $taskData['error'] = $result->error->getMessage();
                    }
                    try {
                        $this->emitStream(
                            $runId,
                            $session->id,
                            StreamKinds::TASKS,
                            $step,
                            $taskData,
                        );
                    } catch (\Throwable $streamError) {
                        if ($firstError !== null) {
                            throw $firstError;
                        }
                        throw $streamError;
                    }
                    if ($afterToolError !== null) {
                        continue;
                    }
                    if ($result->error !== null && $firstError === null) {
                        $firstError = $result->error;
                    }
                    if ($firstError !== null) {
                        continue;
                    }
                    try {
                        $messages[] = Message::tool(Json::encode($result->value), $entry['call']->id);
                    } catch (\Throwable $error) {
                        throw $this->candidate !== null
                            ? ExecutionFailure::at('tool.result', $error)
                            : $error;
                    }
                    $this->emitStream($runId, $session->id, StreamKinds::UPDATES, $step, [
                        'messages' => count($messages),
                        'tool' => $entry['call']->name,
                    ]);
                }
                if ($firstError !== null) {
                    throw $firstError;
                }
            }
            throw PraxoException::maxSteps();
        } catch (\Throwable $error) {
            $finalError = $error;
            $deadlineCode = $finalError instanceof ExecutionFailure || $finalError instanceof PraxoException
                ? $finalError->praxoCode
                : '';
            if (ExecutionDeadline::expired() && $deadlineCode !== 'AGENT_DEADLINE_EXCEEDED') {
                $mapped = PraxoException::deadlineExceeded($finalError);
                ExecutionSecondaryErrors::attach($mapped, self::secondaryError($finalError));
                $finalError = $mapped;
            }
            if (!$afterRunInvoked) {
                $afterRunError = $this->afterRun($entered, null, self::asPraxoException($finalError));
                ExecutionSecondaryErrors::attach($finalError, self::secondaryError($afterRunError));
            }
            $cancelled = ($finalError instanceof ExecutionFailure || $finalError instanceof PraxoException)
                && $finalError->praxoCode === 'AGENT_CANCELLED';
            if ($cancelled && !$completionStarted) {
                try {
                    $this->emitStream($runId, $session->id, StreamKinds::VALUES, 0, [
                        'status' => 'cancelled',
                        'reason' => 'AGENT_CANCELLED',
                    ]);
                } catch (\Throwable $projectionError) {
                    ExecutionSecondaryErrors::attach($finalError, self::secondaryError($projectionError));
                }
            }
            if ($this->candidate !== null && !$completionStarted) {
                try {
                    $this->emit('run.failed', $session->id, $runId, ExecutionFailure::project($finalError));
                } catch (\Throwable $reportingError) {
                    ExecutionSecondaryErrors::attach($finalError, self::secondaryError($reportingError));
                }
            } elseif ($this->candidate === null) {
                try {
                    $this->emit('run.failed', $session->id, $runId, ['error' => $finalError->getMessage()]);
                } catch (\Throwable $reportingError) {
                    ExecutionSecondaryErrors::attach($finalError, self::secondaryError($reportingError));
                }
            }
            $state = $cancelled ? 'cancelled' : 'failed';
            $reason = $cancelled
                ? 'AGENT_CANCELLED'
                : ExecutionFailure::project($finalError)['code'];
            try {
                $this->recordOutcome($runId, $session->id, $state, $reason);
            } catch (\Throwable $ledgerError) {
                ExecutionSecondaryErrors::attach($finalError, self::secondaryError($ledgerError));
            }
            $endLifecycleRun($finalError);
            throw $finalError;
        }
    }

    private static function secondaryError(?\Throwable $error): ?\Throwable
    {
        $current = $error;
        for ($depth = 0; $depth < 8; $depth++) {
            if (!$current instanceof ExecutionFailure) {
                break;
            }
            $previous = $current->getPrevious();
            if ($previous === null) {
                break;
            }
            $current = $previous;
        }
        return $current;
    }

    private function recordOutcome(
        string $runId,
        string $sessionId,
        string $state,
        string $reason,
    ): void {
        $ledger = $this->options->outcomeLedger;
        if ($ledger === null) {
            return;
        }
        $record = new OutcomeRecord(
            $runId,
            $sessionId,
            $state,
            $reason,
            EffectCertainty::UNKNOWN,
            false,
        );
        if ($ledger instanceof OutcomeLedger) {
            $ledger->recordOutcome($record);
            return;
        }
        if (is_callable($ledger)) {
            $ledger($record);
            return;
        }
        if (is_object($ledger) && method_exists($ledger, 'recordOutcome')) {
            $ledger->recordOutcome($record);
            return;
        }
        throw new \InvalidArgumentException('execution: outcome ledger requires recordOutcome');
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
        if ($this->governedToolBinding !== null) {
            $specs = array_map(
                static fn (Tool $tool): ToolSpec => self::toolSpecFor($tool),
                array_values($this->governedToolBinding),
            );
            usort($specs, static fn (ToolSpec $left, ToolSpec $right): int => strcmp($left->name, $right->name));
            return array_values(array_filter(
                $specs,
                fn (ToolSpec $spec): bool => $this->toolAllowed($spec->name),
            ));
        }
        if ($this->options->tools === null) {
            return [];
        }
        $specs = $this->options->tools->specs();
        if ($this->options->allowedTools === []) {
            return $specs;
        }
        return array_values(array_filter(
            $specs,
            fn (ToolSpec $spec): bool => $this->toolAllowed($spec->name),
        ));
    }

    private static function toolSpecFor(Tool $tool): ToolSpec
    {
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
        return $this->runModelMiddleware($request, function (Request $req): Response {
            try {
                return $this->options->model->generate($req);
            } catch (\Throwable $error) {
                throw $this->candidate !== null ? ExecutionFailure::at('model.generate', $error) : $error;
            }
        });
    }

    private function generateStream(Request $request, callable $deliver): Response
    {
        return $this->runModelMiddleware($request, function (Request $req) use ($deliver): Response {
            if (!$this->options->model instanceof StreamingModel) {
                throw $this->candidate !== null
                    ? ExecutionFailure::at('model.unsupported')
                    : new PraxoException('AGENT_STREAM', 'agent: model does not support streaming');
            }
            try {
                return $this->options->model->generateStream($req, $deliver);
            } catch (\Throwable $error) {
                throw $this->candidate !== null ? ExecutionFailure::at('model.stream', $error) : $error;
            }
        });
    }

    private function runModelMiddleware(Request $request, callable $terminal): Response
    {
        $handler = $terminal;
        foreach (array_reverse($this->modelMiddleware) as $middleware) {
            $handler = $middleware($handler);
        }
        return $handler($request);
    }

    private function emitStream(
        string $runId,
        string $sessionId,
        string $kind,
        int $step,
        mixed $data,
    ): void {
        if ($this->options->onStream === null) {
            return;
        }
        $part = new StreamPart($runId, $sessionId, $kind, $step, $data);
        try {
            ($this->options->onStream)($part);
        } catch (\Throwable $error) {
            throw $this->candidate === null
                ? $error
                : ExecutionFailure::at('stream.deliver', $error);
        }
    }

    /** @return array<string, mixed> */
    private function prepareToolBody(
        ToolCall $call,
        string $runId,
        string $sessionId,
        int $step,
        int $index = 0,
    ): array {
        $actionId = $runId . ':tool:' . $step . ':' . $index;
        $this->throwIfCancelled();
        if (!$this->toolAllowed($call->name)) {
            throw new PraxoException('AGENT_TOOL_NOT_ALLOWED', "agent: tool {$call->name} is not allowed");
        }
        $originalName = $call->name;
        $originalArguments = self::copyArguments($call->arguments);
        $this->authorize(
            new Action('tool.invoke', $sessionId, $originalName, $originalArguments),
            $actionId,
        );
        $workingCall = new ToolCall($call->id, $call->name, self::copyArguments($call->arguments));
        $middlewareCall = new MiddlewareToolCall($runId, $sessionId, $workingCall);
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
                'actionId' => $actionId,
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
                'actionId' => $actionId,
            ];
        }
        if (!$this->toolAllowed($finalCall->name)) {
            throw new PraxoException(
                'AGENT_TOOL_NOT_ALLOWED',
                "agent: tool {$finalCall->name} is not allowed",
            );
        }
        $changed = $finalCall->id !== $call->id
            || $finalCall->name !== $originalName
            || Json::encode($finalCall->arguments) !== Json::encode($originalArguments);
        if ($changed) {
            $this->authorize(new Action(
                'tool.invoke',
                $sessionId,
                $finalCall->name,
                $finalCall->arguments,
            ), $actionId);
        }
        $this->throwIfCancelled();
        $execution = new ToolCall(
            $finalCall->id,
            $finalCall->name,
            self::copyArguments($finalCall->arguments),
        );
        if ($this->governedToolBinding !== null) {
            $tool = $this->governedToolBinding[$execution->name]
                ?? throw PraxoException::toolNotFound("tool not found: {$execution->name}");
        } else {
            $tools = $this->options->tools
                ?? throw PraxoException::toolNotFound("tool {$execution->name} is not registered");
            $tool = $tools->get($execution->name);
        }
        $this->emit('tool.call', $sessionId, $runId, [
            'name' => $execution->name,
            'arguments' => $execution->arguments,
        ]);
        $this->emitStream($runId, $sessionId, StreamKinds::TASKS, $step, [
            'status' => 'start',
            'name' => $execution->name,
            'arguments' => self::copyArguments($execution->arguments),
        ]);
        return [
            'middleware' => $middlewareCall,
            'call' => $execution,
            'skip' => false,
            'tool' => $tool,
            'actionId' => $actionId,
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
        $snapshot = new ToolCall($call->id, $call->name, self::copyArguments($call->arguments));
        $interruptCall = new ToolCall($call->id, $call->name, self::copyArguments($call->arguments));
        $interrupt = new Interrupt($runId, $sessionId, $interruptCall);
        if ($this->options->onInterruptDecision !== null) {
            $decision = ($this->options->onInterruptDecision)($interrupt);
            self::ensureApprovalCallUnchanged($call, $snapshot, $interrupt, $snapshot);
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
                        $snapshot->id,
                        $snapshot->name,
                        self::copyArguments($decision->arguments),
                    );
                    return ['skip' => false];
                case InterruptAction::REJECT:
                    throw PraxoException::approvalDenied(
                        "agent: tool call denied by approval: {$snapshot->name}: {$decision->reason}",
                    );
                case InterruptAction::RESPOND:
                    return ['skip' => true, 'value' => $decision->response];
                default:
                    throw PraxoException::interruptDecisionInvalid(
                        "agent: invalid interrupt decision: {$decision->action}",
                    );
            }
        }
        $approved = ($this->options->onInterrupt)($interrupt);
        self::ensureApprovalCallUnchanged($call, $snapshot, $interrupt, $snapshot);
        if (!$approved) {
            throw PraxoException::approvalDenied(
                "agent: tool call denied by approval: {$snapshot->name}",
            );
        }
        return ['skip' => false];
    }

    private static function ensureApprovalCallUnchanged(
        ToolCall $call,
        ToolCall $snapshot,
        Interrupt $interrupt,
        ToolCall $interruptSnapshot,
    ): void {
        $same = $call->id === $snapshot->id
            && $call->name === $snapshot->name
            && Json::encode($call->arguments) === Json::encode($snapshot->arguments)
            && $interrupt->call->id === $interruptSnapshot->id
            && $interrupt->call->name === $interruptSnapshot->name
            && Json::encode($interrupt->call->arguments) === Json::encode($interruptSnapshot->arguments);
        if (!$same) {
            throw PraxoException::approvalDenied(
                "agent: tool call denied by approval: {$snapshot->name}: arguments changed after approval",
            );
        }
    }

    private function runPreparedTools(array $prepared): array
    {
        $outcomes = [];
        if ($this->options->batchToolInvoker !== null) {
            $invocable = [];
            $indexes = [];
            $actionIds = [];
            $attemptIds = [];
            foreach ($prepared as $index => $entry) {
                if ($entry['skip']) {
                    $outcomes[$index] = ['value' => $entry['value'], 'error' => $entry['error']];
                    continue;
                }
                $invocable[] = $entry;
                $indexes[] = $index;
                $actionId = $entry['actionId'] ?? '';
                $actionIds[$index] = $actionId;
                $attemptId = $this->nextLifecycleAttemptId($actionId, 'tool');
                $attemptIds[$index] = $attemptId;
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ATTEMPT,
                    LifecyclePhases::START,
                    $actionId,
                    $attemptId,
                );
            }
            try {
                $values = ($this->options->batchToolInvoker)(
                    $invocable,
                    $this->options->maxParallelTools,
                );
            } catch (\Throwable $error) {
                foreach ($indexes as $index) {
                    $this->observeLifecycle(
                        LifecycleKinds::TOOL_ATTEMPT,
                        LifecyclePhases::END,
                        $actionIds[$index],
                        $attemptIds[$index],
                        $error,
                    );
                    $this->observeLifecycle(
                        LifecycleKinds::TOOL_ACTION,
                        LifecyclePhases::END,
                        $actionIds[$index],
                        '',
                        $error,
                    );
                }
                throw $error;
            }
            foreach ($invocable as $position => $entry) {
                $index = $indexes[$position];
                $value = $values[$position] ?? null;
                $attemptError = null;
                if ($value instanceof ToolResult) {
                    $attemptError = $value->error === null ? null : $this->classifyToolError($value->error);
                    $outcomes[$index] = ['value' => $value->value, 'error' => $attemptError];
                } else {
                    $outcomes[$index] = ['value' => $value, 'error' => null];
                }
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ATTEMPT,
                    LifecyclePhases::END,
                    $actionIds[$index],
                    $attemptIds[$index],
                    $attemptError,
                );
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ACTION,
                    LifecyclePhases::END,
                    $actionIds[$index],
                    '',
                    $attemptError,
                );
            }
            $this->throwIfCancelled();
            return $outcomes;
        }
        foreach ($prepared as $index => $entry) {
            if ($entry['skip']) {
                $outcomes[$index] = ['value' => $entry['value'], 'error' => $entry['error']];
                continue;
            }
            $actionId = $entry['actionId'] ?? '';
            $attemptId = $this->nextLifecycleAttemptId($actionId, 'tool');
            $this->observeLifecycle(
                LifecycleKinds::TOOL_ATTEMPT,
                LifecyclePhases::START,
                $actionId,
                $attemptId,
            );
            $attemptError = null;
            try {
                $this->throwIfCancelled();
                try {
                    $outcomes[$index] = [
                        'value' => $entry['tool']->invoke($entry['call']->arguments),
                        'error' => null,
                    ];
                } catch (\Throwable $error) {
                    $attemptError = $this->classifyToolError($error);
                    $outcomes[$index] = ['value' => null, 'error' => $attemptError];
                }
                $this->throwIfCancelled();
            } catch (\Throwable $error) {
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ATTEMPT,
                    LifecyclePhases::END,
                    $actionId,
                    $attemptId,
                    $error,
                );
                $this->observeLifecycle(
                    LifecycleKinds::TOOL_ACTION,
                    LifecyclePhases::END,
                    $actionId,
                    '',
                    $error,
                );
                throw $error;
            }
            $this->observeLifecycle(
                LifecycleKinds::TOOL_ATTEMPT,
                LifecyclePhases::END,
                $actionId,
                $attemptId,
                $attemptError,
            );
            $this->observeLifecycle(
                LifecycleKinds::TOOL_ACTION,
                LifecyclePhases::END,
                $actionId,
                '',
                $attemptError,
            );
        }
        return $outcomes;
    }

    private function classifyToolError(\Throwable $error): \Throwable
    {
        return $this->candidate !== null ? ExecutionFailure::at('tool.invoke', $error) : $error;
    }

    /** @param list<array<string, mixed>> $prepared */
    private static function effectiveAssistantMessage(Message $proposal, array $prepared): Message
    {
        $history = self::cloneMessage($proposal);
        $calls = [];
        foreach ($prepared as $entry) {
            $call = $entry['call'];
            $calls[] = new ToolCall($call->id, $call->name, self::copyArguments($call->arguments));
        }
        $history->toolCalls = $calls;
        return $history;
    }

    private static function copyArguments(array $arguments): array
    {
        return Json::decode(Json::encode($arguments)) ?? [];
    }

    private function throwIfCancelled(): void
    {
        ExecutionDeadline::check();
        if ($this->options->cancellation !== null && ($this->options->cancellation)()) {
            throw new PraxoException('AGENT_CANCELLED', 'agent: cancelled');
        }
    }

    private function authorize(Action $action, string $actionId = ''): void
    {
        if ($this->options->policy === null) {
            return;
        }
        $attemptId = $this->nextLifecycleAttemptId($actionId, 'policy');
        $this->observeLifecycle(
            LifecycleKinds::POLICY,
            LifecyclePhases::START,
            $actionId,
            $attemptId,
        );
        $policyError = null;
        try {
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
        } catch (\Throwable $error) {
            $policyError = $error;
            throw $error;
        } finally {
            $this->observeLifecycle(
                LifecycleKinds::POLICY,
                LifecyclePhases::END,
                $actionId,
                $attemptId,
                $policyError,
            );
        }
    }

}
