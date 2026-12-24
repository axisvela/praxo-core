import com.axisvela.praxo.ErrorClassifier;
import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.Result;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.hitl.InterruptAction;
import com.axisvela.praxo.hitl.InterruptDecision;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.MiddlewareToolCall;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Action;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

public final class GovernanceArtifactConsumer {
    private static final class ScriptModel implements Model {
        private final List<Map<String, Object>> steps;
        private final List<Object> rawSteps;

        ScriptModel(List<Object> steps) {
            this.rawSteps = new ArrayList<>(steps);
            this.steps = new ArrayList<>();
        }

        @Override
        public Response generate(Request request) {
            if (steps.isEmpty()) {
                for (Object item : rawSteps) steps.add(Json.asObject(item));
                rawSteps.clear();
            }
            Map<String, Object> step = steps.remove(0);
            List<ToolCall> calls = new ArrayList<>();
            if (step.get("toolCalls") != null) {
                for (Object item : Json.asArray(step.get("toolCalls"))) {
                    Map<String, Object> c = Json.asObject(item);
                    Map<String, Object> args = c.get("arguments") == null ? Map.of() : Json.asObject(c.get("arguments"));
                    calls.add(new ToolCall((String) c.get("id"), (String) c.get("name"), args));
                }
            }
            return Response.of(Message.assistant((String) step.getOrDefault("content", ""), calls));
        }
    }

    private static final class Policy implements com.axisvela.praxo.policy.Hook {
        private final Map<String, Object> spec;
        private final String errorTool;
        private final List<String> tools = new ArrayList<>();

        Policy(Map<String, Object> spec, String errorTool) {
            this.spec = spec;
            this.errorTool = errorTool;
        }

        @Override
        public Decision authorize(Action action) {
            if (action.kind().equals("model.generate")) return Decision.allow("ok");
            tools.add(action.toolName());
            if (errorTool != null && errorTool.equals(action.toolName())) throw new PraxoException("POLICY_ERROR", "policy backend unavailable");
            for (Object d : (spec.get("denyTools") == null ? List.of() : Json.asArray(spec.get("denyTools")))) if (Objects.equals(d, action.toolName())) return Decision.deny("denied");
            List<Object> values = spec.get("allowValues") == null ? List.of() : Json.asArray(spec.get("allowValues"));
            if (spec.get("allowNestedPath") != null) {
                Object cur = action.arguments();
                for (String part : spec.get("allowNestedPath").toString().split("\\.")) {
                    cur = cur instanceof Map<?, ?> ? ((Map<?, ?>) cur).get(part) : null;
                }
                return values.contains(cur) ? Decision.allow("ok") : Decision.deny("nested denied");
            }
            if (spec.get("allowArgument") != null) {
                Object v = action.arguments() == null ? null : action.arguments().get(spec.get("allowArgument").toString());
                return values.contains(v) ? Decision.allow("ok") : Decision.deny("value denied");
            }
            return Decision.allow("ok");
        }
    }

    private static void deepMerge(Map<String, Object> target, Map<String, Object> patch) {
        for (Map.Entry<String, Object> entry : patch.entrySet()) {
            Object prev = target.get(entry.getKey());
            if (entry.getValue() instanceof Map<?, ?> && prev instanceof Map<?, ?>) {
                @SuppressWarnings("unchecked")
                Map<String, Object> a = (Map<String, Object>) prev;
                @SuppressWarnings("unchecked")
                Map<String, Object> b = (Map<String, Object>) entry.getValue();
                deepMerge(a, b);
            } else {
                target.put(entry.getKey(), entry.getValue());
            }
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static void runVector(Map<String, Object> vector) throws Exception {
        List<Map<String, Object>> called = new ArrayList<>();
        List<String> names = new ArrayList<>();
        Registry registry = new Registry();
        for (Object item : Json.asArray(vector.get("tools"))) {
            String name = (String) item;
            registry.register(new Tool() {
                public String name() { return name; }
                public String description() { return name; }
                public Object invoke(Map<String, Object> args) {
                    called.add(Json.asObject(Json.parse(Json.stringify(args))));
                    names.add(name);
                    return args;
                }
            });
        }
        Policy policy = new Policy(Json.asObject(vector.getOrDefault("policy", Map.of())), (String) vector.get("policyErrorOnTool"));
        AgentOptions options = AgentOptions.legacy(new ScriptModel(Json.asArray(vector.get("script"))));
        options.tools = registry;
        options.policy = policy;
        options.maxSteps = vector.get("maxSteps") instanceof Number n ? n.intValue() : 8;

        Map<String, Object> patch = vector.get("beforeToolPatch") == null ? null : Json.asObject(vector.get("beforeToolPatch"));
        Map<String, Object> deepPatch = vector.get("beforeToolDeepPatch") == null ? null : Json.asObject(vector.get("beforeToolDeepPatch"));
        String rename = (String) vector.get("beforeToolRename");
        if (patch != null || deepPatch != null || rename != null) {
            options.middleware.add(new Middleware() {
                public void beforeTool(MiddlewareToolCall call) {
                    Map<String, Object> args = new HashMap<>(call.call.arguments());
                    if (patch != null) args.putAll(patch);
                    if (deepPatch != null) deepMerge(args, deepPatch);
                    call.call = new ToolCall(call.call.id(), rename != null ? rename : call.call.name(), args);
                }
            });
        }
        if (vector.get("interrupt") != null) {
            String kind = vector.get("interrupt").toString();
            String target = vector.get("interruptTool") != null ? vector.get("interruptTool").toString() : vector.get("tools") instanceof List<?> l ? l.get(0).toString() : "write";
            options.interruptOn.add(target);
            Map<String, Object> editArgs = vector.get("interruptArguments") == null ? Map.of() : Json.asObject(vector.get("interruptArguments"));
            options.onInterruptDecision = item -> {
                switch (kind) {
                    case "approve": return new InterruptDecision(InterruptAction.APPROVE, null, "", "");
                    case "edit": return new InterruptDecision(InterruptAction.EDIT, editArgs, "", "");
                    default: return new InterruptDecision(InterruptAction.REJECT, null, "", "candidate reject");
                }
            };
        }
        Result result = null;
        Throwable error = null;
        try {
            result = new Agent(options).run(new Session("s1"), "go");
        } catch (Throwable t) {
            error = t;
        }
        Map<String, Object> expect = Json.asObject(vector.get("expect"));
        List<Map<String, Object>> outcomes = new ArrayList<>();
        if (expect.get("acceptedOutcomes") != null) {
            for (Object o : Json.asArray(expect.get("acceptedOutcomes"))) outcomes.add(Json.asObject(o));
        } else {
            outcomes.add(expect);
        }
        boolean matched = false;
        for (Map<String, Object> o : outcomes) {
            boolean wantError = Boolean.TRUE.equals(o.get("error"));
            if (wantError && error == null) continue;
            if (!wantError && error != null) continue;
            if (o.get("errorCode") != null && error != null) {
                String actual = error instanceof PraxoException pe ? pe.code : ErrorClassifier.classify(error, "policy.authorize").code();
                if (!o.get("errorCode").equals(actual)) continue;
            }
            if (o.get("output") != null && (result == null || !o.get("output").equals(result.output))) continue;
            int wantCalls = o.get("toolInvocations") instanceof Number n ? n.intValue() : 0;
            if (called.size() != wantCalls) continue;
            if (o.get("invokedArguments") != null && !Json.stringify(called).equals(Json.stringify(o.get("invokedArguments")))) continue;
            matched = true;
            break;
        }
        String id = vector.get("id").toString();
        check(matched, "vector failed: " + id + " error=" + error + " called=" + called);
        if (expect.get("acceptedOutcomes") == null) {
            if (expect.get("invokedToolNames") != null) check(names.equals(Json.asArray(expect.get("invokedToolNames"))), id + ": names");
            if (expect.containsKey("lastAuthorizedToolName")) {
                String last = policy.tools.isEmpty() ? null : policy.tools.get(policy.tools.size() - 1);
                check(Objects.equals(last, expect.get("lastAuthorizedToolName")), id + ": lastTool");
            }
        }
    }

    public static void main(String[] args) throws Exception {
        Path jar = Path.of(args[0]).toRealPath();
        Path fixturePath = Path.of(args[1]).toRealPath();
        Path codeSource = Path.of(Agent.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toRealPath();
        check(codeSource.equals(jar), "Agent loaded from unexpected code source: " + codeSource + " != " + jar);
        Map<String, Object> fixture = Json.asObject(Json.parse(Files.readString(fixturePath)));
        int count = 0;
        for (Object item : Json.asArray(fixture.get("vectors"))) {
            Map<String, Object> vector = Json.asObject(item);
            if ("common".equals(vector.get("scope"))) {
                runVector(vector);
                count++;
            }
        }
        check(count == 11, "common count " + count);
        System.out.println("java-governance-artifact-ok");
    }
}
