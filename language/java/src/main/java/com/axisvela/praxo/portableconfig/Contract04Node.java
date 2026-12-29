package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.CancellationToken;
import com.axisvela.praxo.agent.Result;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.agent.ToolScope;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.policy.Action;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.SpecProvider;
import com.axisvela.praxo.tool.Tool;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

import static com.axisvela.praxo.portableconfig.Contract04Support.*;

public final class Contract04Node implements Hook {
    private final Contract04Ledger ledger;
    private final Model model;
    private final Map<String, Tool> tools;
    private final Set<String> delegable;
    private final Set<String> ceiling;
    private final List<Hook> policies;
    private final int depth;
    private final CancellationToken cancellation = new CancellationToken();
    private final List<Contract04Node> children = new ArrayList<>();

    private Contract04Node(Contract04Ledger ledger, Model model, Map<String, Tool> tools,
            Set<String> delegable, Set<String> ceiling, List<Hook> policies, int depth) {
        this.ledger = ledger; this.model = model; this.tools = Map.copyOf(tools);
        this.delegable = Set.copyOf(delegable); this.ceiling = Set.copyOf(ceiling);
        this.policies = List.copyOf(policies); this.depth = depth;
    }

    public static Contract04Node newRoot(Model model, List<Tool> tools, List<String> delegable,
            List<String> ceiling, Hook policy, Contract04.Limits limits) {
        if (model == null || policy == null || limits == null || tools == null) throw denied("input-denied");
        Map<String, Tool> frozen = new LinkedHashMap<>();
        for (Tool tool : List.copyOf(tools)) {
            if (tool == null || tool.name() == null || tool.name().isEmpty()) throw denied("input-denied");
            Tool value = freeze(tool);
            if (frozen.putIfAbsent(value.name(), value) != null) throw denied("input-denied");
        }
        Set<String> selected = names(delegable), allowed = names(ceiling);
        if (!frozen.keySet().containsAll(selected) || !frozen.keySet().containsAll(allowed)) throw denied("scope-denied");
        return new Contract04Node(new Contract04Ledger(limits), model, frozen, selected, allowed, List.of(policy), 0);
    }

    static Set<String> names(List<String> value) {
        if (value == null) throw denied("input-denied");
        List<String> snapshot = new ArrayList<>(value);
        if (snapshot.stream().anyMatch(n -> n == null || n.isEmpty())) throw denied("input-denied");
        Set<String> names = Set.copyOf(snapshot);
        if (names.size() != snapshot.size()) throw denied("input-denied");
        return names;
    }

    static Contract04.DelegationError denied(String reason) { return new Contract04.DelegationError(reason); }

    private void live() { if (cancellation.isCancelled()) throw denied("cancelled"); }

    boolean isRoot() { return depth == 0; }

    public boolean isCancelled() { return cancellation.isCancelled(); }

    public Map<String, Integer> usage() {
        synchronized (ledger) {
            return Map.of("childRuns", ledger.used[0], "modelCalls", ledger.used[1], "toolCalls", ledger.used[2]);
        }
    }

    public Contract04Node child(List<String> scope, Hook additional) {
        Set<String> selected = names(scope);
        synchronized (ledger) {
            live();
            if (!tools.keySet().containsAll(selected) || !delegable.containsAll(selected) || !ceiling.containsAll(selected)) {
                throw denied("scope-denied");
            }
            if (depth >= ledger.limits.maxDepth()) throw denied("depth-denied");
            if (ledger.used[0] >= ledger.limit(0)) throw denied("budget-denied");
            Map<String, Tool> narrowed = new LinkedHashMap<>();
            selected.forEach(name -> narrowed.put(name, tools.get(name)));
            List<Hook> inherited = new ArrayList<>(policies);
            if (additional != null) inherited.add(additional);
            Contract04Node child = new Contract04Node(ledger, model, narrowed, selected, selected, inherited, depth + 1);
            ledger.used[0]++;
            children.add(child);
            return child;
        }
    }

    @Override
    public Decision authorize(Action action) throws Exception {
        live();
        Action snapshot = new Action(action.kind(), action.sessionId(), action.toolName(), copyMap(action.arguments()));
        if ("tool.invoke".equals(action.kind()) && (action.toolName() == null || !tools.containsKey(action.toolName()))) return Decision.deny("delegation scope denied");
        for (Hook policy : policies) {
            Map<String, Object> args = copyMap(snapshot.arguments());
            Decision decision;
            try {
                decision = policy.authorize(
                        new Action(snapshot.kind(), snapshot.sessionId(), snapshot.toolName(), args));
            } catch (Contract04.DelegationError error) {
                throw error;
            } catch (Exception error) {
                throw denied("policy-error");
            }
            live();
            if (decision == null || !java.util.Objects.equals(args, snapshot.arguments())) {
                throw denied("policy-error");
            }
            if (!decision.allowed()) {
                return Decision.deny("delegation policy denied");
            }
        }
        return Decision.allow("");
    }

    public Contract04.Reservation reserve(String unit, String name) throws Exception {
        return reserve(unit, name, Map.of(), Request.of(List.of()), "delegation");
    }

    public Contract04.Reservation reserve(String unit, String name, Map<String, Object> args,
            Request request, String sessionId) throws Exception {
        int index = switch (unit) {
            case "modelCalls" -> 1;
            case "toolCalls" -> 2;
            default -> throw denied("input-denied");
        };
        live();
        if (index == 2 && (name == null || !tools.containsKey(name))) throw denied("scope-denied");
        if (args == null || request == null || sessionId == null) throw denied("input-denied");
        PreparedCall call = new PreparedCall(index, name, copyMap(args), Contract04Support.request(request), sessionId);
        synchronized (ledger) {
            live();
            if ((long) ledger.used[index] + ledger.reserved[index] >= ledger.limit(index)) throw denied("budget-denied");
            ledger.reserved[index]++;
            ledger.pending.add(call);
        }
        try {
            if (!authorize(call.action()).allowed()) throw denied("policy-denied");
            synchronized (ledger) { live(); }
            return call;
        } catch (Exception | Error error) {
            synchronized (ledger) { if (call.phase == 0) call.releaseLocked(); }
            throw error;
        }
    }

    final class PreparedCall implements Contract04.Reservation {
        final int unit;
        final String name;
        final Map<String, Object> args;
        final Request request;
        final String sessionId;
        int phase;
        PreparedCall(int unit, String name, Map<String, Object> args, Request request, String sessionId) {
            this.unit = unit; this.name = name; this.args = args; this.request = request; this.sessionId = sessionId;
        }
        Action action() {
            return unit == 1 ? Action.of("model.generate", sessionId)
                    : new Action("tool.invoke", sessionId, name, copyMap(args));
        }
        void releaseLocked() {
            if (phase != 0 && phase != 1) throw denied("reservation-denied");
            phase = 2; ledger.reserved[unit]--; ledger.pending.remove(this);
        }
        @Override public void release() { synchronized (ledger) { releaseLocked(); } }
        @Override public Object dispatch() throws Exception {
            synchronized (ledger) {
                if (phase != 0) throw denied("reservation-denied");
                phase = 1;
            }
            try {
                Decision decision = authorize(action());
                synchronized (ledger) {
                    if (phase != 1) throw denied("reservation-denied");
                    live();
                    if (!decision.allowed()) throw denied("policy-denied");
                    phase = 3; ledger.reserved[unit]--; ledger.used[unit]++; ledger.pending.remove(this); ledger.active++;
                }
            } catch (Exception | Error error) {
                synchronized (ledger) { if (phase == 1) releaseLocked(); }
                throw error;
            }
            try {
                return unit == 1 ? model.generate(Contract04Support.request(request)) : tools.get(name).invoke(copyMap(args));
            } finally {
                synchronized (ledger) { ledger.active--; ledger.notifyAll(); }
            }
        }
        Contract04Node owner() { return Contract04Node.this; }
    }

    public Result run(Session session, String prompt) throws Exception {
        live();
        Registry registry = new Registry();
        for (Tool tool : tools.values()) {
            class BudgetTool implements Tool, SpecProvider {
                public String name() { return tool.name(); }
                public String description() { return tool.description(); }
                public ToolSpec spec() { return ((SpecProvider) tool).spec(); }
                public Object invoke(Map<String, Object> args) throws Exception {
                    return reserve("toolCalls", tool.name(), args, Request.of(List.of()), session.id).dispatch();
                }
            }
            registry.register(new BudgetTool());
        }
        AgentOptions options = new AgentOptions(request ->
                (Response) reserve("modelCalls", null, Map.of(), request, session.id).dispatch());
        options.tools = registry; options.policy = this; options.cancellation = cancellation;
        options.scope = tools.isEmpty() ? ToolScope.none() : ToolScope.named(tools.keySet().toArray(String[]::new));
        options.maxSteps = 8;
        return new Agent(options).run(session, prompt);
    }

    public void cancel() {
        synchronized (ledger) {
            java.util.ArrayDeque<Contract04Node> pending = new java.util.ArrayDeque<>();
            java.util.HashSet<Contract04Node> cancelled = new java.util.HashSet<>();
            pending.add(this);
            while (!pending.isEmpty()) {
                Contract04Node node = pending.removeFirst();
                node.cancellation.cancel(); cancelled.add(node); pending.addAll(node.children);
            }
            for (PreparedCall call : List.copyOf(ledger.pending)) {
                if (cancelled.contains(call.owner())) call.releaseLocked();
            }
        }
    }

    public boolean drain(long timeoutMs) throws InterruptedException {
        if (timeoutMs < 1 || timeoutMs > Integer.MAX_VALUE) throw denied("input-denied");
        return ledger.drain(timeoutMs);
    }
}
