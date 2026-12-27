package com.axisvela.praxo.portableconfig;

import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.tool.Tool;

import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Function;
import java.util.stream.Collectors;

public final class Contract04Host {
    public record Options(Contract04.LoadOptions configuration, Contract04.Limits limits,
            List<String> delegable, List<String> ceiling, int workers, int capacity) {
        public Options {
            if (configuration == null || limits == null) throw Contract04Node.denied("input-denied");
            delegable = List.copyOf(delegable);
            ceiling = ceiling == null ? null : List.copyOf(ceiling);
            if (workers < 1 || workers > 1024 || capacity < 1 || capacity > 65536) throw Contract04Node.denied("input-denied");
        }
    }

    private final Contract04.LoadResult configuration;
    private final Contract04Manager delegation;

    private Contract04Host(Contract04.LoadResult configuration, Contract04Manager delegation) {
        this.configuration = configuration; this.delegation = delegation;
    }

    public static Contract04Host build(byte[] data, Options options) {
        AtomicReference<Contract04Node> root = new AtomicReference<>();
        Contract04.LoadResult loaded = Contract04Assembly.load(data, options.configuration(), prepared -> {
            Map<String, Tool> declared = prepared.tools().stream().collect(Collectors.toMap(Tool::name, Function.identity()));
            Hook policy = prepared.policy() == null ? action -> Decision.deny("policy is not configured") : prepared.policy();
            root.set(Contract04Node.newRoot(prepared.model(), prepared.scope().stream().map(declared::get).toList(),
                    options.delegable(), options.ceiling() == null ? prepared.scope() : options.ceiling(), policy, options.limits()));
        });
        try { return new Contract04Host(loaded, new Contract04Manager(root.get(), options.workers(), options.capacity())); }
        catch (RuntimeException error) { loaded.report().release(); throw error; }
    }

    public Agent agent() { return configuration.agent(); }
    public Contract04.AssemblyReport report() { return configuration.report(); }
    public String revision() { return configuration.report().revision(); }
    public Contract04Manager delegation() { return delegation; }
    public Contract04Manager.Handle rootHandle() { return delegation.root(); }
    public Contract04Manager.Handle launchChild(Contract04Manager.Handle parent, byte[] data) {
        return delegation.launchJSON(parent, data);
    }
    public String waitChild(Contract04Manager.Handle handle, long timeoutMs) throws Exception {
        Contract04Manager.Task task = delegation.waitFor(handle, timeoutMs);
        if (!"completed".equals(task.status())) throw new IllegalStateException("delegated child did not complete");
        return task.output();
    }
    public boolean close(long timeoutMs) throws InterruptedException {
        if (!delegation.close(timeoutMs)) return false;
        return configuration.report().release().isEmpty();
    }
}
