package com.axisvela.praxo.model;

public record Response(Message message, Usage usage, String finishReason) {
    public Response {
    }

    public static Response of(Message message) {
        return new Response(message, Usage.zero(), null);
    }
}
