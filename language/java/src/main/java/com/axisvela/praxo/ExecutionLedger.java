package com.axisvela.praxo;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class ExecutionLedger {
    private ExecutionLedger() {
    }

    public record OutcomeRecord(
            String runId,
            String sessionId,
            String state,
            String reason,
            ExecutionOutcome.EffectCertainty effectCertainty,
            boolean retryAuthorized) {
    }

    public interface OutcomeLedger {
        void recordOutcome(OutcomeRecord record) throws Exception;
    }

    public static final class MemoryOutcomeLedger implements OutcomeLedger {
        private final Map<String, OutcomeRecord> records = new LinkedHashMap<>();

        @Override
        public synchronized void recordOutcome(OutcomeRecord record) {
            validate(record);
            records.put(record.runId(), record);
        }

        public synchronized OutcomeRecord loadOutcome(String runId) {
            return records.get(runId);
        }

        public synchronized List<OutcomeRecord> allRecords() {
            return new ArrayList<>(records.values());
        }
    }

    public static void validate(OutcomeRecord record) {
        if (record == null || record.runId() == null || record.runId().isEmpty()) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: outcome run id required");
        }
        if (!List.of("succeeded", "failed", "cancelled").contains(record.state())) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: invalid state: " + record.state());
        }
        if (record.reason() == null || record.reason().isEmpty()) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: reason code required");
        }
        if (record.effectCertainty() == null) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: invalid effect certainty");
        }
        if (record.retryAuthorized()
                && record.effectCertainty() == ExecutionOutcome.EffectCertainty.UNKNOWN) {
            throw new PraxoException("AGENT_INVALID_OPTIONS",
                    "execution: retry requires known effect certainty");
        }
    }

    public static List<Throwable> secondaryErrors(Throwable error) {
        if (error == null) {
            return List.of();
        }
        return List.of(error.getSuppressed());
    }
}
