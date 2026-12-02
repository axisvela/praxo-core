package com.axisvela.praxo.adapters;

import com.axisvela.kelivela.Client;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.tool.Tool;

import java.net.URI;
import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

public final class KelivelaAdapter {
    private KelivelaAdapter() {
    }

    public record Config(
            String endpoint,
            String token,
            String templateId,
            String templateVersion,
            long ttlSeconds,
            List<String> capabilities,
            String network,
            String isolation,
            String cleanup,
            Duration timeout) {
        public Config {
            if (ttlSeconds <= 0) ttlSeconds = 60;
            if (capabilities == null || capabilities.isEmpty()) {
                capabilities = List.of("files.read", "files.write", "commands.execute");
            }
            if (network == null || network.isBlank()) network = "deny";
            if (isolation == null || isolation.isBlank()) isolation = "none";
            if (cleanup == null || cleanup.isBlank()) cleanup = "destroy";
            if (timeout == null) timeout = Duration.ofSeconds(10);
        }

        public void validate() {
            URI parsed = URI.create(endpoint);
            if (!"https".equals(parsed.getScheme()) && !"http".equals(parsed.getScheme())) {
                throw new IllegalArgumentException("endpoint must use https or loopback http");
            }
            if ("http".equals(parsed.getScheme()) && !isLoopback(parsed.getHost())) {
                throw new IllegalArgumentException("plain http is limited to loopback");
            }
            if (token == null || token.isBlank()) throw new IllegalArgumentException("token is required");
            if (templateId == null || templateId.isBlank()
                    || templateVersion == null || templateVersion.isBlank()) {
                throw new IllegalArgumentException("template id and version are required");
            }
            if (!cleanup.equals("destroy") && !cleanup.equals("detach")) {
                throw new IllegalArgumentException("cleanup must be destroy or detach");
            }
        }
    }

    public static final class Session {
        private final Client client;
        private final Client.Sandbox sandbox;
        private final String cleanup;

        public Session(Client client, Client.Sandbox sandbox, String cleanup) {
            this.client = client;
            this.sandbox = sandbox;
            this.cleanup = cleanup;
        }

        public String id() {
            return sandbox.id();
        }

        public byte[] read(String path) throws Exception {
            return client.readFile(id(), path).data();
        }

        public Client.FileEntry write(String path, byte[] data) throws Exception {
            return client.writeFile(id(), path, data, "");
        }

        public List<Client.FileEntry> list(String path) throws Exception {
            return client.listEntries(id(), path);
        }

        public void delete(String path, boolean recursive) throws Exception {
            client.deleteFile(id(), path, recursive);
        }

        public Client.Operation execute(List<String> argv, String cwd, long timeoutMs) throws Exception {
            if (argv == null || argv.isEmpty()) throw new IllegalArgumentException("argv is required");
            Client.SubmitOperationRequest request = new Client.SubmitOperationRequest(
                "command", argv, cwd == null || cwd.isBlank() ? null : cwd, timeoutMs, null);
            Client.Operation operation = client.submitOperation(id(), UUID.randomUUID().toString(), request);
            operation = client.waitOperation(operation.id(), Duration.ofMillis(timeoutMs + 5000));
            if (!operation.state().equals("succeeded")) {
                throw new Client.APIException(0,
                    operation.errorCode() == null ? "UNAVAILABLE" : operation.errorCode(),
                    "operation ended " + operation.state());
            }
            return operation;
        }

        public Client.Sandbox close() throws Exception {
            if (cleanup.equals("detach")) return sandbox;
            client.closeSandbox(id(), UUID.randomUUID().toString());
            return client.waitSandboxClosed(id(), Duration.ofSeconds(30));
        }

        public List<Tool> tools() {
            return List.of(new ReadTool(this), new WriteTool(this), new ListTool(this),
                new DeleteTool(this), new ExecuteTool(this));
        }
    }

    public static Session open(Config config, String idempotencyKey) throws Exception {
        config.validate();
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            throw new IllegalArgumentException("idempotencyKey is required");
        }
        Client client = new Client(config.endpoint(), config.token(), config.timeout());
        Client.CreateSandboxRequest request = new Client.CreateSandboxRequest(
            config.templateId(), config.templateVersion(), config.ttlSeconds(),
            config.capabilities(), new Client.Controls(config.network(), config.isolation()));
        Client.Sandbox sandbox = client.createSandbox(idempotencyKey, request);
        sandbox = client.waitSandbox(sandbox.id(), Duration.ofSeconds(30));
        if (!sandbox.state().equals("ready")) {
            throw new Client.APIException(0, "UNAVAILABLE", "sandbox is " + sandbox.state());
        }
        return new Session(client, sandbox, config.cleanup());
    }

    public static Session attach(Config config, String sandboxId) throws Exception {
        config.validate();
        Client client = new Client(config.endpoint(), config.token(), config.timeout());
        return new Session(client, client.attachSandbox(sandboxId), config.cleanup());
    }

    private abstract static class RemoteTool implements Tool {
        protected final Session session;

        RemoteTool(Session session) {
            this.session = session;
        }

        @Override
        public abstract String name();

        @Override
        public abstract String description();

        public abstract ToolSpec spec();

        @SuppressWarnings("unchecked")
        protected static List<String> argv(Object value) {
            List<String> out = new ArrayList<>();
            if (value instanceof List<?> list) {
                for (Object item : list) out.add(String.valueOf(item));
            }
            return out;
        }
    }

    private static final class ReadTool extends RemoteTool {
        ReadTool(Session session) { super(session); }
        public String name() { return "fs.read"; }
        public String description() { return "Read a UTF-8 file from the remote sandbox."; }
        public ToolSpec spec() {
            return new ToolSpec(name(), description(), Map.of(
                "type", "object", "required", List.of("path"),
                "properties", Map.of("path", Map.of("type", "string"))), null);
        }
        public Object invoke(Map<String, Object> args) throws Exception {
            String path = String.valueOf(args.get("path"));
            byte[] data = session.read(path);
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("path", path);
            out.put("content", new String(data, java.nio.charset.StandardCharsets.UTF_8));
            out.put("bytes", data.length);
            return out;
        }
    }

    private static final class WriteTool extends RemoteTool {
        WriteTool(Session session) { super(session); }
        public String name() { return "fs.write"; }
        public String description() { return "Write a UTF-8 file in the remote sandbox."; }
        public ToolSpec spec() {
            return new ToolSpec(name(), description(), Map.of(
                "type", "object", "required", List.of("path", "content"),
                "properties", Map.of("path", Map.of("type", "string"),
                    "content", Map.of("type", "string"))), "write");
        }
        public Object invoke(Map<String, Object> args) throws Exception {
            String path = String.valueOf(args.get("path"));
            byte[] data = String.valueOf(args.get("content")).getBytes(java.nio.charset.StandardCharsets.UTF_8);
            Client.FileEntry entry = session.write(path, data);
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("path", entry.path());
            out.put("size", entry.size());
            out.put("version", entry.version() == null ? "" : entry.version());
            return out;
        }
    }

    private static final class ListTool extends RemoteTool {
        ListTool(Session session) { super(session); }
        public String name() { return "fs.list"; }
        public String description() { return "List files in a remote sandbox directory."; }
        public ToolSpec spec() {
            return new ToolSpec(name(), description(), Map.of("type", "object",
                "properties", Map.of("path", Map.of("type", "string"))), null);
        }
        public Object invoke(Map<String, Object> args) throws Exception {
            List<Map<String, Object>> entries = new ArrayList<>();
            for (Client.FileEntry entry : session.list(String.valueOf(args.getOrDefault("path", "")))) {
                entries.add(Map.of("path", entry.path(), "name", entry.name(),
                    "size", entry.size(), "isDir", entry.isDir()));
            }
            return Map.of("entries", entries);
        }
    }

    private static final class DeleteTool extends RemoteTool {
        DeleteTool(Session session) { super(session); }
        public String name() { return "fs.delete"; }
        public String description() { return "Delete a file or directory in the remote sandbox."; }
        public ToolSpec spec() {
            return new ToolSpec(name(), description(), Map.of(
                "type", "object", "required", List.of("path"),
                "properties", Map.of("path", Map.of("type", "string"),
                    "recursive", Map.of("type", "boolean"))), "write");
        }
        public Object invoke(Map<String, Object> args) throws Exception {
            String path = String.valueOf(args.get("path"));
            session.delete(path, Boolean.TRUE.equals(args.get("recursive")));
            return Map.of("path", path, "status", "deleted");
        }
    }

    private static final class ExecuteTool extends RemoteTool {
        ExecuteTool(Session session) { super(session); }
        public String name() { return "fs.execute"; }
        public String description() { return "Execute a command in the remote sandbox."; }
        public ToolSpec spec() {
            return new ToolSpec(name(), description(), Map.of(
                "type", "object", "required", List.of("command"),
                "properties", Map.of("command", Map.of("type", "array",
                    "items", Map.of("type", "string")),
                    "cwd", Map.of("type", "string"),
                    "timeoutMs", Map.of("type", "integer"))), "execute");
        }
        public Object invoke(Map<String, Object> args) throws Exception {
            long timeoutMs = args.get("timeoutMs") instanceof Number number
                ? number.longValue() : 30000;
            Client.Operation operation = session.execute(
                argv(args.get("command")), String.valueOf(args.getOrDefault("cwd", "")), timeoutMs);
            return Map.of("exitCode", operation.exitCode() == null ? 0 : operation.exitCode(),
                "stdout", operation.stdout(), "stderr", operation.stderr());
        }
    }

    private static boolean isLoopback(String host) {
        return "localhost".equalsIgnoreCase(host) || "127.0.0.1".equals(host) || "::1".equals(host);
    }
}
