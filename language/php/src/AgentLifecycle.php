<?php

declare(strict_types=1);

namespace Praxo\Core;

trait AgentLifecycle
{
    private function runInternal(Session $session, string $prompt, mixed $onDelta): RunResult
    {
        $runId = 'run-' . getmypid() . '-' . hrtime(true) . '-' . (++self::$runSequence);
        $restore = self::enterCorrelation($runId, $session->id);
        try {
            $deadline = $this->options->deadline;
            ExecutionDeadline::validate($deadline);
            if ($this->candidate === null) {
                return ExecutionDeadline::run(
                    $deadline,
                    fn (): RunResult => $this->executeRun($session, $prompt, $onDelta, $runId),
                );
            }
            $options = clone $this->options;
            if ($options->policy === null && (!$this->candidate->allowWithoutPolicy || $options->requirePolicy)) {
                throw ExecutionFailure::at('run.validate.policy');
            }
            if ($this->governedTools === null
                || ($options->requireToolScope && $this->candidate->toolScope === null)) {
                throw ExecutionFailure::at('run.validate.scope');
            }
            $options->tools = $options->tools !== null ? clone $options->tools : null;
            $options->context = $options->context !== null ? clone $options->context : null;
            $options->responseFormat = $options->responseFormat !== null
                ? self::copyConfiguration($options->responseFormat) : null;
            if ($options->structuredOutput !== null) {
                $options->structuredOutput = clone $options->structuredOutput;
                $options->structuredOutput->schema = self::copyConfiguration($options->structuredOutput->schema);
            }
            $options->requirePolicy = false;
            $options->requireToolScope = false;
            $run = new self($options);
            $run->candidate = $this->candidate;
            $run->governedTools = $this->governedTools;
            $run->governedToolBinding = $this->governedToolBinding;
            return ExecutionDeadline::run(
                $deadline,
                fn (): RunResult => $run->executeRun($session, $prompt, $onDelta, $runId),
            );
        } finally {
            $restore();
        }
    }

    private static function enterCorrelation(string $runId, string $sessionId): callable
    {
        $enter = \Closure::bind(
            static fn (string $runId, string $sessionId): callable
                => ExecutionCorrelation::enter($runId, $sessionId),
            null,
            ExecutionCorrelation::class,
        );
        return $enter($runId, $sessionId);
    }

    private static function copyConfiguration(mixed $value, int $depth = 0): mixed
    {
        if ($depth > 512) {
            throw new PraxoException('AGENT_INVALID_OPTIONS', 'candidate: configuration nesting limit exceeded');
        }
        if (is_array($value) || (is_object($value) && $value::class === \stdClass::class)) {
            $copy = is_array($value) ? [] : new \stdClass();
            foreach ($value as $key => $item) {
                $item = self::copyConfiguration($item, $depth + 1);
                if (is_array($copy)) {
                    $copy[$key] = $item;
                } else {
                    $copy->{$key} = $item;
                }
            }
            return $copy;
        }
        if (is_object($value) || is_resource($value)) {
            throw new PraxoException('AGENT_INVALID_OPTIONS', 'candidate: configuration must contain plain JSON values');
        }
        return $value;
    }

    private function beforeRun(string $runId, string $prompt, array &$entered): void
    {
        $state = new RunState($runId, $prompt);
        foreach ($this->middleware as $middleware) {
            $entered[] = $middleware;
            $middleware->beforeRun($state);
        }
    }

    private static function asPraxoException(\Throwable $error): PraxoException
    {
        return $error instanceof PraxoException
            ? $error
            : new PraxoException('AGENT_MIDDLEWARE', $error->getMessage());
    }

    private function beforeModel(ModelCall $call): void
    {
        foreach ($this->middleware as $middleware) {
            $middleware->beforeModel($call);
            if ($call->skip) {
                break;
            }
        }
    }

    private function afterModel(ModelCall $call, Response $response): void
    {
        foreach ($this->middleware as $middleware) {
            $middleware->afterModel($call, $response);
        }
    }

    private function beforeTool(MiddlewareToolCall $call): void
    {
        foreach ($this->middleware as $middleware) {
            $middleware->beforeTool($call);
            if ($call->skip) {
                break;
            }
        }
    }

    private function afterTool(MiddlewareToolCall $call, ToolResult $result): void
    {
        foreach ($this->middleware as $middleware) {
            $middleware->afterTool($call, $result);
        }
    }

    private function afterRun(
        array $entered,
        ?RunResult $result,
        ?PraxoException $error,
    ): ?\Throwable {
        $firstError = null;
        foreach ($entered as $middleware) {
            try {
                $middleware->afterRun($result, $error);
            } catch (\Throwable $caught) {
                $firstError ??= $caught;
                if ($error === null) {
                    $error = self::asPraxoException($caught);
                }
            }
        }
        return $firstError;
    }

    private function emit(string $type, string $sessionId, string $runId, ?array $data = null): void
    {
        $event = new Event($type, $sessionId, $runId, $data);
        try {
            $this->options->events?->emit($event);
        } catch (\Throwable $error) {
            throw $this->candidate !== null ? ExecutionFailure::at('sink.emit', $error) : $error;
        }
    }

    private static function mergeMiddleware(array $items): array
    {
        $output = [];
        $positions = [];
        foreach ($items as $item) {
            $name = $item->name();
            if ($name === '') {
                $output[] = $item;
                continue;
            }
            if (isset($positions[$name])) {
                $output[$positions[$name]] = $item;
                continue;
            }
            $positions[$name] = count($output);
            $output[] = $item;
        }
        return $output;
    }

    private static function cloneMessage(Message $message): Message
    {
        $blocks = array_map(
            static fn (ContentBlock $block): ContentBlock => new ContentBlock(
                $block->type,
                $block->text,
                $block->imageUrl,
                $block->data,
            ),
            $message->contentBlocks,
        );
        $calls = array_map(
            static fn (ToolCall $call): ToolCall => new ToolCall($call->id, $call->name, $call->arguments),
            $message->toolCalls,
        );
        return new Message($message->role, $message->content, $blocks, $calls, $message->toolId);
    }

    private static function loadAgentsMd(array $paths): string
    {
        $maxBytes = 64 * 1024;
        $output = '';
        $used = 0;
        foreach ($paths as $path) {
            if (trim($path) === '' || !is_file($path)) {
                continue;
            }
            $text = trim((string) file_get_contents($path));
            if ($text === '') {
                continue;
            }
            $chunk = "## AGENTS.md: {$path}\n{$text}";
            $bytes = strlen($chunk);
            if ($used + $bytes > $maxBytes) {
                break;
            }
            if ($output !== '') {
                $output .= "\n\n";
            }
            $output .= $chunk;
            $used += $bytes;
        }
        return $output;
    }
}
