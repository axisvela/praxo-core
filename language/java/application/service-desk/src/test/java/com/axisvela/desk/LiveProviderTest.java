package com.axisvela.desk;

import com.axisvela.praxo.adapters.OpenAICompatibleModel;
import com.axisvela.praxo.adapters.OpenAIConfig;
import com.axisvela.praxo.util.Json;
import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import static org.junit.jupiter.api.Assertions.*;

class LiveProviderTest {
    @Test
    void loopbackOpenAIEndpointDrivesTheReviewFlow() throws Exception {
        HttpServer server = serve(List.of(
                toolCall("read_ticket", "{\"ticket_id\":\"ticket-100\"}"),
                toolCall("draft_resolution",
                        "{\"ticket_id\":\"ticket-100\",\"review_only\":true,"
                                + "\"proposal\":\"Check reset token expiry and prepare a customer reply.\"}"),
                content("Resolution ready for human review.")));
        try {
            DeskAgent agent = new DeskAgent();
            var result = agent.propose("acme", "ticket-100", "help", model(server));
            assertTrue(result.text().contains("reset token"));
            assertEquals(List.of("read_ticket", "draft_resolution"), result.trace());
        } finally {
            server.stop(0);
        }
    }

    @Test
    void loopbackProviderCannotExecuteRemediation() throws Exception {
        HttpServer server = serve(List.of(
                toolCall("execute_remediation", "{\"ticket_id\":\"ticket-100\"}")));
        try {
            DeskAgent agent = new DeskAgent();
            assertThrows(Exception.class,
                    () -> agent.propose("acme", "ticket-100", "execute", model(server)));
        } finally {
            server.stop(0);
        }
    }

    private static OpenAICompatibleModel model(HttpServer server) {
        String base = "http://127.0.0.1:" + server.getAddress().getPort() + "/v1";
        return new OpenAICompatibleModel(new OpenAIConfig(base, "", "fixture", 10, Map.of()));
    }

    private static HttpServer serve(List<String> responses) throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        AtomicInteger index = new AtomicInteger();
        server.createContext("/v1/chat/completions", exchange -> {
            exchange.getRequestBody().readAllBytes();
            String body = responses.get(Math.min(index.getAndIncrement(), responses.size() - 1));
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, bytes.length);
            exchange.getResponseBody().write(bytes);
            exchange.close();
        });
        server.start();
        return server;
    }

    private static String toolCall(String name, String arguments) {
        Map<String, Object> function = Map.of("name", name, "arguments", arguments);
        Map<String, Object> call = Map.of("id", "call-1", "type", "function", "function", function);
        Map<String, Object> message = Map.of("content", "", "tool_calls", List.of(call));
        Map<String, Object> choice = Map.of("message", message, "finish_reason", "tool_calls");
        return Json.stringify(Map.of("choices", List.of(choice)));
    }

    private static String content(String text) {
        Map<String, Object> message = Map.of("content", text);
        Map<String, Object> choice = Map.of("message", message, "finish_reason", "stop");
        return Json.stringify(Map.of("choices", List.of(choice)));
    }
}
