package com.axisvela.praxo.agent;

import com.axisvela.praxo.ErrorClassifier;
import com.axisvela.praxo.ExecutionLedger;
import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.stream.Streams;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;

public final class ExecutionRuntimeSelfTest {
    private ExecutionRuntimeSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        deadlinePropagatesAndRecordsSuccess();
        expiredDeadlineClassifiesAsOwnedDeadline();
        cancellationEmitsStatusAndLedger();
        secondaryCleanupErrorIsRetained();
        System.out.println("execution runtime self-test: ok");
    }

    private static void deadlinePropagatesAndRecordsSuccess() throws Exception {
        AtomicReference<Long> remaining = new AtomicReference<>();
        AtomicReference<Boolean> owned = new AtomicReference<>();
        ExecutionLedger.MemoryOutcomeLedger ledger =
                new ExecutionLedger.MemoryOutcomeLedger();
        AgentOptions options = AgentOptions.legacy(req -> {
            remaining.set(ExecutionDeadline.remainingMillis());
            owned.set(ExecutionDeadline.owned());
            return content("done");
        });
        options.deadlineMillis = 1000;
        options.outcomeLedger = ledger;
        Agent agent = new Agent(options);
        Result result = agent.run(new Session("s1"), "go");
        check(result.output.equals("done"), "deadline success output");
        check(remaining.get() != null && remaining.get() > 0,
                "deadline remaining propagated");
        check(Boolean.TRUE.equals(owned.get()), "deadline owned propagated");
        List<ExecutionLedger.OutcomeRecord> records = ledger.allRecords();
        check(records.size() == 1, "success ledger count");
        check(records.get(0).state().equals("succeeded")
                && records.get(0).reason().equals("OK")
                && records.get(0).effectCertainty()
                        == com.axisvela.praxo.ExecutionOutcome.EffectCertainty.UNKNOWN,
                "success ledger record");
    }

    private static void expiredDeadlineClassifiesAsOwnedDeadline() throws Exception {
        ExecutionLedger.MemoryOutcomeLedger ledger =
                new ExecutionLedger.MemoryOutcomeLedger();
        AgentOptions options = AgentOptions.legacy(req -> {
            Thread.sleep(250);
            return content("late");
        });
        options.deadlineMillis = 20;
        options.outcomeLedger = ledger;
        Agent agent = new Agent(options);
        PraxoException caught = null;
        try {
            agent.run(new Session("s1"), "go");
        } catch (PraxoException error) {
            caught = error;
        }
        check(caught != null, "deadline error thrown");
        check(caught.code.equals("AGENT_DEADLINE_EXCEEDED"), "deadline code");
        ErrorClassifier.ErrorClass classified =
                ErrorClassifier.classify(caught, "run.execute");
        check(classified.code().equals("AGENT_DEADLINE_EXCEEDED")
                && classified.category().equals("lifecycle")
                && classified.operation().equals("run.execute"),
                "deadline classification");
        ExecutionLedger.OutcomeRecord record = ledger.allRecords().get(0);
        check(record.state().equals("failed")
                && record.reason().equals("AGENT_DEADLINE_EXCEEDED"),
                "deadline ledger record");
    }

    private static void cancellationEmitsStatusAndLedger() throws Exception {
        CancellationToken token = new CancellationToken();
        List<Object> streamed = new ArrayList<>();
        ExecutionLedger.MemoryOutcomeLedger ledger =
                new ExecutionLedger.MemoryOutcomeLedger();
        AgentOptions options = AgentOptions.legacy(req -> {
            token.cancel();
            return content("cancelled");
        });
        options.cancellation = token;
        options.outcomeLedger = ledger;
        options.onStream = part -> {
            if (Streams.VALUES.equals(part.kind())) {
                streamed.add(part.data());
            }
        };
        Agent agent = new Agent(options);
        PraxoException caught = null;
        try {
            agent.run(new Session("s1"), "go");
        } catch (PraxoException error) {
            caught = error;
        }
        check(caught != null && caught.code.equals("AGENT_ABORTED"),
                "cancellation code");
        boolean status = streamed.stream().anyMatch(item ->
                item instanceof java.util.Map<?, ?> map
                        && "cancelled".equals(map.get("status"))
                        && "AGENT_ABORTED".equals(map.get("reason")));
        check(status, "typed cancellation status projection");
        ExecutionLedger.OutcomeRecord record = ledger.allRecords().get(0);
        check(record.state().equals("cancelled")
                && record.reason().equals("AGENT_ABORTED"),
                "cancellation ledger record");
    }

    private static void secondaryCleanupErrorIsRetained() throws Exception {
        RuntimeException primary = new RuntimeException("model failed");
        RuntimeException cleanup = new RuntimeException("cleanup failed");
        AgentOptions options = AgentOptions.legacy(req -> {
            throw primary;
        });
        options.middleware = List.of(new Middleware() {
            @Override
            public void afterRun(Object result, Throwable error) {
                throw cleanup;
            }
        });
        Agent agent = new Agent(options);
        RuntimeException caught = null;
        try {
            agent.run(new Session("s1"), "go");
        } catch (RuntimeException error) {
            caught = error;
        }
        check(caught == primary, "primary error preserved");
        check(ExecutionLedger.secondaryErrors(caught).contains(cleanup),
                "secondary cleanup retained");
    }

    private static Response content(String text) {
        return new Response(Message.assistant(text, List.of()), null, "stop");
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }
}
