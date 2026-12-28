<?php

declare(strict_types=1);

namespace Praxo\Core;

final class Roles
{
    public const SYSTEM = 'system';
    public const USER = 'user';
    public const ASSISTANT = 'assistant';
    public const TOOL = 'tool';
}

final class ContentBlock
{
    public function __construct(
        public string $type = '',
        public ?string $text = null,
        public ?string $imageUrl = null,
        public ?string $data = null,
    ) {
    }

    public function toArray(): array
    {
        $out = ['type' => $this->type];
        if ($this->text !== null) {
            $out['text'] = $this->text;
        }
        if ($this->imageUrl !== null) {
            $out['image_url'] = $this->imageUrl;
        }
        if ($this->data !== null) {
            $out['data'] = $this->data;
        }
        return $out;
    }
}

final class Interrupt
{
    public function __construct(
        public string $runId = '',
        public string $sessionId = '',
        public ToolCall $call = new ToolCall(),
    ) {
    }
}

final class InterruptAction
{
    public const APPROVE = 'approve';
    public const EDIT = 'edit';
    public const REJECT = 'reject';
    public const RESPOND = 'respond';
}

final class InterruptDecision
{
    public function __construct(
        public string $action = '',
        public ?array $arguments = null,
        public string $response = '',
        public string $reason = '',
    ) {
    }
}

final class ToolCall
{
    public function __construct(
        public string $id = '',
        public string $name = '',
        public array $arguments = [],
    ) {
    }

    public function toArray(): array
    {
        return [
            'id' => $this->id,
            'name' => $this->name,
            'arguments' => $this->arguments === [] ? new \stdClass() : $this->arguments,
        ];
    }
}

final class Message
{
    public function __construct(
        public string $role = '',
        public ?string $content = null,
        public array $contentBlocks = [],
        public array $toolCalls = [],
        public ?string $toolId = null,
    ) {
    }

    public static function text(string $role, string $content): self
    {
        return new self($role, $content);
    }

    public static function assistant(string $content, array $toolCalls = []): self
    {
        return new self(Roles::ASSISTANT, $content, [], $toolCalls);
    }

    public static function tool(string $content, string $toolId): self
    {
        return new self(Roles::TOOL, $content, [], [], $toolId);
    }

    public function toArray(): array
    {
        $out = ['role' => $this->role];
        if ($this->content !== null) {
            $out['content'] = $this->content;
        }
        if ($this->contentBlocks !== []) {
            $out['contentBlocks'] = array_map(
                static fn (ContentBlock $block): array => $block->toArray(),
                $this->contentBlocks,
            );
        }
        if ($this->toolCalls !== []) {
            $out['toolCalls'] = array_map(
                static fn (ToolCall $call): array => $call->toArray(),
                $this->toolCalls,
            );
        }
        if ($this->toolId !== null) {
            $out['toolId'] = $this->toolId;
        }
        return $out;
    }
}

final class ToolSpec
{
    public function __construct(
        public string $name = '',
        public string $description = '',
        public ?array $parameters = null,
        public ?string $risk = null,
    ) {
    }
}

final class Usage
{
    public function __construct(
        public int $inputTokens = 0,
        public int $outputTokens = 0,
        public int $cachedTokens = 0,
    ) {
    }

    public function plus(Usage $other): self
    {
        return new self(
            $this->inputTokens + $other->inputTokens,
            $this->outputTokens + $other->outputTokens,
            $this->cachedTokens + $other->cachedTokens,
        );
    }
}

final class Request
{
    public function __construct(
        public array $messages = [],
        public array $tools = [],
        public ?string $toolChoice = null,
        public ?array $responseFormat = null,
        public float $temperature = 0.0,
    ) {
    }

    public static function of(array $messages): self
    {
        return new self($messages);
    }
}

final class Response
{
    public function __construct(
        public Message $message = new Message(),
        public Usage $usage = new Usage(),
        public ?string $finishReason = null,
    ) {
    }
}

final class Session
{
    public function __construct(
        public string $id,
        public string $tenantId = 'default',
        public string $workspaceId = '',
        public array $messages = [],
    ) {
    }
}

final class RunResult
{
    public function __construct(
        public string $runId = '',
        public string $output = '',
        public int $steps = 0,
        public Usage $usage = new Usage(),
    ) {
    }
}

final class MemoryRecord
{
    public function __construct(
        public string $id = '',
        public string $frame = '',
        public string $content = '',
        public ?array $metadata = null,
        public ?string $createdAt = null,
    ) {
    }
}

final class PathGrant
{
    public function __construct(
        public string $root = '',
        public string $access = 'read',
    ) {
    }
}

final class Action
{
    public function __construct(
        public string $kind = '',
        public string $sessionId = '',
        public ?string $toolName = null,
        public ?array $arguments = null,
    ) {
    }
}

final class Decision
{
    public readonly bool $allowed;
    public readonly string $reason;

    public function __construct(mixed $allowed, string $reason = '')
    {
        if (!is_bool($allowed)) {
            throw PraxoException::policy('policy: invalid authorization decision');
        }
        $this->allowed = $allowed;
        $this->reason = $reason;
    }

    public static function allow(string $reason): self
    {
        return new self(true, $reason);
    }

    public static function deny(string $reason): self
    {
        return new self(false, $reason);
    }
}

final class Event
{
    public function __construct(
        public string $type,
        public string $sessionId,
        public ?string $runId = null,
        public ?array $data = null,
        public ?string $at = null,
    ) {
        $this->at ??= gmdate('Y-m-d\TH:i:s\Z');
    }

    public function withRun(string $runId): self
    {
        $this->runId = $runId;
        return $this;
    }

    public function withData(array $data): self
    {
        $this->data = $data;
        return $this;
    }
}

final class StreamPart
{
    public function __construct(
        public string $runId = '',
        public string $sessionId = '',
        public string $kind = '',
        public int $step = 0,
        public mixed $data = null,
        public ?string $at = null,
    ) {
        $this->at ??= gmdate('Y-m-d\TH:i:s\Z');
    }
}

final class StreamKinds
{
    public const VALUES = 'values';
    public const UPDATES = 'updates';
    public const MESSAGES = 'messages';
    public const TASKS = 'tasks';
    public const DEBUG = 'debug';
    public const CHECKPOINT = 'checkpoint';
    public const ALL = [self::VALUES, self::UPDATES, self::MESSAGES, self::TASKS, self::DEBUG, self::CHECKPOINT];
}

function parseSseStream(string $text, callable $onDelta): Response
{
    $content = '';
    $finishReason = null;
    $done = false;
    $usage = new Usage();
    $calls = [];
    foreach (preg_split("/\r?\n/", $text) ?: [] as $line) {
        if (!str_starts_with($line, 'data:')) {
            continue;
        }
        $data = trim(substr($line, 5));
        if ($data === '') {
            continue;
        }
        if ($data === '[DONE]') {
            $done = true;
            break;
        }
        try {
            $chunk = Json::decode($data);
        } catch (\Throwable) {
            throw new PraxoException('MODEL_STREAM', 'openai-compatible: invalid stream chunk');
        }
        $usageData = Json::get($chunk, 'usage');
        if (is_array($usageData)) {
            $usage = new Usage(
                (int) ($usageData['prompt_tokens'] ?? 0),
                (int) ($usageData['completion_tokens'] ?? 0),
            );
        }
        foreach (Json::array($chunk, 'choices') as $choiceRoot) {
            $reason = Json::string($choiceRoot, 'finish_reason');
            if ($reason !== null) {
                $finishReason = $reason;
            }
            $delta = Json::get($choiceRoot, 'delta');
            $textDelta = Json::string($delta, 'content');
            if ($textDelta !== null && $textDelta !== '') {
                $content .= $textDelta;
                $onDelta($textDelta);
            }
            foreach (Json::array($delta, 'tool_calls') as $item) {
                $index = isset($item['index']) ? (int) $item['index'] : count($calls);
                $calls[$index] ??= ['id' => '', 'name' => '', 'arguments' => ''];
                if (is_string($item['id'] ?? null)) {
                    $calls[$index]['id'] .= $item['id'];
                }
                $function = $item['function'] ?? [];
                if (is_string($function['name'] ?? null)) {
                    $calls[$index]['name'] .= $function['name'];
                }
                if (is_string($function['arguments'] ?? null)) {
                    $calls[$index]['arguments'] .= $function['arguments'];
                }
            }
        }
    }
    if (!$done && $finishReason === null) {
        throw new PraxoException(
            'MODEL_STREAM',
            'openai-compatible: stream ended before completion',
        );
    }
    ksort($calls);
    $toolCalls = [];
    foreach ($calls as $call) {
        $arguments = [];
        if ($call['arguments'] !== '') {
            try {
                $arguments = Json::decode($call['arguments']);
            } catch (\Throwable) {
                throw new PraxoException('PROVIDER_JSON', 'provider returned invalid tool arguments');
            }
            if (!is_array($arguments)) {
                throw new PraxoException('PROVIDER_JSON', 'provider returned invalid tool arguments');
            }
        }
        $toolCalls[] = new ToolCall($call['id'], $call['name'], $arguments);
    }
    return new Response(
        Message::assistant($content, $toolCalls),
        $usage,
        $finishReason,
    );
}
