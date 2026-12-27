package com.axisvela.praxo.contract04tests;

import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.portableconfig.Contract04;
import com.axisvela.praxo.portableconfig.Contract04Node;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import static com.axisvela.praxo.contract04tests.Fixtures.*;

final class DelegationVectors {
    private static final class PolicyError extends Exception {}
    private DelegationVectors() {}

    static Hook policy(Object denied, boolean error) {
        List<?> deniedTools = denied instanceof List<?> list ? list : List.of();
        return action -> {
            if (error) throw new PolicyError();
            return action.toolName() != null && deniedTools.contains(action.toolName()) ? Decision.deny("fixture") : Decision.allow("");
        };
    }

    static void run(Path spec) throws Exception {
        Map<String, Object> fixture = read(spec.resolve("contract-0.4.0/delegation.json"));
        check(list(fixture.get("cases")).size() == 17, "delegation trace count");
        for (Object raw : list(fixture.get("cases"))) {
            Map<String, Object> vector = map(raw), cfg = new LinkedHashMap<>(map(fixture.get("root")));
            Map<String, Object> limits = new LinkedHashMap<>(map(cfg.get("limits")));
            if (vector.get("root") instanceof Map<?, ?>) {
                Map<String, Object> overrides = map(vector.get("root"));
                cfg.putAll(overrides);
                if (overrides.get("limits") instanceof Map<?, ?>) limits.putAll(map(overrides.get("limits")));
            }
            limits.put("maxDepth", cfg.get("maxDepth"));
            AtomicInteger effects = new AtomicInteger();
            List<Tool> tools = new ArrayList<>();
            for (Object name : list(cfg.get("tools"))) tools.add(new Tool() {
                public String name() { return (String) name; }
                public String description() { return name(); }
                public Object invoke(Map<String, Object> args) { effects.incrementAndGet(); return "ok"; }
            });
            Contract04Node root = Contract04Node.newRoot(request -> Response.of(Message.of(Message.ASSISTANT, "done")), tools,
                    list(cfg.get("delegable")).stream().map(String.class::cast).toList(),
                    list(cfg.get("ceiling")).stream().map(String.class::cast).toList(),
                    policy(cfg.get("deniedTools"), Boolean.TRUE.equals(cfg.get("policyError"))), Contract04.parseLimits(encode(limits)));
            Map<String, Contract04Node> nodes = new LinkedHashMap<>(); nodes.put("root", root);
            Map<String, Contract04.Reservation> reservations = new LinkedHashMap<>();
            for (Object rawStep : list(vector.get("steps"))) {
                Map<String, Object> step = map(rawStep);
                String actual;
                try {
                    Contract04Node node = nodes.get(step.get("id"));
                    switch ((String) step.get("op")) {
                        case "launch" -> {
                            Map<String, Object> input = new LinkedHashMap<>(Map.of("prompt", "run", "tools", step.get("tools")));
                            for (String key : List.of("depth", "limits", "allowNoPolicy")) if (step.containsKey(key)) input.put(key, step.get(key));
                            Contract04.Launch launch = Contract04.parseLaunch(encode(input));
                            Contract04Node parent = nodes.get(step.get("parent"));
                            if (parent == null) throw new Contract04.DelegationError("parent-denied");
                            nodes.put((String) step.get("id"), parent.child(launch.tools(), policy(step.get("deniedTools"), false)));
                            actual = "admitted";
                        }
                        case "cancel" -> { node.cancel(); actual = "cancelled"; }
                        case "reserve" -> {
                            reservations.put((String) step.get("reservation"), node.reserve((String) step.get("unit"), (String) step.get("tool")));
                            actual = "reserved";
                        }
                        case "dispatch" -> { reservations.get(step.get("reservation")).dispatch(); actual = "dispatched"; }
                        case "release" -> { reservations.get(step.get("reservation")).release(); actual = "released"; }
                        case "call" -> { node.reserve((String) step.get("unit"), (String) step.get("tool")).dispatch(); actual = "dispatched"; }
                        default -> throw new AssertionError(step);
                    }
                } catch (Contract04.DelegationError error) { actual = error.reason(); }
                catch (PolicyError error) { actual = "policy-error"; }
                check(actual.equals(step.get("expect")), vector.get("id") + " " + step + " actual " + actual);
            }
            Map<String, Object> expected = map(vector.get("expect"));
            check(effects.get() == ((Number) expected.get("effects")).intValue(), "trace effects " + vector);
            check(Json.stringify(root.usage()).contains("modelCalls"), "usage");
            Map<String, Object> consumed = map(expected.get("consumed"));
            for (String unit : root.usage().keySet()) check(root.usage().get(unit) == ((Number) consumed.get(unit)).intValue(), "trace budget " + vector);
            root.cancel();
        }
        System.out.println("contract04 delegation: 17 native traces passed");
    }
}
