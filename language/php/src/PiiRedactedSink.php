<?php

declare(strict_types=1);

namespace Praxo\Core;

final class PiiRedactedSink implements EventSink
{
    public function __construct(
        private EventSink $sink,
        private PiiRedactor $redactor,
    ) {
    }

    public function emit(Event $event): void
    {
        $data = $event->data;
        if ($data !== null) {
            $data = $this->redactor->redactEventValue($data);
        }
        $this->sink->emit(new Event(
            $event->type,
            $event->sessionId,
            $event->runId,
            $data,
            $event->at,
        ));
    }
}
