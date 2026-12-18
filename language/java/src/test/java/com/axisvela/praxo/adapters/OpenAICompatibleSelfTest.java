package com.axisvela.praxo.adapters;

import com.sun.net.httpserver.HttpServer;
import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.util.Json;

import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;

public final class OpenAICompatibleSelfTest {
    private OpenAICompatibleSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        AtomicReference<Map<String, Object>> captured = new AtomicReference<>();
        HttpServer server = HttpServer.create(
                new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/v1/chat/completions", exchange -> {
            Map<String, Object> payload = Json.object(new String(
                    exchange.getRequestBody().readAllBytes(),
                    StandardCharsets.UTF_8));
            captured.set(payload);
            boolean stream = Boolean.TRUE.equals(payload.get("stream"));
            String prompt = "";
            if (payload.get("messages") != null) {
                List<Object> messages = Json.asArray(payload.get("messages"));
                if (!messages.isEmpty()) {
                    Map<String, Object> last =
                            Json.asObject(messages.get(messages.size() - 1));
                    if (last.get("content") != null) {
                        prompt = String.valueOf(last.get("content"));
                    }
                }
            }
            exchange.getResponseHeaders().add("Content-Type",
                    stream ? "text/event-stream" : "application/json");
            if (stream) {
                exchange.sendResponseHeaders(200, 0);
                try (OutputStream out = exchange.getResponseBody()) {
                    if ("truncate".equals(prompt)) {
                        out.write(("data: {\"choices\":[{\"delta\":"
                                + "{\"content\":\"partial\"}}]}\n\n")
                                .getBytes(StandardCharsets.UTF_8));
                        return;
                    }
                    if ("half".equals(prompt)) {
                        out.write("data: {\"choices\":[{\"delta\":"
                                .getBytes(StandardCharsets.UTF_8));
                        return;
                    }
                    for (Map<String, Object> chunk : streamChunks()) {
                        out.write(("data: " + Json.stringify(chunk) + "\n\n")
                                .getBytes(StandardCharsets.UTF_8));
                    }
                    out.write("data: [DONE]\n\n"
                            .getBytes(StandardCharsets.UTF_8));
                }
                return;
            }
            byte[] body = Json.stringify(nonStreamResponse())
                    .getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(200, body.length);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(body);
            }
        });
        server.start();
        try {
            int port = server.getAddress().getPort();
            OpenAICompatibleModel model = new OpenAICompatibleModel(
                    OpenAIConfig.of("http://127.0.0.1:" + port + "/v1", "test"));
            Response response = model.generate(Request.of(List.of(
                    Message.of(Message.USER, "hi"))));
            check(response.message().content().equals("hello"), "content");
            check(response.message().toolCalls().size() == 1, "tool calls");
            check(response.message().toolCalls().get(0).name().equals("echo"),
                    "tool name");
            check(response.message().toolCalls().get(0).arguments()
                    .get("text").equals("hi"), "tool arguments");
            check(response.usage().inputTokens() == 3, "input usage");
            check(response.usage().outputTokens() == 4, "output usage");

            List<String> deltas = new ArrayList<>();
            Response streamed = model.generateStream(
                    Request.of(List.of(Message.of(Message.USER, "hi"))),
                    deltas::add);
            check(deltas.equals(List.of("he", "llo")), "deltas");
            check(streamed.message().content().equals("hello"),
                    "stream content");
            check(streamed.message().toolCalls().get(0).arguments()
                    .get("text").equals("hi"), "stream tool arguments");

            Response toolResponse = model.generate(Request.of(List.of(
                    Message.assistant("", List.of(
                            new ToolCall("c1", "echo", new LinkedHashMap<>(
                                    Map.of("text", "hi"))))),
                    Message.tool("ok", "c1"))));
            check(toolResponse.message().content().equals("hello"),
                    "tool round-trip response");
            List<Object> sent = Json.asArray(captured.get().get("messages"));
            Map<String, Object> assistant = Json.asObject(sent.get(0));
            Map<String, Object> tool = Json.asObject(sent.get(1));
            check(!assistant.containsKey("toolCalls"), "assistant wire name");
            check(!tool.containsKey("toolId"), "tool wire name");
            Map<String, Object> call = Json.asObject(
                    Json.asArray(assistant.get("tool_calls")).get(0));
            check("c1".equals(call.get("id")), "tool call id");
            check("function".equals(call.get("type")), "tool call type");
            Map<String, Object> function = Json.asObject(call.get("function"));
            check("echo".equals(function.get("name")),
                    "tool call function name");
            check("hi".equals(Json.object(
                    String.valueOf(function.get("arguments"))).get("text")),
                    "tool call arguments");
            check("c1".equals(tool.get("tool_call_id")),
                    "tool call id on tool message");

            try {
                model.generateStream(
                        Request.of(List.of(Message.of(
                                Message.USER, "truncate"))),
                        delta -> {
                        });
                throw new AssertionError("expected truncated stream error");
            } catch (PraxoException error) {
                check(error.getMessage().contains(
                        "stream ended before completion"),
                        "truncated stream: " + error.getMessage());
            }
            try {
                model.generateStream(
                        Request.of(List.of(Message.of(
                                Message.USER, "half"))),
                        delta -> {
                        });
                throw new AssertionError("expected half-packet error");
            } catch (RuntimeException error) {
                check(error.getMessage() != null, "half-packet error");
            }
        } finally {
            server.stop(0);
        }
        usageScenarios();
        System.out.println("openai adapter ok");
    }

    private static void usageScenarios() throws Exception {
        List<Map<String, Object>> captured = new ArrayList<>();
        HttpServer server = HttpServer.create(
                new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/v1/chat/completions", exchange -> {
            Map<String, Object> payload = Json.object(new String(
                    exchange.getRequestBody().readAllBytes(),
                    StandardCharsets.UTF_8));
            captured.add(payload);
            boolean stream = Boolean.TRUE.equals(payload.get("stream"));
            String prompt = "";
            if (payload.get("messages") != null) {
                List<Object> messages = Json.asArray(payload.get("messages"));
                if (!messages.isEmpty()) {
                    Map<String, Object> last =
                            Json.asObject(messages.get(messages.size() - 1));
                    if (last.get("content") != null) {
                        prompt = String.valueOf(last.get("content"));
                    }
                }
            }
            boolean requested = payload.get("stream_options") instanceof Map<?, ?> options
                    && Boolean.TRUE.equals(
                            Json.asObject(options).get("include_usage"));
            if (!stream) {
                Map<String, Object> message = new LinkedHashMap<>();
                message.put("role", "assistant");
                message.put("content", "ok");
                Map<String, Object> choice = new LinkedHashMap<>();
                choice.put("message", message);
                choice.put("finish_reason", "stop");
                Map<String, Object> responseBody = new LinkedHashMap<>();
                responseBody.put("choices", List.of(choice));
                if ("nonstream_partial".equals(prompt)) {
                    Map<String, Object> usage = new LinkedHashMap<>();
                    usage.put("prompt_tokens", 2);
                    responseBody.put("usage", usage);
                } else if ("nonstream_invalid".equals(prompt)) {
                    Map<String, Object> usage = new LinkedHashMap<>();
                    usage.put("prompt_tokens", true);
                    usage.put("completion_tokens", -1);
                    responseBody.put("usage", usage);
                } else if (!"nonstream_missing".equals(prompt)) {
                    Map<String, Object> usage = new LinkedHashMap<>();
                    usage.put("prompt_tokens",
                            "nonstream_zero".equals(prompt) ? 0 : 2);
                    usage.put("completion_tokens",
                            "nonstream_zero".equals(prompt) ? 0 : 3);
                    responseBody.put("usage", usage);
                }
                byte[] body = Json.stringify(responseBody)
                        .getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add(
                        "Content-Type", "application/json");
                exchange.sendResponseHeaders(200, body.length);
                try (OutputStream out = exchange.getResponseBody()) {
                    out.write(body);
                }
                return;
            }
            if ("reject_stream_options".equals(prompt) && requested) {
                byte[] body = "{\"error\":{\"message\":"
                        .concat("\"stream_options unsupported\"}}")
                        .getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add(
                        "Content-Type", "application/json");
                exchange.sendResponseHeaders(400, body.length);
                try (OutputStream out = exchange.getResponseBody()) {
                    out.write(body);
                }
                return;
            }
            exchange.getResponseHeaders().add(
                    "Content-Type", "text/event-stream");
            exchange.sendResponseHeaders(200, 0);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(("data: {\"choices\":[{\"delta\":"
                        + "{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\n")
                        .getBytes(StandardCharsets.UTF_8));
                if (requested && "requested".equals(prompt)) {
                    out.write(("data: {\"choices\":[],\"usage\":"
                            + "{\"prompt_tokens\":5,\"completion_tokens\":6}}\n\n")
                            .getBytes(StandardCharsets.UTF_8));
                } else if (requested && "zero".equals(prompt)) {
                    out.write(("data: {\"choices\":[],\"usage\":"
                            + "{\"prompt_tokens\":0,\"completion_tokens\":0}}\n\n")
                            .getBytes(StandardCharsets.UTF_8));
                } else if (requested && "end".equals(prompt)) {
                    out.write(("data: {\"choices\":[],\"usage\":"
                            + "{\"prompt_tokens\":4,\"completion_tokens\":5}}\n\n")
                            .getBytes(StandardCharsets.UTF_8));
                }
                if (!"end".equals(prompt)) {
                    out.write("data: [DONE]\n\n"
                            .getBytes(StandardCharsets.UTF_8));
                }
            }
        });
        server.start();
        try {
            int port = server.getAddress().getPort();
            OpenAICompatibleModel model = new OpenAICompatibleModel(
                    OpenAIConfig.of(
                            "http://127.0.0.1:" + port + "/v1", "test"));
            Response requested = model.generateStream(
                    requestFor("requested"), delta -> {
                    });
            Map<String, Object> first = captured.get(0);
            check(first.get("stream_options") instanceof Map<?, ?> options
                            && Boolean.TRUE.equals(
                                    Json.asObject(options).get("include_usage")),
                    "stream usage was not requested");
            check(requested.usage() != null
                            && requested.usage().inputTokens() == 5
                            && requested.usage().outputTokens() == 6,
                    "requested usage not measured");
            Response zero = model.generateStream(
                    requestFor("zero"), delta -> {
                    });
            check(zero.usage() != null
                            && zero.usage().inputTokens() == 0
                            && zero.usage().outputTokens() == 0,
                    "measured zero usage was lost");
            Response missing = model.generateStream(
                    requestFor("missing"), delta -> {
                    });
            check(missing.usage() == null,
                    "missing usage was reported as measured zero");
            Response ended = model.generateStream(
                    requestFor("end"), delta -> {
                    });
            check(ended.usage() != null
                            && ended.usage().inputTokens() == 4
                            && ended.usage().outputTokens() == 5,
                    "stream-end usage not measured");
            int beforeRetry = captured.size();
            Response retried = model.generateStream(
                    requestFor("reject_stream_options"), delta -> {
                    });
            check(retried.usage() == null,
                    "retried stream should report unknown usage");
            check(captured.size() == beforeRetry + 2,
                    "compatibility retry count: "
                            + (captured.size() - beforeRetry));
            check(captured.get(beforeRetry).get("stream_options") != null,
                    "first attempt did not request usage");
            check(!captured.get(beforeRetry + 1).containsKey("stream_options"),
                    "retry still sent stream_options");
            Response nonstreamMissing = model.generate(
                    requestFor("nonstream_missing"));
            check(nonstreamMissing.usage() == null,
                    "nonstream missing usage was reported as zero");
            Response nonstreamZero = model.generate(
                    requestFor("nonstream_zero"));
            check(nonstreamZero.usage() != null
                            && nonstreamZero.usage().inputTokens() == 0
                            && nonstreamZero.usage().outputTokens() == 0,
                    "nonstream zero usage was lost");
            check(model.generate(requestFor("nonstream_partial")).usage() == null,
                    "nonstream partial usage was reported as measured");
            check(model.generate(requestFor("nonstream_invalid")).usage() == null,
                    "nonstream invalid usage was reported as measured");
        } finally {
            server.stop(0);
        }
    }

    private static Request requestFor(String prompt) {
        return Request.of(List.of(Message.of(Message.USER, prompt)));
    }

    private static Map<String, Object> nonStreamResponse() {
        Map<String, Object> message = new LinkedHashMap<>();
        message.put("role", "assistant");
        message.put("content", "hello");
        Map<String, Object> function = new LinkedHashMap<>();
        function.put("name", "echo");
        function.put("arguments", "{\"text\":\"hi\"}");
        Map<String, Object> call = new LinkedHashMap<>();
        call.put("id", "c1");
        call.put("function", function);
        message.put("tool_calls", List.of(call));
        Map<String, Object> choice = new LinkedHashMap<>();
        choice.put("message", message);
        choice.put("finish_reason", "stop");
        Map<String, Object> usage = new LinkedHashMap<>();
        usage.put("prompt_tokens", 3);
        usage.put("completion_tokens", 4);
        Map<String, Object> response = new LinkedHashMap<>();
        response.put("choices", List.of(choice));
        response.put("usage", usage);
        return response;
    }

    private static List<Map<String, Object>> streamChunks() {
        List<Map<String, Object>> chunks = new ArrayList<>();
        chunks.add(chunk(Map.of("content", "he")));
        chunks.add(chunk(Map.of("content", "llo")));
        Map<String, Object> callStart = new LinkedHashMap<>();
        callStart.put("index", 0);
        callStart.put("id", "c1");
        callStart.put("function", Map.of(
                "name", "echo", "arguments", "{\"text\":"));
        Map<String, Object> delta = new LinkedHashMap<>();
        delta.put("tool_calls", List.of(callStart));
        chunks.add(chunk(delta));
        Map<String, Object> callEnd = new LinkedHashMap<>();
        callEnd.put("index", 0);
        callEnd.put("function", Map.of("arguments", "\"hi\"}"));
        Map<String, Object> deltaEnd = new LinkedHashMap<>();
        deltaEnd.put("tool_calls", List.of(callEnd));
        chunks.add(chunk(deltaEnd));
        Map<String, Object> usage = new LinkedHashMap<>();
        usage.put("prompt_tokens", 3);
        usage.put("completion_tokens", 4);
        Map<String, Object> finalChunk = new LinkedHashMap<>();
        finalChunk.put("choices", List.of());
        finalChunk.put("usage", usage);
        chunks.add(finalChunk);
        return chunks;
    }

    private static Map<String, Object> chunk(Map<String, Object> delta) {
        Map<String, Object> choice = new LinkedHashMap<>();
        choice.put("delta", delta);
        Map<String, Object> chunk = new LinkedHashMap<>();
        chunk.put("choices", List.of(choice));
        return chunk;
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
