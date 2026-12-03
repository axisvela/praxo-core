package kelivela;

import com.axisvela.praxo.adapters.Kelivela;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class App {
    private App() {
    }

    public static void main(String[] args) {
        Map<String, String> files = new LinkedHashMap<>();
        boolean[] closed = { false };
        Kelivela.Transport transport = request -> {
            String path = request.url()
                    .substring(request.url().indexOf("/sandbox/v1") + 11);
            if (request.method().equals("POST") && path.equals("/sandboxes")) {
                return json(201, sandbox("creating"));
            }
            if (request.method().equals("GET")
                    && path.equals("/sandboxes/sbx-demo")) {
                return json(200, sandbox(closed[0] ? "closed" : "ready"));
            }
            if (request.method().equals("PUT")
                    && path.startsWith("/sandboxes/sbx-demo/files?path=")) {
                String name = path.substring(path.indexOf("?path=") + 6);
                Map<String, Object> body = Json.object(request.body());
                files.put(name, (String) body.get("contentBase64"));
                return json(200, Map.of("path", name));
            }
            if (request.method().equals("GET")
                    && path.startsWith("/sandboxes/sbx-demo/files?path=")) {
                String name = path.substring(path.indexOf("?path=") + 6);
                return json(200, Map.of(
                        "path", name,
                        "contentBase64", files.getOrDefault(name, "")));
            }
            if (request.method().equals("POST")
                    && path.equals("/sandboxes/sbx-demo/operations")) {
                return json(202, Map.of("id", "op-demo", "state", "queued"));
            }
            if (request.method().equals("GET")
                    && path.equals("/operations/op-demo")) {
                Map<String, Object> body = new LinkedHashMap<>();
                body.put("id", "op-demo");
                body.put("state", "succeeded");
                body.put("exitCode", 0);
                body.put("stdout", "ok\n");
                body.put("stderr", "");
                return json(200, body);
            }
            if (request.method().equals("DELETE")) {
                return new Kelivela.Response(204, "");
            }
            if (request.method().equals("POST")
                    && path.equals("/sandboxes/sbx-demo/close")) {
                closed[0] = true;
                return json(200, sandbox("closed"));
            }
            return new Kelivela.Response(404, "{\"error\":{\"code\":\"NOT_FOUND\"}}");
        };

        Kelivela.Config config = new Kelivela.Config(
                "http://127.0.0.1:8080",
                "demo-token",
                "python",
                "3.12",
                60,
                List.of("files.read", "files.write", "commands.execute"),
                "deny",
                "none",
                "destroy",
                transport,
                () -> "demo-key");
        Kelivela.Session session = Kelivela.open(config, "open-demo");
        session.write("notes.txt", "hello from KELIVELA");
        String content = session.read("notes.txt");
        check(content.equals("hello from KELIVELA"), "file round trip");
        Map<String, Object> operation = session.execute(
                List.of("sh", "-c", "printf ok"), "", 3000);
        check("ok\n".equals(operation.get("stdout")), "command output");
        check(session.tools().size() == 5, "tool surface");
        session.close();
        System.out.println("kelivela example: ok");
    }

    private static Map<String, Object> sandbox(String state) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("id", "sbx-demo");
        body.put("state", state);
        return body;
    }

    private static Kelivela.Response json(
            int status,
            Map<String, Object> body) {
        return new Kelivela.Response(status, Json.stringify(body));
    }

    private static void check(boolean value, String label) {
        if (!value) {
            throw new IllegalStateException(label);
        }
    }
}
