package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.adapters.McpClient;
import com.axisvela.praxo.adapters.McpServerConfig;
import com.axisvela.praxo.adapters.McpStreamableHttpTransport;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

final class MCPTests {
    private MCPTests() {}
    static void run(Path spec) throws Exception {
        String python = System.getenv().getOrDefault("PYTHON", System.getProperty("os.name").startsWith("Windows") ? "python" : "python3");
        Path fixtures = spec.resolve("portable-config/fixtures").toAbsolutePath().normalize();
        for (String transport : List.of("stdio", "http")) for (boolean allowed : List.of(true, false)) {
            Path temp = Files.createTempDirectory("praxo-contract04-mcp-"), log = temp.resolve("requests.jsonl");
            Process http = null;
            Contract04.LoadResult loaded = null;
            try {
                String endpoint = "";
                if (transport.equals("http")) {
                    ProcessBuilder builder = new ProcessBuilder(python, fixtures.resolve("fake_mcp_http_server.py").toString(), "--exit-on-delete");
                    builder.environment().put("PRAXO_FAKE_MCP_LOG", log.toString());
                    builder.redirectError(ProcessBuilder.Redirect.DISCARD);
                    Process launched = builder.start(); http = launched;
                    endpoint = CompletableFuture.supplyAsync(() -> {
                        try {
                            String line = new BufferedReader(new InputStreamReader(launched.getInputStream(), StandardCharsets.UTF_8)).readLine();
                            return (String) map(Json.parse(line)).get("url");
                        } catch (Exception error) { throw new IllegalStateException(error); }
                    }).get(5, TimeUnit.SECONDS);
                }
                String url = endpoint;
                AtomicReference<McpClient> client = new AtomicReference<>();
                AtomicInteger effects = new AtomicInteger(), closes = new AtomicInteger();
                Bindings bindings = new Bindings() {
                    public Contract04.MCPPlan planMCPServer(String id, String binding) {
                        return new Contract04.MCPPlan(new Contract04.MCPServerBinding(id, binding, Set.of("tools.list", "tools.call"), null),
                                cancellation -> {
                                    McpClient remote = transport.equals("http")
                                            ? McpClient.connect(new McpStreamableHttpTransport(url))
                                            : McpClient.connect(new McpServerConfig(
                                                    List.of(python, fixtures.resolve("fake_mcp_server.py").toString(), "--mode", "contract"),
                                                    Map.of("PRAXO_FAKE_MCP_LOG", log.toString()), null), Duration.ofSeconds(5));
                                    client.set(remote);
                                    try { check(remote.listTools().size() == 4, "MCP tool descriptors"); }
                                    catch (Exception | Error error) { throw new Contract04.PartialResourceError((Contract04.MCPTransport) remote::close); }
                                    return () -> { closes.incrementAndGet(); remote.close(); };
                                });
                    }
                };
                bindings.model = request -> request.messages().stream().anyMatch(m -> Message.TOOL.equals(m.role()))
                        ? Response.of(Message.of(Message.ASSISTANT, "done"))
                        : Response.of(Message.assistant("", List.of(new ToolCall("mcp-1", "read", Map.of("text", "é😀")))));
                bindings.policy = action -> !action.kind().equals("tool.invoke") || allowed ? Decision.allow("") : Decision.deny("fixture");
                bindings.tools.put("read", new Tool() {
                    public String name() { return "read"; }
                    public String description() { return "remote echo"; }
                    public Object invoke(Map<String, Object> args) throws Exception {
                        effects.incrementAndGet();
                        check("é😀".equals(client.get().callTool("echo", args)), "MCP unicode");
                        return "echoed";
                    }
                });
                Map<String, Object> doc = definition();
                doc.put("mcpServers", List.of(Map.of("id", "read.v1", "binding", "mcp.read.v1", "transport", "host-bound",
                        "capabilities", List.of("tools.list", "tools.call"))));
                loaded = Contract04.load(encode(doc), Contract04.LoadOptions.defaults(bindings));
                try {
                    check("done".equals(loaded.agent().run(new Session("mcp"), "run").output), "MCP Agent output");
                    check(allowed, "denied tool executed");
                } catch (PraxoException error) { check(!allowed && error.code.equals("AGENT_POLICY_DENIED"), "MCP denial reason"); }
                check(effects.get() == (allowed ? 1 : 0), "MCP tool effects");
                check(loaded.report().release().isEmpty() && loaded.report().release().isEmpty() && closes.get() == 1, "MCP owned cleanup");
                List<Map<String, Object>> messages = Files.readAllLines(log).stream().map(line -> map(Json.parse(line))).toList();
                check(messages.stream().anyMatch(m -> "initialize".equals(m.get("method"))), "MCP handshake");
                check(messages.stream().anyMatch(m -> "tools/list".equals(m.get("method"))), "MCP list");
                check(messages.stream().filter(m -> "tools/call".equals(m.get("method"))).count() == (allowed ? 1 : 0), "MCP calls");
                if (transport.equals("http")) check(messages.stream().filter(m -> "DELETE".equals(m.get("method"))).count() == 1, "MCP DELETE");
            } finally {
                if (loaded != null) loaded.report().release();
                if (http != null && !http.waitFor(2, TimeUnit.SECONDS)) {
                    http.destroyForcibly(); check(http.waitFor(5, TimeUnit.SECONDS), "HTTP fixture did not terminate");
                }
                Files.deleteIfExists(log); Files.deleteIfExists(temp);
            }
        }
        System.out.println("contract04 MCP: real stdio/HTTP handshake, Unicode allow/deny and owned cleanup passed");
    }
}
