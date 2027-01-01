package com.axisvela.praxo.agent;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;

public final class AgentLifecycleObserverSelfTest {
    private AgentLifecycleObserverSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        recordsGovernedExecution();
        recordsPolicyDenial();
        System.out.println("agent lifecycle observer ok");
    }

    private static void recordsGovernedExecution() throws Exception {
        List<LifecycleEvent> events = new CopyOnWriteArrayList<>();
        AtomicInteger calls = new AtomicInteger();
        Model model = request -> {
            if (calls.incrementAndGet() == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("call-1", "echo", Map.of("value", "x")))));
            }
            return Response.of(Message.assistant("done", List.of()));
        };
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "echo";
            }

            @Override
            public String description() {
                return "echo";
            }

            @Override
            public Object invoke(Map<String, Object> args) {
                return "ok";
            }
        });
        AgentOptions options = AgentOptions.legacy(model);
        options.policy = action -> Decision.allow("test");
        options.tools = tools;
        options.lifecycle = events::add;
        new Agent(options).run(new Session("session-1"), "go");

        Map<String, Integer> counts = new HashMap<>();
        for (LifecycleEvent event : events) {
            counts.merge(key(event), 1, Integer::sum);
            check(!event.runId().isEmpty() && !event.rootRunId().isEmpty(),
                    "run correlation fields");
            check("session-1".equals(event.sessionId()), "session id");
        }
        for (String key : List.of(
                "run:start:null", "run:end:completed",
                "modelAction:start:null", "modelAction:end:completed",
                "modelAttempt:start:null", "modelAttempt:end:completed",
                "toolAction:start:null", "toolAction:end:completed",
                "toolAttempt:start:null", "toolAttempt:end:completed",
                "policy:start:null", "policy:end:completed")) {
            check(counts.getOrDefault(key, 0) > 0, "missing event " + key);
        }
        String policyAction = "";
        String modelAction = "";
        String toolAction = "";
        for (LifecycleEvent event : events) {
            if (event.kind() == LifecycleKind.POLICY
                    && !event.actionId().isEmpty()) {
                policyAction = event.actionId();
            }
            if (event.kind() == LifecycleKind.MODEL_ACTION
                    && !event.actionId().isEmpty()) {
                modelAction = event.actionId();
            }
            if (event.kind() == LifecycleKind.TOOL_ACTION
                    && !event.actionId().isEmpty()) {
                toolAction = event.actionId();
            }
        }
        check(!policyAction.isEmpty() && !modelAction.isEmpty()
                && !toolAction.isEmpty(), "action ids");
        check(policyAction.equals(modelAction)
                || policyAction.equals(toolAction), "policy action binding");
    }

    private static void recordsPolicyDenial() throws Exception {
        List<LifecycleEvent> events = new CopyOnWriteArrayList<>();
        AgentOptions options = AgentOptions.legacy(
                request -> Response.of(Message.assistant("done", List.of())));
        options.policy = action -> Decision.deny("blocked");
        options.lifecycle = events::add;
        try {
            new Agent(options).run(new Session("session-1"), "go");
            throw new AssertionError("expected policy denial");
        } catch (PraxoException error) {
            check("AGENT_POLICY_DENIED".equals(error.code), "denial code");
        }
        Map<String, Integer> counts = new HashMap<>();
        LifecycleEvent classified = null;
        for (LifecycleEvent event : events) {
            counts.merge(key(event), 1, Integer::sum);
            if (event.outcome() == LifecycleOutcome.POLICY_DENIED
                    && event.error() != null) {
                classified = event;
            }
        }
        check(counts.getOrDefault("run:end:policy-denied", 0) == 1,
                "run denial outcome");
        check(counts.getOrDefault("policy:end:policy-denied", 0) > 0,
                "policy denial outcome");
        check(classified != null
                && "AGENT_POLICY_DENIED".equals(classified.error().code())
                && "governance".equals(classified.error().category()),
                "bounded policy error class");
    }

    private static String key(LifecycleEvent event) {
        return event.kind().wire() + ":" + event.phase().wire() + ":"
                + (event.outcome() == null ? "null" : event.outcome().wire());
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
