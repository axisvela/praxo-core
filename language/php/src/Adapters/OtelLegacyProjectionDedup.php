<?php

declare(strict_types=1);

namespace Praxo\Core\Adapters;

use Praxo\Core\Event;
use Praxo\Core\EventSink;
use Praxo\Core\Json;

final class OtelLegacyProjectionDedup implements EventSink
{
    private const LIFECYCLE_COVERED = [
        'run.started' => true,
        'run.completed' => true,
        'run.failed' => true,
        'tool.call' => true,
    ];

    private array $seen = [];
    private array $order = [];

    public function __construct(
        private readonly EventSink $inner,
        private readonly bool $skipLifecycleCoveredEvents = false,
        private readonly int $maxSeen = 1024,
    ) {
    }

    public function emit(Event $event): void
    {
        if ($this->skipLifecycleCoveredEvents
            && array_key_exists($event->type, self::LIFECYCLE_COVERED)) {
            return;
        }
        $key = implode('|', [
            $event->sessionId,
            $event->runId ?? '',
            $event->type,
            $event->at ?? '',
            Json::encode($event->data ?? []),
        ]);
        if (array_key_exists($key, $this->seen)) {
            return;
        }
        $this->seen[$key] = true;
        $this->order[] = $key;
        while (count($this->order) > max(1, $this->maxSeen)) {
            $oldest = array_shift($this->order);
            unset($this->seen[$oldest]);
        }
        $this->inner->emit($event);
    }
}
