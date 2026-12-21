package com.axisvela.praxo.middleware;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.event.Sink;
import com.axisvela.praxo.model.ContentBlock;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.ToolCall;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class PiiMiddlewareSelfTest {
    private PiiMiddlewareSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        Map<String, Object> nested = new LinkedHashMap<>();
        nested.put("ssn", "123-45-6789");
        Map<String, Object> original = new LinkedHashMap<>();
        original.put("email", "a@b.com");
        original.put("nested", nested);

        Message message = Message.assistant(
                "", List.of(new ToolCall("call-1", "lookup", original)));
        ModelCall call = new ModelCall(
                "r1", "s1", Request.of(List.of(message)));
        new PiiMiddleware(PiiRedactor.defaults()).beforeModel(call);

        Map<String, Object> redacted = call.request.messages()
                .get(0).toolCalls().get(0).arguments();
        require("[REDACTED:email]".equals(redacted.get("email")),
                "top-level email was not redacted");
        @SuppressWarnings("unchecked")
        Map<String, Object> redactedNested =
                (Map<String, Object>) redacted.get("nested");
        require("[REDACTED:ssn]".equals(redactedNested.get("ssn")),
                "nested ssn was not redacted");
        require("a@b.com".equals(original.get("email")),
                "caller arguments were mutated");

        ContentBlock image = new ContentBlock(
                "image", "a@b.com",
                "https://example.com/a.png?sig=secret", "base64data");
        Message blockMessage = new Message(
                "user", "a@b.com", List.of(image), List.of(), null);
        ModelCall blockCall = new ModelCall(
                "r1", "s1", Request.of(List.of(blockMessage)));
        new PiiMiddleware(
                PiiRedactor.defaults(),
                new PiiBlockPolicy(PiiFieldPolicy.DROP, PiiFieldPolicy.KEEP))
                .beforeModel(blockCall);
        ContentBlock dropped = blockCall.request.messages().get(0)
                .contentBlocks().get(0);
        require(dropped.imageUrl() == null, "image_url was not dropped");
        require("base64data".equals(dropped.data()), "data was changed");
        require("https://example.com/a.png?sig=secret".equals(image.imageUrl()),
                "caller block mutated");
        require("[REDACTED:email]".equals(dropped.text()),
                "block text was not redacted");

        ModelCall rejectCall = new ModelCall(
                "r1", "s1", Request.of(List.of(blockMessage)));
        try {
            new PiiMiddleware(
                    PiiRedactor.defaults(),
                    new PiiBlockPolicy(
                            PiiFieldPolicy.KEEP, PiiFieldPolicy.REJECT))
                    .beforeModel(rejectCall);
            throw new AssertionError("data block was not rejected");
        } catch (PraxoException error) {
            require("POLICY_ERROR".equals(error.code),
                    "unexpected rejection code " + error.code);
        }

        final Event[] delivered = new Event[1];
        Sink recording = event -> delivered[0] = event;
        Map<String, Object> eventData = new LinkedHashMap<>();
        eventData.put("email", "a@b.com");
        Event event = new Event(
                "tool", "s1", "r1", eventData, "2026-01-01T00:00:00Z");
        new PiiRedactedSink(recording, PiiRedactor.defaults()).emit(event);
        require("a@b.com".equals(event.data().get("email")),
                "original event was mutated");
        require("[REDACTED:email]".equals(delivered[0].data().get("email")),
                "event data was not redacted");

        Map<String, Object> deep = new LinkedHashMap<>();
        deep.put("email", "a@b.com");
        for (int i = 0; i < 34; i += 1) {
            Map<String, Object> wrapper = new LinkedHashMap<>();
            wrapper.put("nested", deep);
            deep = wrapper;
        }
        List<Object> many = new ArrayList<>();
        for (int i = 0; i < 4096; i += 1) {
            many.add("x");
        }
        Map<String, Object> manyData = new LinkedHashMap<>();
        manyData.put("items", many);
        Map<String, Object> largeData = new LinkedHashMap<>();
        largeData.put("value", "x".repeat((1 << 20) + 1));
        for (Map<String, Object> data : List.of(deep, manyData, largeData)) {
            boolean[] called = {false};
            Sink counter = value -> called[0] = true;
            Event boundedEvent = new Event(
                    "tool", "s1", "r1", data, "2026-01-01T00:00:00Z");
            try {
                new PiiRedactedSink(counter, PiiRedactor.defaults())
                        .emit(boundedEvent);
                throw new AssertionError("bounded event data was accepted");
            } catch (PraxoException error) {
                require("POLICY_ERROR".equals(error.code),
                        "unexpected bound error " + error.code);
            }
            require(!called[0], "sink called after bound rejection");
        }
        System.out.println("pii middleware self-test passed");
    }

    private static void require(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
