package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.tool.FuncTool;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.net.InetAddress;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Supplier;

public final class Kelivela {
    private static final HttpClient CLIENT = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(30))
            .followRedirects(HttpClient.Redirect.NEVER)
            .build();
    private static final AtomicLong KEYS = new AtomicLong();
    private static final Duration SANDBOX_TIMEOUT = Duration.ofSeconds(30);
    private static final Duration OPERATION_GRACE = Duration.ofSeconds(5);

    private Kelivela() {
    }

    public record Config(
            String endpoint,
            String token,
            String templateId,
            String templateVersion,
            int ttlSeconds,
            List<String> capabilities,
            String network,
            String isolation,
            String cleanup,
            Transport transport,
            Supplier<String> idempotencyKey) {

        public Config {
            capabilities = capabilities == null ? List.of() : List.copyOf(capabilities);
            network = network == null || network.isBlank() ? "deny" : network;
            isolation = isolation == null || isolation.isBlank() ? "none" : isolation;
            cleanup = cleanup == null || cleanup.isBlank() ? "destroy" : cleanup;
            transport = transport == null ? Kelivela::send : transport;
        }

        public Config(
                String endpoint,
                String token,
                String templateId,
                String templateVersion) {
            this(
                    endpoint,
                    token,
                    templateId,
                    templateVersion,
                    60,
                    List.of("files.read", "files.write", "commands.execute"),
                    "deny",
                    "none",
                    "destroy",
                    null,
                    null);
        }

        public Config(
                String endpoint,
                String token,
                String templateId,
                String templateVersion,
                Transport transport) {
            this(
                    endpoint,
                    token,
                    templateId,
                    templateVersion,
                    60,
                    List.of("files.read", "files.write", "commands.execute"),
                    "deny",
                    "none",
                    "destroy",
                    transport,
                    null);
        }
    }

    public record Request(
            String method,
            String url,
            Map<String, String> headers,
            String body) {
    }

    public record Response(int status, String body) {
    }

    public interface Transport {
        Response send(Request request) throws Exception;
    }

    public static final class Session {
        private final Config config;
        private final String id;
        private final Map<String, Object> sandbox;

        Session(Config config, String id, Map<String, Object> sandbox) {
            this.config = config;
            this.id = id;
            this.sandbox = sandbox;
        }

        public Config config() {
            return config;
        }

        public String id() {
            return id;
        }

        public Map<String, Object> sandbox() {
            return sandbox;
        }

        public String cleanup() {
            return config.cleanup();
        }

        public String read(String path) {
            return Kelivela.read(this, path);
        }

        public Map<String, Object> write(String path, String content) {
            return Kelivela.write(this, path, content);
        }

        public List<Object> list(String path) {
            return Kelivela.list(this, path);
        }

        public void delete(String path, boolean recursive) {
            Kelivela.delete(this, path, recursive);
        }

        public Map<String, Object> execute(
                List<String> argv,
                String cwd,
                int timeoutMs) {
            return Kelivela.execute(this, argv, cwd, timeoutMs);
        }

        public List<Tool> tools() {
            return Kelivela.tools(this);
        }

        public Map<String, Object> close() {
            return Kelivela.close(this);
        }
    }

    public static Session open(Config config, String idempotencyKey) {
        validate(config);
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            throw new PraxoException(
                    "KELIVELA_INVALID_ARGUMENT",
                    "kelivela: idempotency key is required");
        }
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("templateId", config.templateId());
        body.put("templateVersion", config.templateVersion());
        body.put("ttlSeconds", config.ttlSeconds());
        body.put("capabilities", config.capabilities());
        Map<String, Object> requirements = new LinkedHashMap<>();
        requirements.put("network", config.network());
        requirements.put("isolation", config.isolation());
        body.put("requirements", requirements);
        Map<String, Object> created =
                request(config, "POST", "/sandboxes", idempotencyKey, body);
        String id = text(created, "id");
        if (id.isEmpty()) {
            throw new PraxoException(
                    "KELIVELA_RESPONSE",
                    "kelivela: create response has no sandbox id");
        }
        Map<String, Object> sandbox = waitSandbox(config, id, false);
        String state = text(sandbox, "state");
        if (!state.equals("ready")) {
            throw new PraxoException(
                    "KELIVELA_UNAVAILABLE",
                    "kelivela: sandbox is " + state);
        }
        return new Session(config, id, sandbox);
    }

    public static Session attach(Config config, String sandboxId) {
        validate(config);
        if (sandboxId == null || sandboxId.isBlank()) {
            throw new PraxoException(
                    "KELIVELA_INVALID_ARGUMENT",
                    "kelivela: sandbox id is required");
        }
        Map<String, Object> sandbox = request(
                config,
                "POST",
                "/sandboxes/" + encode(sandboxId) + "/attach",
                null,
                null);
        String id = text(sandbox, "id");
        return new Session(config, id.isEmpty() ? sandboxId : id, sandbox);
    }

    private static void validate(Config config) {
        if (config == null) {
            throw new PraxoException(
                    "KELIVELA_INVALID_CONFIG",
                    "kelivela: config is required");
        }
        URI uri;
        try {
            uri = URI.create(config.endpoint() == null ? "" : config.endpoint());
        } catch (IllegalArgumentException error) {
            throw invalid("endpoint is invalid");
        }
        if (!uri.isAbsolute() || uri.getHost() == null || uri.getHost().isEmpty()) {
            throw invalid("endpoint is invalid");
        }
        if (uri.getUserInfo() != null
                || uri.getQuery() != null
                || uri.getFragment() != null) {
            throw invalid("endpoint must not contain credentials, query, or fragment");
        }
        if (uri.getScheme().equals("http")) {
            if (!loopback(uri.getHost())) {
                throw invalid("plain http is limited to loopback");
            }
        } else if (!uri.getScheme().equals("https")) {
            throw invalid("endpoint must use https or loopback http");
        }
        if (blank(config.token())
                || blank(config.templateId())
                || blank(config.templateVersion())) {
            throw invalid("token, template id and version are required");
        }
        if (config.ttlSeconds() <= 0 || config.ttlSeconds() > 86400) {
            throw invalid("ttl must be within (0, 86400]");
        }
        if (!config.cleanup().equals("destroy")
                && !config.cleanup().equals("detach")) {
            throw invalid("cleanup must be destroy or detach");
        }
        if (config.capabilities().isEmpty()) {
            throw invalid("at least one capability is required");
        }
    }

    private static boolean loopback(String host) {
        if (host.equals("localhost") || host.equals("::1") || host.equals("[::1]")) {
            return true;
        }
        try {
            return InetAddress.getByName(host).isLoopbackAddress();
        } catch (Exception error) {
            return false;
        }
    }

    private static PraxoException invalid(String message) {
        return new PraxoException(
                "KELIVELA_INVALID_CONFIG",
                "kelivela: " + message);
    }

    private static boolean blank(String value) {
        return value == null || value.isEmpty();
    }

    private static String baseUrl(Config config) {
        return config.endpoint().replaceAll("/+$", "") + "/sandbox/v1";
    }

    private static Map<String, Object> request(
            Config config,
            String method,
            String path,
            String idempotencyKey,
            Map<String, Object> body) {
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("Authorization", "Bearer " + config.token());
        headers.put("Accept", "application/json");
        String encoded = null;
        if (body != null) {
            headers.put("Content-Type", "application/json");
            encoded = Json.stringify(body);
        }
        if (idempotencyKey != null && !idempotencyKey.isEmpty()) {
            headers.put("Idempotency-Key", idempotencyKey);
        }
        Response response;
        try {
            response = config.transport().send(new Request(
                    method,
                    baseUrl(config) + path,
                    headers,
                    encoded));
        } catch (PraxoException error) {
            throw error;
        } catch (Exception error) {
            throw new PraxoException(
                    "KELIVELA_UNAVAILABLE",
                    "kelivela: " + message(error));
        }
        if (response.status() < 200 || response.status() >= 300) {
            throw apiError(response.status(), response.body());
        }
        String text = response.body() == null ? "" : response.body().trim();
        if (text.isEmpty()) {
            return new LinkedHashMap<>();
        }
        try {
            return Json.asObject(Json.parse(text));
        } catch (RuntimeException error) {
            throw new PraxoException(
                    "KELIVELA_RESPONSE",
                    "kelivela: invalid response");
        }
    }

    private static Response send(Request request) {
        try {
            java.net.http.HttpRequest.Builder builder =
                    java.net.http.HttpRequest.newBuilder(URI.create(request.url()))
                            .timeout(Duration.ofSeconds(30));
            if (request.body() == null) {
                builder.method(
                        request.method(),
                        java.net.http.HttpRequest.BodyPublishers.noBody());
            } else {
                builder.method(
                        request.method(),
                        java.net.http.HttpRequest.BodyPublishers.ofString(
                                request.body(),
                                StandardCharsets.UTF_8));
            }
            for (Map.Entry<String, String> header : request.headers().entrySet()) {
                builder.header(header.getKey(), header.getValue());
            }
            HttpResponse<String> response = CLIENT.send(
                    builder.build(),
                    HttpResponse.BodyHandlers.ofString());
            return new Response(response.statusCode(), response.body());
        } catch (Exception error) {
            throw new PraxoException(
                    "KELIVELA_UNAVAILABLE",
                    "kelivela: " + message(error));
        }
    }

    private static String message(Exception error) {
        String text = error.getMessage();
        return text == null || text.isBlank()
                ? error.getClass().getSimpleName()
                : text;
    }

    private static PraxoException apiError(int status, String body) {
        String code = "";
        String message = "";
        try {
            Map<String, Object> root = Json.asObject(Json.parse(body));
            Object error = root.get("error");
            if (error instanceof Map<?, ?>) {
                Map<String, Object> detail = Json.asObject(error);
                code = string(detail.get("code"));
                message = string(detail.get("message"));
            }
        } catch (RuntimeException ignored) {
        }
        String detail = code.isEmpty()
                ? "kelivela: HTTP " + status
                : "kelivela: " + code + ": "
                        + (message.isEmpty() ? "request failed" : message);
        return new PraxoException(errorCode(code), detail);
    }

    private static String errorCode(String code) {
        return switch (code) {
            case "" -> "KELIVELA_HTTP";
            case "NOT_FOUND" -> "KELIVELA_NOT_FOUND";
            case "PERMISSION_DENIED" -> "KELIVELA_PERMISSION_DENIED";
            case "DEADLINE_EXCEEDED" -> "KELIVELA_DEADLINE_EXCEEDED";
            case "CONFLICT" -> "KELIVELA_CONFLICT";
            case "UNAUTHENTICATED" -> "KELIVELA_UNAUTHENTICATED";
            case "INVALID_ARGUMENT" -> "KELIVELA_INVALID_ARGUMENT";
            default -> "KELIVELA_ERROR";
        };
    }

    private static String text(Map<String, Object> object, String key) {
        return string(object.get(key));
    }

    private static String string(Object value) {
        return value instanceof String text ? text : "";
    }

    private static Map<String, Object> object(Object value) {
        if (value instanceof Map<?, ?>) {
            return Json.asObject(value);
        }
        return new LinkedHashMap<>();
    }

    private static String encode(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8)
                .replace("+", "%20");
    }

    private static String filesPath(Session session, String path) {
        return "/sandboxes/" + encode(session.id())
                + "/files?path=" + encode(path);
    }

    private static Map<String, Object> waitSandbox(
            Config config,
            String id,
            boolean closed) {
        long deadline = System.nanoTime() + SANDBOX_TIMEOUT.toNanos();
        while (true) {
            Map<String, Object> sandbox = request(
                    config,
                    "GET",
                    "/sandboxes/" + encode(id),
                    null,
                    null);
            String state = text(sandbox, "state");
            boolean terminal = state.equals("closed")
                    || state.equals("failed")
                    || state.equals("cleanup_unknown")
                    || (!closed && state.equals("ready"));
            if (terminal) {
                return sandbox;
            }
            if (System.nanoTime() >= deadline) {
                throw new PraxoException(
                        "KELIVELA_TIMEOUT",
                        "kelivela: timed out waiting for sandbox");
            }
            pause();
        }
    }

    private static Map<String, Object> waitOperation(Config config, String id, int timeoutMs) {
        long deadline = System.nanoTime()
                + Duration.ofMillis(timeoutMs).plus(OPERATION_GRACE).toNanos();
        while (true) {
            Map<String, Object> operation = request(
                    config,
                    "GET",
                    "/operations/" + encode(id),
                    null,
                    null);
            String state = text(operation, "state");
            if (state.equals("succeeded")
                    || state.equals("failed")
                    || state.equals("canceled")
                    || state.equals("outcome_unknown")) {
                return operation;
            }
            if (System.nanoTime() >= deadline) {
                throw new PraxoException(
                        "KELIVELA_TIMEOUT",
                        "kelivela: timed out waiting for operation");
            }
            pause();
        }
    }

    private static void pause() {
        try {
            Thread.sleep(50);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new PraxoException(
                    "KELIVELA_TIMEOUT",
                    "kelivela: interrupted while waiting");
        }
    }

    private static String nextKey(Config config) {
        Supplier<String> custom = config.idempotencyKey();
        if (custom != null) {
            String value = custom.get();
            if (value != null && !value.isEmpty()) {
                return value;
            }
        }
        return System.currentTimeMillis() + "-" + KEYS.incrementAndGet();
    }

    private static String read(Session session, String path) {
        Map<String, Object> body = request(
                session.config(),
                "GET",
                filesPath(session, path),
                null,
                null);
        String encoded = text(body, "contentBase64");
        if (encoded.isEmpty()) {
            throw new PraxoException(
                    "KELIVELA_RESPONSE",
                    "kelivela: read response has no content");
        }
        try {
            byte[] data = Base64.getDecoder().decode(encoded);
            return new String(data, StandardCharsets.UTF_8);
        } catch (IllegalArgumentException error) {
            throw new PraxoException(
                    "KELIVELA_RESPONSE",
                    "kelivela: read response has invalid content");
        }
    }

    private static Map<String, Object> write(
            Session session,
            String path,
            String content) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put(
                "contentBase64",
                Base64.getEncoder().encodeToString(
                        content.getBytes(StandardCharsets.UTF_8)));
        return request(
                session.config(),
                "PUT",
                filesPath(session, path),
                null,
                body);
    }

    private static List<Object> list(Session session, String path) {
        Map<String, Object> body = request(
                session.config(),
                "GET",
                "/sandboxes/" + encode(session.id())
                        + "/entries?path=" + encode(path),
                null,
                null);
        Object entries = body.get("entries");
        if (entries instanceof List<?> list) {
            return List.copyOf(list);
        }
        return List.of();
    }

    private static void delete(Session session, String path, boolean recursive) {
        request(
                session.config(),
                "DELETE",
                filesPath(session, path) + (recursive ? "&recursive=true" : ""),
                null,
                null);
    }

    private static Map<String, Object> execute(
            Session session,
            List<String> argv,
            String cwd,
            int timeoutMs) {
        if (argv == null || argv.isEmpty()) {
            throw new PraxoException(
                    "KELIVELA_INVALID_ARGUMENT",
                    "kelivela: argv is required");
        }
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("kind", "command");
        body.put("argv", argv);
        body.put("timeoutMs", timeoutMs);
        if (cwd != null && !cwd.isEmpty()) {
            body.put("dir", cwd);
        }
        Map<String, Object> submitted = request(
                session.config(),
                "POST",
                "/sandboxes/" + encode(session.id()) + "/operations",
                nextKey(session.config()),
                body);
        String id = text(submitted, "id");
        if (id.isEmpty()) {
            throw new PraxoException(
                    "KELIVELA_RESPONSE",
                    "kelivela: submit response has no operation id");
        }
        Map<String, Object> finished = waitOperation(session.config(), id, timeoutMs);
        String state = text(finished, "state");
        if (!state.equals("succeeded")) {
            String code = string(object(finished.get("error")).get("code"));
            throw new PraxoException(
                    "KELIVELA_OPERATION_FAILED",
                    "kelivela: operation ended " + state
                            + (code.isEmpty() ? "" : " (" + code + ")"));
        }
        return finished;
    }

    private static Map<String, Object> close(Session session) {
        if (session.cleanup().equals("detach")) {
            return session.sandbox();
        }
        request(
                session.config(),
                "POST",
                "/sandboxes/" + encode(session.id()) + "/close",
                nextKey(session.config()),
                null);
        return waitSandbox(session.config(), session.id(), true);
    }

    private static String argString(Map<String, Object> arguments, String name) {
        Object value = arguments.get(name);
        if (value instanceof String text) {
            return text;
        }
        throw new PraxoException(
                "KELIVELA_INVALID_ARGUMENT",
                "kelivela: " + name + " is required");
    }

    private static List<String> argStrings(Map<String, Object> arguments, String name) {
        Object value = arguments.get(name);
        if (!(value instanceof List<?> list)) {
            throw new PraxoException(
                    "KELIVELA_INVALID_ARGUMENT",
                    "kelivela: " + name + " is required");
        }
        List<String> out = new ArrayList<>();
        for (Object item : list) {
            if (!(item instanceof String text)) {
                throw new PraxoException(
                        "KELIVELA_INVALID_ARGUMENT",
                        "kelivela: " + name + " must contain strings");
            }
            out.add(text);
        }
        return out;
    }

    private static List<Tool> tools(Session session) {
        List<Tool> tools = new ArrayList<>();
        tools.add(new FuncTool(
                "fs.read",
                "Read a UTF-8 file from the remote sandbox.",
                arguments -> {
                    String path = argString(arguments, "path");
                    String content = read(session, path);
                    Map<String, Object> result = new LinkedHashMap<>();
                    result.put("path", path);
                    result.put("content", content);
                    result.put(
                            "bytes",
                            content.getBytes(StandardCharsets.UTF_8).length);
                    return result;
                }));
        tools.add(new FuncTool(
                "fs.write",
                "Write a UTF-8 file in the remote sandbox.",
                arguments -> write(
                        session,
                        argString(arguments, "path"),
                        argString(arguments, "content"))));
        tools.add(new FuncTool(
                "fs.list",
                "List files in a remote sandbox directory.",
                arguments -> {
                    String path = arguments.get("path") instanceof String text
                            ? text
                            : "";
                    Map<String, Object> result = new LinkedHashMap<>();
                    result.put("entries", list(session, path));
                    return result;
                }));
        tools.add(new FuncTool(
                "fs.delete",
                "Delete a file or directory in the remote sandbox.",
                arguments -> {
                    String path = argString(arguments, "path");
                    boolean recursive = arguments.get("recursive") instanceof Boolean flag
                            && flag;
                    delete(session, path, recursive);
                    Map<String, Object> result = new LinkedHashMap<>();
                    result.put("path", path);
                    result.put("status", "deleted");
                    return result;
                }));
        tools.add(new FuncTool(
                "fs.execute",
                "Execute a command in the remote sandbox.",
                arguments -> {
                    List<String> argv = arguments.get("command") instanceof List<?>
                            ? argStrings(arguments, "command")
                            : argStrings(arguments, "argv");
                    String cwd = arguments.get("cwd") instanceof String text ? text : "";
                    int timeoutMs = arguments.get("timeoutMs") instanceof Number number
                            ? number.intValue()
                            : 30000;
                    Map<String, Object> operation =
                            execute(session, argv, cwd, timeoutMs);
                    Map<String, Object> result = new LinkedHashMap<>();
                    result.put("exitCode", integer(operation.get("exitCode")));
                    result.put("stdout", text(operation, "stdout"));
                    result.put("stderr", text(operation, "stderr"));
                    return result;
                }));
        return tools;
    }

    private static int integer(Object value) {
        return value instanceof Number number ? number.intValue() : 0;
    }
}
