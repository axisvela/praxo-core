package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.portableconfig.LegacyContractProbe;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

final class ConfigurationVectors {
    private ConfigurationVectors() {}

    static void run(Path spec) throws Exception {
        List<Object> cases = list(read(spec.resolve("contract-0.4.0/config-manifest.json")).get("cases"));
        check(cases.size() == 40, "config manifest count");
        for (Object value : cases) {
            Map<String, Object> item = map(value);
            byte[] raw = new String(Files.readAllBytes(spec.resolve("portable-config").resolve((String) item.get("file"))),
                    StandardCharsets.ISO_8859_1).replace("\"contractVersion\": \"0.3.0\"", "\"contractVersion\": \"0.4.0\"")
                    .getBytes(StandardCharsets.ISO_8859_1);
            Map<String, Object> doc;
            try { doc = map(Json.parse(new String(raw, StandardCharsets.UTF_8))); }
            catch (RuntimeException error) { doc = Map.of(); }
            Bindings bindings = full(doc);
            try {
                var options = new Contract04.LoadOptions(bindings, Boolean.TRUE.equals(item.get("hostAllowNoPolicy")), null,
                        5000, 1000, new com.axisvela.praxo.agent.CancellationToken());
                var result = Contract04.load(raw, options);
                try {
                    check(Boolean.TRUE.equals(item.get("valid")), "accepted invalid " + item);
                    check("done".equals(result.agent().run(new Session("manifest"), "run").output), "config run");
                } finally { check(result.report().release().isEmpty(), "config release"); }
            } catch (Contract04.ConfigurationError error) {
                check(!Boolean.TRUE.equals(item.get("valid")), "rejected valid " + item + error.diagnostics());
                Set<String> actual = error.diagnostics().stream().map(d -> d.stage() + "/" + d.code()).collect(Collectors.toSet());
                for (Object expected : list(item.get("expect"))) {
                    Map<String, Object> row = map(expected);
                    check(actual.contains(row.get("stage") + "/" + row.get("code")), "missing diagnostic " + item + actual);
                }
                check(bindings.factories.get() == 0, "invalid config reached model factory");
            }
        }
        Map<String, Object> fixture = read(spec.resolve("contract-0.4.0/configuration.json"));
        check(list(fixture.get("cases")).size() == 8, "configuration manifest count");
        Map<String, String> decisions = Map.of(
                "CONFIG_CONTRACT_UNSUPPORTED", "contract-denied", "CONFIG_CAPABILITY_UNSUPPORTED", "capability-denied",
                "CONFIG_BINDING_UNRESOLVED", "binding-denied", "CONFIG_SCHEMA_INVALID", "schema-denied");
        for (Object value : list(fixture.get("cases"))) {
            Map<String, Object> item = map(value), doc = map(Json.parse(Json.stringify(fixture.get("document"))));
            Map<String, Object> server = map(list(doc.get("mcpServers")).get(0));
            if (item.containsKey("required")) server.put("required", item.get("required"));
            if (item.containsKey("inlineCommand")) server.put("command", item.get("inlineCommand"));
            Bindings bindings = full(doc);
            if (item.get("hostCapabilities") instanceof List<?> caps) bindings.capabilities = Set.copyOf(caps.stream().map(String.class::cast).toList());
            Map<String, Object> original = map(fixture.get("binding"));
            String id = "mismatched".equals(item.get("bindings")) ? "wrong.v1" : (String) original.get("id");
            Set<String> caps = "missing-capability".equals(item.get("bindings")) ? Set.of("tools.list")
                    : Set.copyOf(list(original.get("capabilities")).stream().map(String.class::cast).toList());
            bindings.servers.clear();
            if (!"absent".equals(item.get("bindings"))) bindings.servers.put((String) original.get("binding"),
                    new Contract04.MCPServerBinding(id, (String) original.get("binding"), caps, null));
            Map<String, Object> actual;
            if ("0.3.0".equals(item.get("installedContract"))) {
                check(LegacyContractProbe.rejectCandidate(encode(doc)).contains("CONFIG_CONTRACT_UNSUPPORTED"), "legacy isolation");
                actual = Map.of("decision", "contract-denied", "skipped", List.of());
            } else {
                try {
                    var result = Contract04.load(encode(doc), Contract04.LoadOptions.defaults(bindings));
                    actual = Map.of("decision", "accepted", "skipped", result.report().skippedMcpServers());
                    check("done".equals(result.agent().run(new Session("configuration"), "run").output), "MCP-bound Agent run");
                    check(result.report().release().isEmpty(), "MCP-bound release");
                } catch (Contract04.ConfigurationError error) {
                    actual = Map.of("decision", decisions.get(error.diagnostics().get(0).code()), "skipped", List.of());
                    check(bindings.factories.get() == 0, "MCP rejection reached model factory");
                }
            }
            check(actual.equals(item.get("expect")), "configuration case " + item + " actual " + actual);
        }
        System.out.println("contract04 configuration: 40 config cases + 8 MCP scenarios passed");
    }
}
