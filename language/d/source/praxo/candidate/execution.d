module praxo.candidate.execution;

import praxo.candidate.errors : CandidateError, EFFECT_COMMITTED, EFFECT_NO_EFFECT,
    EFFECT_UNKNOWN;
import praxo.json : JSONValue;
import praxo.models : ToolCall;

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
