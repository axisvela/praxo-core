package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.agent.CancellationToken;
import com.axisvela.praxo.portableconfig.Contract04;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

final class ResourceTests {
    private ResourceTests() {}
    static Map<String, Object> definitionWithMCP() {
        Map<String, Object> doc = definition();
        doc.put("mcpServers", List.of(
                Map.of("id", "first.v1", "binding", "mcp.first.v1", "transport", "host-bound", "capabilities", List.of("tools.call")),
                Map.of("id", "second.v1", "binding", "mcp.second.v1", "transport", "host-bound", "capabilities", List.of("tools.call"))));
        return doc;
    }
    static class OwnedBindings extends Bindings {
        final List<String> log;
        OwnedBindings(List<String> log) { this.log = log; tools.put("read", new CountTool("read")); }
        public Contract04.MCPPlan planMCPServer(String id, String binding) throws Exception {
            return new Contract04.MCPPlan(new Contract04.MCPServerBinding(id, binding, Set.of("tools.call"), null),
                    cancellation -> { log.add("open:" + id); return () -> log.add("close:" + id); });
        }
    }

    static void run() throws Exception {
        List<String> log = new CopyOnWriteArrayList<>();
        OwnedBindings valid = new OwnedBindings(log);
        var result = Contract04.load(encode(definitionWithMCP()), Contract04.LoadOptions.defaults(valid));
        check(result.report().release().isEmpty() && result.report().release().isEmpty(), "owned release");
        check(log.equals(List.of("open:first.v1", "open:second.v1", "close:second.v1", "close:first.v1")), "reverse idempotent release");
        log.clear();
        OwnedBindings mismatch = new OwnedBindings(log) {
            public Contract04.MCPPlan planMCPServer(String id, String binding) throws Exception {
                if ("second.v1".equals(id)) return new Contract04.MCPPlan(
                        new Contract04.MCPServerBinding("wrong.v1", binding, Set.of("tools.call"), null), null);
                return super.planMCPServer(id, binding);
            }
        };
        try { Contract04.load(encode(definitionWithMCP()), Contract04.LoadOptions.defaults(mismatch)); throw new AssertionError("present mismatch"); }
        catch (Contract04.ConfigurationError error) {
            check(mismatch.factories.get() == 0 && log.isEmpty(), "MCP preflight effects");
        }
        Bindings borrowed = full(definitionWithMCP());
        borrowed.servers.replaceAll((key, value) -> new Contract04.MCPServerBinding(
                value.id(), value.binding(), value.capabilities(), (Contract04.MCPTransport) () -> { throw new AssertionError("borrowed close"); }));
        check(Contract04.load(encode(definitionWithMCP()), Contract04.LoadOptions.defaults(borrowed)).report().release().isEmpty(), "borrowed release");
        lateAndCancelled();
        extensionFailure();
        System.out.println("contract04 resources: preflight, owned/borrowed, late/cancel and extension cleanup passed");
    }

    private static void lateAndCancelled() throws Exception {
        CountDownLatch opened = new CountDownLatch(1), finish = new CountDownLatch(1), closed = new CountDownLatch(1);
        OwnedBindings bindings = new OwnedBindings(new CopyOnWriteArrayList<>()) {
            public Contract04.MCPPlan planMCPServer(String id, String binding) {
                return new Contract04.MCPPlan(new Contract04.MCPServerBinding(id, binding, Set.of("tools.call"), null), cancellation -> {
                    opened.countDown(); finish.await(); return closed::countDown;
                });
            }
        };
        try {
            Contract04.load(encode(definitionWithMCP()), new Contract04.LoadOptions(bindings, false, null, 30, 20, new CancellationToken()));
            throw new AssertionError("open timeout accepted");
        } catch (Contract04.ConfigurationError error) {
            check(opened.getCount() == 0, "opener never started");
            check(error.diagnostics().stream().anyMatch(d -> d.code().equals("CONFIG_CLEANUP_INCOMPLETE")), "late cleanup diagnosis");
        } finally { finish.countDown(); }
        check(closed.await(5, TimeUnit.SECONDS), "late transport leaked");
        CancellationToken token = new CancellationToken(); token.cancel();
        AtomicInteger effects = new AtomicInteger();
        Bindings cancelled = new Bindings() {
            public com.axisvela.praxo.model.Model model(String a, String n) { effects.incrementAndGet(); return super.model(a, n); }
        };
        try { Contract04.load(encode(definition()), new Contract04.LoadOptions(cancelled, false, null, 100, 100, token)); throw new AssertionError("cancel accepted"); }
        catch (Contract04.ConfigurationError expected) { check(effects.get() == 0, "cancel preparation effects"); }
    }

    private static void extensionFailure() {
        for (String mode : List.of("verify", "activate", "success", "cleanup")) {
            List<String> log = new CopyOnWriteArrayList<>();
            OwnedBindings bindings = new OwnedBindings(log);
            bindings.installer = new Contract04.ExtensionInstaller() {
                public Contract04.ExtensionPlan plan(String id, Map<String, Object> config) {
                    return new Contract04.ExtensionPlan(id, "", "", List.of());
                }
                public boolean verify(Contract04.ExtensionPlan plan) { return !"verify".equals(mode) || !plan.id().equals("example.second.v1"); }
                public Object install(Contract04.ExtensionPlan plan) { log.add("install:" + plan.id()); return plan.id(); }
                public void activate(Object value) {
                    if (("activate".equals(mode) || "cleanup".equals(mode)) && "example.second.v1".equals(value)) throw new IllegalStateException("secret");
                }
                public void cleanup(Object value) {
                    log.add("cleanup:" + value);
                    if ("cleanup".equals(mode)) throw new IllegalStateException("secret");
                }
            };
            Map<String, Object> doc = definitionWithMCP();
            doc.put("extensions", List.of(Map.of("id", "example.first.v1"), Map.of("id", "example.second.v1")));
            try {
                var loaded = Contract04.load(encode(doc), Contract04.LoadOptions.defaults(bindings));
                check(mode.equals("success"), "extension failure accepted");
                check(loaded.report().release().isEmpty(), "extension release");
            } catch (Contract04.ConfigurationError error) {
                check(!mode.equals("success") && error.diagnostics().get(0).code().equals("CONFIG_EXTENSION_UNRESOLVED"), "lost primary");
                check(!error.getMessage().contains("secret"), "secret exposed");
                if (mode.equals("cleanup")) check(error.diagnostics().stream().anyMatch(d -> d.code().equals("CONFIG_CLEANUP_FAILED")), "missing cleanup failure");
            }
            if ("verify".equals(mode)) check(log.isEmpty() && bindings.factories.get() == 0, "preflight installation effects");
            else check(log.subList(log.size() - 4, log.size()).equals(List.of(
                    "cleanup:example.second.v1", "cleanup:example.first.v1", "close:second.v1", "close:first.v1")), "extension reverse release");
        }
    }
}
