package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class KelivelaSelfTest {
    private KelivelaSelfTest() {
    }

    public static void main(String[] args) {
        Fake fake = new Fake();
        Kelivela.Config config = new Kelivela.Config(
                "https://kelivela.test/",
                "token-1",
                "python",
                "3.12",
                90,
                List.of("files.read", "commands.execute"),
                "deny",
                "none",
                "destroy",
                fake,
                () -> "key-fixed");
        Kelivela.Session session = Kelivela.open(config, "open-key");
        check(session.id().equals("sbx-1"), "sandbox id");
        check(fake.calls.size() == 2, "create and poll");
        Kelivela.Request create = fake.calls.get(0);
        check(create.method().equals("POST"), "create method");
        check(create.url().equals("https://kelivela.test/sandbox/v1/sandboxes"),
                "create url");
        check(create.headers().get("Authorization").equals("Bearer token-1"),
                "authorization");
        check(create.headers().get("Idempotency-Key").equals("open-key"),
                "idempotency");
        Map<String, Object> body = Json.object(create.body());
        check(body.get("templateId").equals("python"), "template");
        check(body.get("ttlSeconds").equals(90L), "ttl");
        check(Json.asObject(body.get("requirements")).get("network").equals("deny"),
                "network");

        List<Tool> tools = session.tools();
        check(tools.size() == 5, "tool count");
        check(tools.get(0).name().equals("fs.read"), "read tool");
        check(tools.get(1).name().equals("fs.write"), "write tool");
        check(tools.get(2).name().equals("fs.list"), "list tool");
        check(tools.get(3).name().equals("fs.delete"), "delete tool");
        check(tools.get(4).name().equals("fs.execute"), "execute tool");

        check(session.read("a.txt").equals("hello"), "read");
        check(fake.lastPath().equals("/sandboxes/sbx-1/files?path=a.txt"),
                "read path");

        Map<String, Object> write = session.write("dir/a.txt", "héllo");
        check(write.get("path").equals("dir/a.txt"), "write result");
        Map<String, Object> writeBody = Json.object(fake.lastBody());
        check(writeBody.get("contentBase64").equals(
                Base64.getEncoder().encodeToString(
                        "héllo".getBytes(StandardCharsets.UTF_8))), "write body");
        check(fake.lastHeaders().get("Content-Type").equals("application/json"),
                "write content type");

        List<Object> entries = session.list("dir");
        check(entries.size() == 2, "list entries");
        session.delete("dir", true);
        check(fake.lastPath().equals(
                "/sandboxes/sbx-1/files?path=dir&recursive=true"), "delete path");

        Map<String, Object> result = session.execute(
                List.of("printf", "ok"), "work", 4000);
        check(((Number) result.get("exitCode")).intValue() == 0, "exit code");
        check(result.get("stdout").equals("ok\n"), "stdout");
        check(fake.operationKey().equals("key-fixed"), "operation key");
        Map<String, Object> operationBody = Json.object(fake.operationBody());
        check(operationBody.get("kind").equals("command"), "operation kind");
        check(operationBody.get("dir").equals("work"), "operation dir");

        Map<String, Object> closed = session.close();
        check(closed.get("state").equals("closed"), "close state");
        check(fake.hasCall("/sandboxes/sbx-1/close"), "close request");

        Fake detachFake = new Fake();
        Kelivela.Config detach = new Kelivela.Config(
                "http://127.0.0.1:8080",
                "token",
                "node",
                "22",
                60,
                List.of("files.read"),
                "deny",
                "none",
                "detach",
                detachFake,
                null);
        Kelivela.Session detached = Kelivela.open(detach, "k");
        int before = detachFake.calls.size();
        Map<String, Object> snapshot = detached.close();
        check(snapshot.get("id").equals("sbx-1"), "detach snapshot");
        check(detachFake.calls.size() == before, "detach has no close");

        expect("KELIVELA_INVALID_CONFIG", () -> Kelivela.open(
                new Kelivela.Config("http://192.0.2.1", "t", "a", "b"),
                "k"));
        expect("KELIVELA_INVALID_CONFIG", () -> Kelivela.open(
                new Kelivela.Config("https://kelivela.test", "", "a", "b"),
                "k"));
        expect("KELIVELA_INVALID_CONFIG", () -> Kelivela.open(
                new Kelivela.Config(
                        "https://kelivela.test", "t", "a", "b", 0,
                        List.of("files.read"), "deny", "none", "destroy",
                        fake, null),
                "k"));
        expect("KELIVELA_INVALID_CONFIG", () -> Kelivela.open(
                new Kelivela.Config(
                        "https://kelivela.test", "t", "a", "b", 60,
                        List.of(), "deny", "none", "destroy", fake, null),
                "k"));
        expect("KELIVELA_INVALID_CONFIG", () -> Kelivela.open(
                new Kelivela.Config(
                        "https://kelivela.test", "t", "a", "b", 60,
                        List.of("files.read"), "deny", "none", "keep",
                        fake, null),
                "k"));
        expect("KELIVELA_INVALID_ARGUMENT",
                () -> Kelivela.open(config, " "));

        Kelivela.Config attachConfig = new Kelivela.Config(
                "https://kelivela.test", "t", "a", "b", 60,
                List.of("files.read"), "deny", "none", "detach", fake, null);
        Kelivela.Session attached = Kelivela.attach(attachConfig, "sbx-9");
        check(attached.id().equals("sbx-9"), "attach id");
        check(fake.lastPath().equals("/sandboxes/sbx-9/attach"), "attach path");

        Fake failing = new Fake() {
            @Override
            public Kelivela.Response send(Kelivela.Request request) {
                return new Kelivela.Response(
                        404,
                        "{\"error\":{\"code\":\"NOT_FOUND\","
                                + "\"message\":\"gone\"}}");
            }
        };
        Kelivela.Session missing = new Kelivela.Session(
                new Kelivela.Config(
                        "https://kelivela.test", "t", "a", "b", 60,
                        List.of("files.read"), "deny", "none", "destroy",
                        failing, null),
                "sbx-1",
                Map.of("id", "sbx-1", "state", "ready"));
        expect("KELIVELA_NOT_FOUND", () -> missing.read("x"));

        System.out.println("kelivela adapter ok");
    }

    private static void expect(String code, Runnable action) {
        try {
            action.run();
            throw new AssertionError("expected " + code);
        } catch (PraxoException error) {
            check(error.code.equals(code), "error code " + error.code);
        }
    }

    private static void check(boolean value, String label) {
        if (!value) {
            throw new AssertionError(label);
        }
    }

    private static class Fake implements Kelivela.Transport {
        final List<Kelivela.Request> calls = new ArrayList<>();
        boolean closed;
        String operationState = "succeeded";
        private Kelivela.Request last;

        @Override
        public Kelivela.Response send(Kelivela.Request request) {
            calls.add(request);
            last = request;
            String path = request.url()
                    .substring(request.url().indexOf("/sandbox/v1") + 11);
            if (request.method().equals("POST") && path.equals("/sandboxes")) {
                return json(201, sandbox("creating"));
            }
            if (request.method().equals("GET")
                    && path.equals("/sandboxes/sbx-1")) {
                return json(200, sandbox(closed ? "closed" : "ready"));
            }
            if (request.method().equals("GET")
                    && path.startsWith("/sandboxes/sbx-1/files?path=")) {
                Map<String, Object> body = new LinkedHashMap<>();
                body.put("path", "a.txt");
                body.put("contentBase64", Base64.getEncoder().encodeToString(
                        "hello".getBytes(StandardCharsets.UTF_8)));
                return json(200, body);
            }
            if (request.method().equals("PUT")
                    && path.startsWith("/sandboxes/sbx-1/files?path=")) {
                Map<String, Object> body = new LinkedHashMap<>();
                body.put("path", "dir/a.txt");
                body.put("size", 6);
                return json(200, body);
            }
            if (request.method().equals("GET")
                    && path.startsWith("/sandboxes/sbx-1/entries?path=")) {
                Map<String, Object> body = new LinkedHashMap<>();
                body.put("entries", List.of(
                        Map.of("path", "dir/a.txt", "name", "a.txt"),
                        Map.of("path", "dir/b.txt", "name", "b.txt")));
                return json(200, body);
            }
            if (request.method().equals("DELETE")) {
                return new Kelivela.Response(204, "");
            }
            if (request.method().equals("POST")
                    && path.equals("/sandboxes/sbx-1/operations")) {
                return json(202, Map.of("id", "op-1", "state", "queued"));
            }
            if (request.method().equals("GET")
                    && path.equals("/operations/op-1")) {
                Map<String, Object> body = new LinkedHashMap<>();
                body.put("id", "op-1");
                body.put("state", operationState);
                body.put("exitCode", 0);
                body.put("stdout", "ok\n");
                body.put("stderr", "");
                return json(200, body);
            }
            if (request.method().equals("POST")
                    && path.equals("/sandboxes/sbx-1/close")) {
                closed = true;
                return json(200, sandbox("closed"));
            }
            if (request.method().equals("POST")
                    && path.equals("/sandboxes/sbx-9/attach")) {
                return json(200, Map.of("id", "sbx-9", "state", "ready"));
            }
            return new Kelivela.Response(404, "{\"error\":{\"code\":\"NOT_FOUND\"}}");
        }

        String lastPath() {
            String path = last.url()
                    .substring(last.url().indexOf("/sandbox/v1") + 11);
            if (last.method().equals("DELETE")) {
                return path;
            }
            return path;
        }

        String lastBody() {
            return last.body() == null ? "" : last.body();
        }

        String operationBody() {
            for (Kelivela.Request request : calls) {
                if (request.url().endsWith("/operations")
                        && request.body() != null
                        && request.body().contains("\"kind\"")) {
                    return request.body();
                }
            }
            return "";
        }

        boolean hasCall(String suffix) {
            for (Kelivela.Request request : calls) {
                if (request.url().endsWith(suffix)) {
                    return true;
                }
            }
            return false;
        }

        Map<String, String> lastHeaders() {
            return last.headers();
        }

        String operationKey() {
            for (Kelivela.Request request : calls) {
                if (request.url().endsWith("/operations")
                        && request.headers().containsKey("Idempotency-Key")) {
                    return request.headers().get("Idempotency-Key");
                }
            }
            return "";
        }

        private static Map<String, Object> sandbox(String state) {
            Map<String, Object> body = new LinkedHashMap<>();
            body.put("id", "sbx-1");
            body.put("state", state);
            body.put("revision", 1);
            return body;
        }

        private static Kelivela.Response json(
                int status,
                Map<String, Object> body) {
            return new Kelivela.Response(status, Json.stringify(body));
        }
    }
}
