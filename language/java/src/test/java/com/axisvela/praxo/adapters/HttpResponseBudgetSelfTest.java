package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.stream.Collectors;

public final class HttpResponseBudgetSelfTest {
    private HttpResponseBudgetSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        require("abcd".equals(HttpResponseBudget.readString(
                new ByteArrayInputStream("abcd".getBytes(StandardCharsets.UTF_8)),
                4, "test")), "exact response limit");
        boolean oversized = false;
        try {
            HttpResponseBudget.readString(
                    new ByteArrayInputStream("abcde".getBytes(StandardCharsets.UTF_8)),
                    4, "test");
        } catch (PraxoException error) {
            oversized = error.code.equals("MODEL_HTTP")
                    && error.getMessage().contains("exceeds size limit");
        }
        require(oversized, "oversized response rejected");
        require(HttpResponseBudget.addStreamBytes(
                HttpResponseBudget.STREAM_LIMIT - 1, 1, "test")
                == HttpResponseBudget.STREAM_LIMIT, "exact stream limit");
        boolean streamOversized = false;
        try {
            HttpResponseBudget.addStreamBytes(
                    HttpResponseBudget.STREAM_LIMIT - 1, 2, "test");
        } catch (PraxoException error) {
            streamOversized = error.code.equals("MODEL_STREAM");
        }
        require(streamOversized, "oversized stream rejected");
        boolean customCode = false;
        try {
            HttpResponseBudget.readString(
                    new ByteArrayInputStream("abcde".getBytes(StandardCharsets.UTF_8)),
                    4, "mcp", "MCP_TRANSPORT");
        } catch (PraxoException error) {
            customCode = error.code.equals("MCP_TRANSPORT")
                    && error.getMessage().contains("exceeds size limit");
        }
        require(customCode, "custom response limit code");
        List<String> lines;
        try (var stream = HttpResponseBudget.boundedLines(
                new ByteArrayInputStream("a\r\nb\n".getBytes(StandardCharsets.UTF_8)),
                "test")) {
            lines = stream.collect(Collectors.toList());
        }
        require(lines.equals(List.of("a", "b")), "bounded line reader");
        System.out.println("http response budget self-test passed");
    }

    private static void require(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
