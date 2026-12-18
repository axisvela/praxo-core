package com.axisvela.praxo.middleware;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.ContentBlock;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.ToolCall;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public final class PiiMiddleware implements Middleware {
    private final PiiRedactor redactor;
    private final PiiBlockPolicy blockPolicy;

    public PiiMiddleware(PiiRedactor redactor) {
        this(redactor, PiiBlockPolicy.defaults());
    }

    public PiiMiddleware(PiiRedactor redactor, PiiBlockPolicy blockPolicy) {
        this.redactor = redactor;
        this.blockPolicy = blockPolicy == null
                ? PiiBlockPolicy.defaults() : blockPolicy;
    }

    private static String applyBlockField(
            String value, String field, PiiFieldPolicy policy) {
        PiiFieldPolicy mode = policy == null ? PiiFieldPolicy.KEEP : policy;
        if (value == null || value.isEmpty()) {
            return value;
        }
        return switch (mode) {
            case KEEP -> value;
            case DROP -> null;
            case REJECT -> throw PraxoException.policy(
                    "pii: " + field + " content block rejected");
        };
    }

    @Override
    public String name() {
        return "pii";
    }

    @Override
    public void beforeModel(ModelCall call) {
        if (call.request == null) {
            return;
        }
        List<Message> messages = new ArrayList<>();
        for (Message message : call.request.messages()) {
            List<ContentBlock> blocks = new ArrayList<>();
            for (ContentBlock block : message.contentBlocks()) {
                blocks.add(new ContentBlock(
                        block.type(),
                        redactor.redact(block.text()),
                        applyBlockField(
                                block.imageUrl(), "image_url",
                                blockPolicy.imageUrl()),
                        applyBlockField(
                                block.data(), "data",
                                blockPolicy.data())));
            }
            List<ToolCall> calls = new ArrayList<>();
            for (ToolCall toolCall : message.toolCalls()) {
                @SuppressWarnings("unchecked")
                Map<String, Object> arguments =
                        (Map<String, Object>) redactor.redactValue(
                                toolCall.arguments());
                calls.add(new ToolCall(
                        toolCall.id(), toolCall.name(), arguments));
            }
            messages.add(new Message(
                    message.role(),
                    redactor.redact(message.content()),
                    blocks,
                    calls,
                    message.toolId()));
        }
        call.request = new Request(
                call.request.model(), messages, call.request.tools(),
                call.request.toolChoice(), call.request.responseFormat(),
                call.request.cacheHint(), call.request.temperature());
    }

    @Override
    public void afterTool(MiddlewareToolCall call, ToolResult result) {
        result.value = redactor.redactValue(result.value);
    }
}
