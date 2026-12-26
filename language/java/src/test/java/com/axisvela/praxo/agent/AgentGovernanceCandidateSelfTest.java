package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.event.Event;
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
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

public final class AgentGovernanceCandidateSelfTest {
    private static final Set<String> SUPPORTED_SEAMS = Set.of();

    private static final Map<String, String> SEAM_REASON = Map.of(
            "on-tool-call",
            "java has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization");

    private AgentGovernanceCandidateSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        Path root = findRoot();
        Map<String, Object> fixture = Json.object(Files.readString(
                root.resolve("spec/testdata/governance-candidate.json")));
        Map<String, Object> seams = Json.asObject(fixture.getOrDefault("seams", Map.of()));
        List<Object> vectors = Json.asArray(fixture.get("vectors"));
        Set<String> required = new HashSet<>();
        for (Object node : vectors) {
            Object seam = Json.asObject(node).get("requiresSeam");
            if (seam != null) {
                required.add((String) seam);
            }
        }
        for (String seam : required) {
            check(seams.containsKey(seam), "undeclared seam " + seam);
            if (!SUPPORTED_SEAMS.contains(seam)) {
                check(SEAM_REASON.containsKey(seam), "no reason for seam " + seam);
            }
        }

        int passed = 0;
        for (Object node : vectors) {
            Map<String, Object> vector = Json.asObject(node);
            String seam = (String) vector.get("requiresSeam");
            if (seam != null && !SUPPORTED_SEAMS.contains(seam)) {
                continue;
            }
            runVector(vector);
            passed++;
        }
        Map<String, Object> proposal = Json.object(Files.readString(
                root.resolve("spec/contract-0.4.0/governance.json")));
        check("active".equals(proposal.get("status")), "active governance status");
        check("0.3.0".equals(proposal.get("baseSpecVersion")), "proposal base");
        check("0.4.0".equals(proposal.get("targetSpecVersion")), "proposal target");
        int proposalPassed = 0;
        for (Object node : Json.asArray(proposal.get("vectors"))) {
            Map<String, Object> vector = Json.asObject(node);
            if (!"common".equals(vector.get("scope"))) {
                continue;
            }
            check(vector.get("requiresSeam") == null, "common vector has seam");
            runVector(vector);
            proposalPassed++;
        }
        System.out.println("agent governance candidate ok ("
                + passed + ", skipped " + (vectors.size() - passed) + "); proposal common "
                + proposalPassed);
    }

    private static void deepMerge(Map<String, Object> target, Map<String, Object> patch) {
        for (Map.Entry<String, Object> entry : patch.entrySet()) {
            Object existing = target.get(entry.getKey());
            if (entry.getValue() instanceof Map<?, ?> && existing instanceof Map<?, ?>) {
                @SuppressWarnings("unchecked")
                Map<String, Object> nestedTarget = (Map<String, Object>) existing;
                @SuppressWarnings("unchecked")
                Map<String, Object> nestedPatch = (Map<String, Object>) entry.getValue();
                deepMerge(nestedTarget, nestedPatch);
            } else {
                target.put(entry.getKey(), entry.getValue());
            }
        }
    }

    private static Object nestedArgValue(Map<String, Object> args, String path) {
        Object current = args;
        for (String part : path.split("\\.")) {
            if (!(current instanceof Map<?, ?>)) {
                return new Object();
            }
            @SuppressWarnings("unchecked")
            Map<String, Object> mapping = (Map<String, Object>) current;
            if (!mapping.containsKey(part)) {
                return new Object();
            }
            current = mapping.get(part);
        }
        return current;
    }

    private static void runVector(Map<String, Object> vector) throws Exception {
        String id = (String) vector.get("id");
        List<Map<String, Object>> invocations = new ArrayList<>();
        List<String> invokedNames = new ArrayList<>();
        Registry registry = new Registry();
        for (Object item : Json.asArray(vector.get("tools"))) {
            String name = (String) item;
            registry.register(new Tool() {
                @Override
                public String name() {
                    return name;
                }

                @Override
                public String description() {
                    return name;
                }

                @Override
                public Object invoke(Map<String, Object> arguments) {
                    invocations.add(Json.asObject(Json.parse(Json.stringify(arguments))));
                    invokedNames.add(name);
                    return arguments;
                }
            });
        }

        List<Event> events = new ArrayList<>();
        AgentOptions options = AgentOptions.legacy(new ScriptModel(Json.asArray(vector.get("script"))));
        options.tools = registry;
        CandidatePolicy policy = new CandidatePolicy(
                Json.asObject(vector.getOrDefault("policy", Map.of())),
                (String) vector.get("policyErrorOnTool"));
        options.policy = policy;
        options.events = events::add;
        options.maxSteps = intValue(vector.get("maxSteps"), 8);

        Map<String, Object> patch = vector.get("beforeToolPatch") == null ? null : Json.asObject(vector.get("beforeToolPatch"));
        Map<String, Object> deepPatch = vector.get("beforeToolDeepPatch") == null ? null : Json.asObject(vector.get("beforeToolDeepPatch"));
        String rename = (String) vector.get("beforeToolRename");
        if (patch != null || deepPatch != null || rename != null) {
            options.middleware.add(new Middleware() {
                @Override
                public void beforeTool(MiddlewareToolCall call) {
                    Map<String, Object> arguments = new LinkedHashMap<>(call.call.arguments());
                    if (patch != null) {
                        arguments.putAll(patch);
                    }
                    if (deepPatch != null) {
                        deepMerge(arguments, deepPatch);
                    }
                    call.call = new ToolCall(call.call.id(), rename != null ? rename : call.call.name(), arguments);
                }
            });
        }

        String interrupt = (String) vector.get("interrupt");
        if (interrupt != null) {
            String toolName = (String) vector.getOrDefault(
                    "interruptTool", Json.asArray(vector.get("tools")).get(0));
            Map<String, Object> arguments = vector.get("interruptArguments") == null
                    ? null
                    : Json.asObject(vector.get("interruptArguments"));
            Map<String, Object> callbackPatch = vector.get("approvalCallbackPatch") == null
                    ? null
                    : Json.asObject(vector.get("approvalCallbackPatch"));
            options.interruptOn.add(toolName);
            options.onInterruptDecision = item -> {
                if (callbackPatch != null) {
                    item.call.arguments().putAll(callbackPatch);
                }
                return decisionFor(interrupt, arguments);
            };
        }

        Result result = null;
        Throwable error = null;
        try {
            result = new Agent(options).run(new Session("s1"), "go");
        } catch (Throwable failure) {
            error = failure;
        }

        Map<String, Object> expect = Json.asObject(vector.get("expect"));
        List<String> actualEvents = new ArrayList<>();
        for (Event event : events) {
            actualEvents.add(event.type());
        }
        if (expect.get("acceptedOutcomes") != null) {
            List<String> problems = new ArrayList<>();
            for (Object node : Json.asArray(expect.get("acceptedOutcomes"))) {
                Map<String, Object> outcome = Json.asObject(node);
                String problem = outcomeProblem(outcome, error, result, invocations, actualEvents);
                if (problem == null) {
                    return;
                }
                problems.add(outcome.get("name") + ": " + problem);
            }
            check(false, id + ": no accepted outcome matched: " + String.join("; ", problems));
        }
        String problem = outcomeProblem(expect, error, result, invocations, actualEvents);
        if (problem != null) {
            check(false, id + ": " + problem);
        }
        if (expect.get("invokedToolNames") != null) {
            check(invokedNames.equals(Json.asArray(expect.get("invokedToolNames"))), id + ": invoked tool names");
        }
        if (expect.containsKey("lastAuthorizedToolName")) {
            String lastTool = policy.authorizedTools.isEmpty() ? null : policy.authorizedTools.get(policy.authorizedTools.size() - 1);
            check(Objects.equals(lastTool, expect.get("lastAuthorizedToolName")), id + ": last authorized tool");
        }
    }

    @SuppressWarnings("unchecked")
    private static String outcomeProblem(
            Map<String, Object> outcome,
            Throwable error,
            Result result,
            List<Map<String, Object>> invocations,
            List<String> events) {
        boolean wantsError = Boolean.TRUE.equals(outcome.get("error"));
        if (wantsError) {
            if (error == null) {
                return "expected an error";
            }
            String contains = (String) outcome.get("errorContains");
            if (contains != null && !error.getMessage().contains(contains)) {
                return "error " + error.getMessage() + " lacks " + contains;
            }
            String code = (String) outcome.get("errorCode");
            if (code != null) {
                String actual = error instanceof PraxoException praxo
                        ? praxo.code
                        : com.axisvela.praxo.ErrorClassifier.classify(error, "run.execute").code();
                if (!code.equals(actual)) {
                    return "error code " + actual + " != " + code;
                }
            }
        } else if (error != null) {
            return "unexpected error " + error.getMessage();
        }
        String output = (String) outcome.get("output");
        if (output != null && (result == null || !output.equals(result.output))) {
            return "output";
        }
        int wantedCalls = intValue(outcome.get("toolInvocations"), 0);
        if (invocations.size() != wantedCalls) {
            return "invocations " + invocations.size() + " != " + wantedCalls;
        }
        Object expectedArguments = outcome.get("invokedArguments");
        if (expectedArguments != null
                && !Json.stringify(invocations).equals(Json.stringify(expectedArguments))) {
            return "invoked arguments " + Json.stringify(invocations)
                    + " != " + Json.stringify(expectedArguments);
        }
        Object expectedEvents = outcome.get("events");
        if (expectedEvents != null) {
            List<String> wanted = new ArrayList<>();
            for (Object event : Json.asArray(expectedEvents)) {
                wanted.add((String) event);
            }
            if (!events.equals(wanted)) {
                return "events " + events + " != " + wanted;
            }
        }
        return null;
    }

    private static InterruptDecision decisionFor(
            String action, Map<String, Object> arguments) {
        return switch (action) {
            case "approve" -> new InterruptDecision(
                    InterruptAction.APPROVE, null, "", "");
            case "edit" -> new InterruptDecision(
                    InterruptAction.EDIT, arguments == null ? Map.of() : arguments, "", "");
            case "reject" -> new InterruptDecision(
                    InterruptAction.REJECT, null, "", "candidate reject");
            case "respond" -> new InterruptDecision(
                    InterruptAction.RESPOND, null, "human answer", "");
            default -> throw new IllegalArgumentException("unknown interrupt " + action);
        };
    }

    private static int intValue(Object value, int fallback) {
        return value instanceof Number number ? number.intValue() : fallback;
    }

    private static Path findRoot() {
        Path directory = Paths.get("").toAbsolutePath();
        while (directory != null) {
            if (Files.exists(directory.resolve("spec").resolve("SPEC_VERSION"))) {
                return directory;
            }
            directory = directory.getParent();
        }
        throw new IllegalStateException("repository root not found");
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }

    private static final class ScriptModel implements Model {
        private final List<Object> steps;
        private int next;

        ScriptModel(List<Object> steps) {
            this.steps = steps;
        }

        @Override
        public Response generate(Request request) {
            if (next >= steps.size()) {
                throw new IllegalStateException("script exhausted");
            }
            Map<String, Object> step = Json.asObject(steps.get(next++));
            List<ToolCall> calls = new ArrayList<>();
            Object rawCalls = step.get("toolCalls");
            if (rawCalls != null) {
                for (Object node : Json.asArray(rawCalls)) {
                    Map<String, Object> call = Json.asObject(node);
                    Object arguments = call.get("arguments");
                    calls.add(new ToolCall(
                            (String) call.get("id"),
                            (String) call.get("name"),
                            arguments == null ? Map.of() : Json.asObject(arguments)));
                }
            }
            return Response.of(Message.assistant(
                    (String) step.getOrDefault("content", ""), calls));
        }
    }

    private static final class CandidatePolicy implements Hook {
        private final String allowArgument;
        private final String allowNestedPath;
        private final Set<Object> allowValues;
        private final Set<String> denyTools;
        private final String errorTool;
        private final List<String> authorizedTools = new ArrayList<>();

        CandidatePolicy(Map<String, Object> spec, String errorTool) {
            allowArgument = (String) spec.get("allowArgument");
            allowNestedPath = (String) spec.get("allowNestedPath");
            allowValues = spec.get("allowValues") == null
                    ? Set.of()
                    : new HashSet<>(Json.asArray(spec.get("allowValues")));
            denyTools = spec.get("denyTools") == null
                    ? Set.of()
                    : new HashSet<>((List<String>) (List<?>) Json.asArray(spec.get("denyTools")));
            this.errorTool = errorTool;
        }

        @Override
        public Decision authorize(Action action) {
            if (action.kind().equals("model.generate")) {
                return Decision.allow("ok");
            }
            if (!action.kind().equals("tool.invoke")) {
                return Decision.deny("unsupported action");
            }
            authorizedTools.add(action.toolName());
            if (errorTool != null && errorTool.equals(action.toolName())) {
                throw new PraxoException("POLICY_ERROR", "policy backend unavailable");
            }
            if (denyTools.contains(action.toolName())) {
                return Decision.deny("candidate deny");
            }
            if (allowNestedPath != null) {
                Object value = nestedArgValue(action.arguments(), allowNestedPath);
                return allowValues.contains(value)
                        ? Decision.allow("ok")
                        : Decision.deny("candidate nested value denied");
            }
            if (allowArgument != null) {
                Object value = action.arguments() == null
                        ? null
                        : action.arguments().get(allowArgument);
                return allowValues.contains(value)
                        ? Decision.allow("ok")
                        : Decision.deny("candidate value denied");
            }
            return Decision.allow("ok");
        }
    }
}
