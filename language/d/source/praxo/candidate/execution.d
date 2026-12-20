module praxo.candidate.execution;

import core.time : MonoTime, msecs;
import std.typecons : Nullable;
import praxo.candidate.errors : CandidateError, EFFECT_COMMITTED, EFFECT_NO_EFFECT,
    EFFECT_UNKNOWN;
import praxo.json : JSONValue;
import praxo.models : ToolCall;

struct OutcomeRecord {
    string runId;
    string sessionId;
    string state;
    string reason;
    string effectCertainty = EFFECT_UNKNOWN;
    bool retryAuthorized = false;
}

interface OutcomeLedger {
    void recordOutcome(OutcomeRecord record);
}

void validateOutcomeRecord(OutcomeRecord record) {
    if (record.runId is null || record.runId.length == 0) {
        throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
            "run.validate", "execution: outcome run id required");
    }
    if (record.state != "succeeded" && record.state != "failed"
            && record.state != "cancelled") {
        throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
            "run.validate", "execution: invalid state: " ~ record.state);
    }
    if (record.reason is null || record.reason.length == 0) {
        throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
            "run.validate", "execution: reason code required");
    }
    if (record.effectCertainty != EFFECT_COMMITTED
            && record.effectCertainty != EFFECT_NO_EFFECT
            && record.effectCertainty != EFFECT_UNKNOWN) {
        throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
            "run.validate", "execution: invalid effect certainty");
    }
    if (record.retryAuthorized && record.effectCertainty == EFFECT_UNKNOWN) {
        throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
            "run.validate", "execution: retry requires known effect certainty");
    }
}

class MemoryOutcomeLedger : OutcomeLedger {
    private OutcomeRecord[] records;

    void recordOutcome(OutcomeRecord record) {
        validateOutcomeRecord(record);
        foreach (index, existing; records) {
            if (existing.runId == record.runId) {
                records[index] = record;
                return;
            }
        }
        records ~= record;
    }

    OutcomeRecord loadOutcome(string runId) {
        foreach (record; records) {
            if (record.runId == runId) return record;
        }
        return OutcomeRecord.init;
    }

    OutcomeRecord[] allRecords() {
        return records.dup;
    }
}

Throwable[] secondaryErrors(Throwable error) {
    if (error is null) return [];
    if (auto candidate = cast(CandidateError) error) {
        return candidate.secondaryErrors.dup;
    }
    return [];
}

Throwable attachSecondary(Throwable primary, Throwable secondary) {
    if (primary is null || secondary is null || primary is secondary) {
        return primary;
    }
    if (auto candidate = cast(CandidateError) primary) {
        candidate.attachSecondary(secondary);
    }
    return primary;
}

private struct DeadlineContext {
    MonoTime at;
    bool owned;
}

private DeadlineContext* currentDeadline;

struct DeadlineScope {
    private DeadlineContext* previous;
    private bool entered;

    void close() {
        if (!entered) return;
        currentDeadline = previous;
        entered = false;
    }
}

DeadlineScope enterDeadline(long timeoutMs) {
    auto previous = currentDeadline;
    if (timeoutMs > 0) {
        auto context = new DeadlineContext;
        context.at = MonoTime.currTime + msecs(timeoutMs);
        context.owned = true;
        currentDeadline = context;
    } else {
        currentDeadline = null;
    }
    return DeadlineScope(previous, true);
}

bool deadlineActive() {
    return currentDeadline !is null;
}

bool deadlineExpired() {
    return currentDeadline !is null && MonoTime.currTime >= currentDeadline.at;
}

bool deadlineOwned() {
    return currentDeadline !is null && currentDeadline.owned;
}

Nullable!long currentDeadlineNanos() {
    if (currentDeadline is null) return Nullable!long.init;
    return Nullable!long(currentDeadline.at.ticks);
}

Nullable!long remainingMillis() {
    if (currentDeadline is null) return Nullable!long.init;
    auto left = currentDeadline.at - MonoTime.currTime;
    auto millis = cast(long) left.total!"msecs";
    if (millis < 0) millis = 0;
    return Nullable!long(millis);
}

struct ExecutionOutcome {
    string state = "unknown";
    string reason = "";
    string effectCertainty = EFFECT_UNKNOWN;

    this(string state, string reason, string effectCertainty) {
        this.state = state;
        this.reason = reason;
        this.effectCertainty = effectCertainty;
    }
}

class Cancellation {
    private bool cancelled;

    void cancel() {
        cancelled = true;
    }

    bool isCancelled() {
        return cancelled;
    }
}

class Metrics {
    private long[string] series;

    static bool isBoundedField(string field) {
        return field == "code" || field == "category" || field == "operation";
    }

    void record(string code, string category, string operation) {
        series[code ~ "\n" ~ category ~ "\n" ~ operation]++;
    }

    void record(CandidateError error) {
        record(error.code, error.category, error.operation);
    }

    long seriesCount() {
        return cast(long) series.length;
    }

    long countFor(string code, string category, string operation) {
        auto key = code ~ "\n" ~ category ~ "\n" ~ operation;
        auto found = key in series;
        return found is null ? 0 : *found;
    }
}

class ToolCallState {
    ToolCall call;
    bool skip;
    string result;
}

alias BeforeToolHandler = void delegate(ToolCallState state, string runId,
    string sessionId);
alias ToolResultObserver = void delegate(ToolCall call, JSONValue value,
    Throwable error, string runId, string sessionId);
alias RunEndpoint = void delegate(string runId, Throwable error);
