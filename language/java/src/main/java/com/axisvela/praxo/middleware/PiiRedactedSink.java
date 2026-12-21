package com.axisvela.praxo.middleware;

import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.event.Sink;

import java.util.Map;

public final class PiiRedactedSink implements Sink {
    private final Sink sink;
    private final PiiRedactor redactor;

    public PiiRedactedSink(Sink sink, PiiRedactor redactor) {
        this.sink = sink;
        this.redactor = redactor;
    }

    @Override
    public void emit(Event event) throws Exception {
        if (sink == null) {
            return;
        }
        Map<String, Object> data = null;
        if (event.data() != null) {
            @SuppressWarnings("unchecked")
            Map<String, Object> redacted =
                    (Map<String, Object>) redactor.redactEventValue(event.data());
            data = redacted;
        }
        sink.emit(new Event(
                event.type(), event.sessionId(), event.runId(),
                data, event.at()));
    }
}
