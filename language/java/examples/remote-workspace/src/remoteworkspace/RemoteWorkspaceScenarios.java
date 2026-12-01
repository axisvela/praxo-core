package remoteworkspace;

import com.axisvela.praxo.util.Json;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

public final class RemoteWorkspaceScenarios {
    private static final Set<String> TERMINAL = Set.of("succeeded", "failed", "canceled", "outcome_unknown");

    private RemoteWorkspaceScenarios() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 3) {
            System.err.println("usage: RemoteWorkspaceScenarios <baseUrl> <token> <scenarios.json>");
            System.exit(2);
        }
        Map<String, Object> fixture = Json.object(Files.readString(Path.of(args[2])));
        Client client = new Client(args[0], args[1]);
        Config config = new Config(args[0]);
        config.validate();
        RemoteSession session = client.open(config, "scenario-session");
        int failures = 0;
        try {
            for (Object item : Json.asArray(fixture.get("scenarios"))) {
                Map<String, Object> scenario = Json.asObject(item);
                String id = Json.string(scenario, "id");
                try {
                    for (Object stepItem : Json.asArray(scenario.get("steps"))) {
                        runStep(id, Json.asObject(stepItem), client, session);
                    }
                    System.out.println("PASS " + id);
                } catch (Throwable error) {
                    failures++;
                    System.out.println("FAIL " + id + ": " + error);
                }
            }
        } finally {
            session.close("scenario-close");
        }
        System.exit(failures > 0 ? 1 : 0);
    }

    private static void runStep(
            String scenarioId,
            Map<String, Object> step,
            Client client,
            RemoteSession session) throws Exception {
        String operation = Json.string(step, "op");
        String expectedError = Json.string(step, "errorCode");
        switch (operation) {
            case "write" -> {
                byte[] data = Base64.getDecoder().decode(Json.string(step, "contentBase64"));
                if (expectedError != null) {
                    expectError(() -> session.write(Json.string(step, "path"), data), expectedError);
                } else {
                    session.write(Json.string(step, "path"), data);
                }
            }
            case "read" -> {
                if (expectedError != null) {
                    expectError(() -> session.read(Json.string(step, "path")), expectedError);
                    return;
                }
                byte[] actual = session.read(Json.string(step, "path")).data();
                byte[] expected = Base64.getDecoder().decode(Json.string(step, "contentBase64"));
                if (!Arrays.equals(actual, expected)) {
                    throw new AssertionError("file content differs");
                }
            }
            case "list" -> {
                List<String> paths = new ArrayList<>();
                for (Map<String, Object> entry : session.entries(Json.string(step, "path"))) {
                    paths.add(Json.string(entry, "path"));
                }
                List<String> expected = Json.strings(step.get("paths"));
                if (!paths.equals(expected)) {
                    throw new AssertionError("paths " + paths + " != " + expected);
                }
            }
            case "delete" -> session.delete(Json.string(step, "path"));
            case "run" -> {
                Map<String, Object> result = session.run(Json.strings(step.get("argv")));
                String state = step.get("state") == null ? "succeeded" : Json.string(step, "state");
                if (!state.equals(Json.string(result, "state"))) {
                    throw new AssertionError("state " + Json.string(result, "state") + " != " + state);
                }
                if (step.get("exitCode") != null && Json.intValue(step.get("exitCode")) != Json.intValue(result.get("exitCode"))) {
                    throw new AssertionError("exit code differs");
                }
                if (step.get("stdout") != null && !Json.string(step, "stdout").equals(Json.string(result, "stdout"))) {
                    throw new AssertionError("stdout differs");
                }
            }
            case "idempotent" -> {
                Map<String, Object> request = new LinkedHashMap<>();
                request.put("idempotencyKey", scenarioId + "-key");
                request.put("argv", Json.strings(step.get("argv")));
                Map<String, Object> first = client.submitCommand(session.id(), request);
                Map<String, Object> second = client.submitCommand(session.id(), request);
                if (!Json.string(first, "id").equals(Json.string(second, "id"))) {
                    throw new AssertionError("idempotent operation id changed");
                }
            }
            default -> throw new AssertionError("unknown scenario operation " + operation);
        }
    }

    private static void expectError(ThrowingRunnable action, String code) throws Exception {
        try {
            action.run();
        } catch (RemoteException error) {
            if (!code.equals(error.code())) {
                throw new AssertionError("error code " + error.code() + " != " + code);
            }
            return;
        }
        throw new AssertionError("expected error " + code);
    }

    @FunctionalInterface
    private interface ThrowingRunnable {
        void run() throws Exception;
    }

    static final class Config {
        final String endpoint;
        String sessionMode = "create";
        String sessionId = "";
        double ttl = 60;
        String cleanup = "destroy";
        String files = "read-write";
        boolean execute = true;
        String network = "deny";
        double commandTimeout = 30;
        long maxOutputBytes = 1 << 20;

        Config(String endpoint) {
            this.endpoint = endpoint;
        }

        void validate() {
            URI uri;
            try {
                uri = URI.create(endpoint);
            } catch (IllegalArgumentException error) {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint is not a valid URL");
            }
            String scheme = uri.getScheme();
            if (!"https".equals(scheme) && !"http".equals(scheme)) {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported endpoint scheme");
            }
            String host = uri.getHost();
            if (host == null || host.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint host is required");
            }
            if (uri.getRawUserInfo() != null) {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint must not embed credentials");
            }
            if (uri.getRawQuery() != null || uri.getRawFragment() != null) {
                throw new RemoteException("INVALID_ARGUMENT", "endpoint must not include query or fragment");
            }
            if ("http".equals(scheme) && !isLoopback(host)) {
                throw new RemoteException("INVALID_ARGUMENT", "plain http is limited to loopback");
            }
            if (!"create".equals(sessionMode) && !"attach".equals(sessionMode)) {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported session mode");
            }
            if ("create".equals(sessionMode) && !sessionId.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "create mode must not set a session id");
            }
            if ("attach".equals(sessionMode) && sessionId.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "attach mode requires a session id");
            }
            if (!(ttl > 0 && ttl <= 86400)) {
                throw new RemoteException("INVALID_ARGUMENT", "ttl is out of range");
            }
            if (!"destroy".equals(cleanup) && !"detach".equals(cleanup)) {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported cleanup");
            }
            if ("create".equals(sessionMode) && !"destroy".equals(cleanup)) {
                throw new RemoteException("INVALID_ARGUMENT", "created sessions must be destroyed");
            }
            if (!"read".equals(files) && !"read-write".equals(files)) {
                throw new RemoteException("INVALID_ARGUMENT", "unsupported files mode");
            }
            if (!"deny".equals(network)) {
                throw new RemoteException("INVALID_ARGUMENT", "only network deny is supported");
            }
            if (!(commandTimeout > 0 && commandTimeout <= 3600)) {
                throw new RemoteException("INVALID_ARGUMENT", "command timeout is out of range");
            }
            if (!(maxOutputBytes > 0 && maxOutputBytes <= (16 << 20))) {
                throw new RemoteException("INVALID_ARGUMENT", "max output bytes is out of range");
            }
        }

        private static boolean isLoopback(String host) {
            String value = host.startsWith("[") && host.endsWith("]") ? host.substring(1, host.length() - 1) : host;
            return "localhost".equals(value) || "::1".equals(value) || value.startsWith("127.");
        }
    }

    static final class RemoteException extends RuntimeException {
        private final String code;
        private final String operationId;

        RemoteException(String code, String message) {
            this(code, message, "");
        }

        RemoteException(String code, String message, String operationId) {
            super("remote workspace: " + code + ": " + message);
            this.code = code;
            this.operationId = operationId;
        }

        String code() {
            return code;
        }

        String operationId() {
            return operationId;
        }
    }

    record FileData(byte[] data, Map<String, Object> entry) {
    }

    static final class RemoteSession {
        private final Client client;
        private final String id;

        RemoteSession(Client client, String id) {
            this.client = client;
            this.id = id;
        }

        String id() {
            return id;
        }

        Map<String, Object> write(String path, byte[] data) throws Exception {
            Map<String, Object> body = new LinkedHashMap<>();
            body.put("contentBase64", Base64.getEncoder().encodeToString(data));
            return client.writeFile(id, path, body);
        }

        FileData read(String path) throws Exception {
            Map<String, Object> payload = client.readFile(id, path);
            byte[] data = Base64.getDecoder().decode(Json.string(payload, "contentBase64"));
            return new FileData(data, payload);
        }

        List<Map<String, Object>> entries(String path) throws Exception {
            Map<String, Object> payload = client.listEntries(id, path);
            List<Map<String, Object>> entries = new ArrayList<>();
            for (Object item : Json.asArray(payload.get("entries"))) {
                entries.add(Json.asObject(item));
            }
            return entries;
        }

        void delete(String path) throws Exception {
            client.deleteFile(id, path);
        }

        Map<String, Object> run(List<String> argv) throws Exception {
            if (argv.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "argv is required");
            }
            Map<String, Object> request = new LinkedHashMap<>();
            request.put("idempotencyKey", UUID.randomUUID().toString());
            request.put("argv", argv);
            request.put("timeoutMs", 30000);
            request.put("maxOutputBytes", 1 << 20);
            Map<String, Object> operation = client.submitCommand(id, request);
            long deadline = System.currentTimeMillis() + 35000;
            while (!TERMINAL.contains(Json.string(operation, "state"))) {
                if (System.currentTimeMillis() > deadline) {
                    try {
                        client.cancel(Json.string(operation, "id"), UUID.randomUUID().toString());
                    } catch (RemoteException ignored) {
                        // The operation id remains the evidence.
                    }
                    throw new RemoteException("OUTCOME_UNKNOWN", "command did not finish", Json.string(operation, "id"));
                }
                Thread.sleep(10);
                operation = client.getOperation(Json.string(operation, "id"));
            }
            if (!"succeeded".equals(Json.string(operation, "state"))) {
                String code = "UNAVAILABLE";
                Object error = operation.get("error");
                if (error instanceof Map<?, ?>) {
                    String candidate = Json.string(Json.asObject(error), "code");
                    if (candidate != null) {
                        code = candidate;
                    }
                }
                throw new RemoteException(code, "operation ended " + Json.string(operation, "state"));
            }
            return operation;
        }

        void close(String key) throws Exception {
            client.closeSession(id, key);
        }
    }

    static final class Client {
        private final String base;
        private final String token;
        private final HttpClient http;

        Client(String base, String token) {
            this.base = base.replaceAll("/+$", "");
            this.token = token;
            this.http = HttpClient.newBuilder()
                    .followRedirects(HttpClient.Redirect.NEVER)
                    .connectTimeout(Duration.ofSeconds(10))
                    .build();
        }

        RemoteSession open(Config config, String idempotencyKey) throws Exception {
            config.validate();
            if ("attach".equals(config.sessionMode)) {
                Map<String, Object> attached = request("POST", "/sessions/" + encode(config.sessionId) + "/attach", null, null, null);
                return new RemoteSession(this, Json.string(attached, "id"));
            }
            List<String> capabilities = new ArrayList<>();
            capabilities.add("files.read");
            if ("read-write".equals(config.files)) {
                capabilities.add("files.write");
            }
            if (config.execute) {
                capabilities.add("commands.execute");
            }
            Map<String, Object> body = new LinkedHashMap<>();
            body.put("idempotencyKey", idempotencyKey);
            body.put("ttlMs", (long) (config.ttl * 1000));
            body.put("capabilities", capabilities);
            Map<String, Object> created = createSession(body);
            return new RemoteSession(this, Json.string(created, "id"));
        }

        Map<String, Object> createSession(Map<String, Object> body) throws Exception {
            String key = Json.string(body, "idempotencyKey");
            if (key == null || key.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "idempotency key is required");
            }
            return request("POST", "/sessions", null, body, key);
        }

        Map<String, Object> submitCommand(String sessionId, Map<String, Object> body) throws Exception {
            String key = Json.string(body, "idempotencyKey");
            if (key == null || key.isEmpty()) {
                throw new RemoteException("INVALID_ARGUMENT", "idempotency key is required");
            }
            return request("POST", "/sessions/" + encode(sessionId) + "/operations", null, body, key);
        }

        Map<String, Object> getOperation(String id) throws Exception {
            return request("GET", "/operations/" + encode(id), null, null, null);
        }

        Map<String, Object> cancel(String id, String key) throws Exception {
            return request("POST", "/operations/" + encode(id) + "/cancel", null, null, key);
        }

        Map<String, Object> closeSession(String id, String key) throws Exception {
            return request("POST", "/sessions/" + encode(id) + "/close", null, null, key);
        }

        Map<String, Object> readFile(String sessionId, String path) throws Exception {
            return request("GET", "/sessions/" + encode(sessionId) + "/files", Map.of("path", path), null, null);
        }

        Map<String, Object> writeFile(String sessionId, String path, Map<String, Object> body) throws Exception {
            return request("PUT", "/sessions/" + encode(sessionId) + "/files", Map.of("path", path), body, null);
        }

        void deleteFile(String sessionId, String path) throws Exception {
            request("DELETE", "/sessions/" + encode(sessionId) + "/files", Map.of("path", path), null, null);
        }

        Map<String, Object> listEntries(String sessionId, String path) throws Exception {
            return request("GET", "/sessions/" + encode(sessionId) + "/entries", Map.of("path", path == null ? "" : path), null, null);
        }

        private Map<String, Object> request(
                String method,
                String path,
                Map<String, String> query,
                Map<String, Object> body,
                String idempotencyKey) throws Exception {
            StringBuilder url = new StringBuilder(base).append("/workspace/v1").append(path);
            if (query != null && !query.isEmpty()) {
                url.append('?');
                boolean first = true;
                for (Map.Entry<String, String> entry : query.entrySet()) {
                    if (!first) {
                        url.append('&');
                    }
                    first = false;
                    url.append(URLEncoder.encode(entry.getKey(), StandardCharsets.UTF_8));
                    url.append('=');
                    url.append(URLEncoder.encode(entry.getValue(), StandardCharsets.UTF_8));
                }
            }
            HttpRequest.Builder builder = HttpRequest.newBuilder(URI.create(url.toString()))
                    .timeout(Duration.ofSeconds(10))
                    .header("Authorization", "Bearer " + token);
            if (idempotencyKey != null) {
                builder.header("Idempotency-Key", idempotencyKey);
            }
            if (body != null) {
                builder.header("Content-Type", "application/json");
                builder.method(method, HttpRequest.BodyPublishers.ofString(Json.stringify(body)));
            } else {
                builder.method(method, HttpRequest.BodyPublishers.noBody());
            }
            HttpResponse<String> response = http.send(builder.build(), HttpResponse.BodyHandlers.ofString());
            if (response.statusCode() >= 300) {
                throw httpError(response.statusCode(), response.body());
            }
            return response.body().isEmpty() ? Map.of() : Json.object(response.body());
        }

        private static RemoteException httpError(int status, String body) {
            try {
                Map<String, Object> payload = Json.object(body);
                Object error = payload.get("error");
                if (error instanceof Map<?, ?>) {
                    Map<String, Object> detail = Json.asObject(error);
                    String code = Json.string(detail, "code");
                    if (code != null) {
                        return new RemoteException(code, Json.string(detail, "message"), Json.string(detail, "operationId"));
                    }
                }
            } catch (RuntimeException ignored) {
                // Fall through to the status mapping.
            }
            String code = switch (status) {
                case 400 -> "INVALID_ARGUMENT";
                case 401 -> "UNAUTHENTICATED";
                case 403 -> "PERMISSION_DENIED";
                case 404 -> "NOT_FOUND";
                case 409 -> "CONFLICT";
                case 422 -> "CAPABILITY_UNSUPPORTED";
                case 429 -> "RESOURCE_EXHAUSTED";
                case 503 -> "UNAVAILABLE";
                case 504 -> "DEADLINE_EXCEEDED";
                default -> "UNAVAILABLE";
            };
            return new RemoteException(code, "unexpected status " + status);
        }

        private static String encode(String value) {
            return URLEncoder.encode(value, StandardCharsets.UTF_8);
        }
    }
}
