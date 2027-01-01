typedef struct {
    const PxAgentOptions *options;
    const char *run_id;
    const char *root_run_id;
    const char *parent_run_id;
    const char *session_id;
    atomic_uint_fast64_t sequence;
    int started;
} AgentLifecycleScope;

static const char *agent_lifecycle_operation(const char *kind) {
    if (kind != NULL && strcmp(kind, PRAXO_LIFECYCLE_POLICY) == 0) {
        return "policy.authorize";
    }
    if (kind != NULL && (strcmp(kind, PRAXO_LIFECYCLE_MODEL_ACTION) == 0
            || strcmp(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT) == 0)) {
        return "model.generate";
    }
    if (kind != NULL && (strcmp(kind, PRAXO_LIFECYCLE_TOOL_ACTION) == 0
            || strcmp(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT) == 0)) {
        return "tool.invoke";
    }
    return "run.execute";
}

static const char *agent_lifecycle_outcome(const char *code) {
    if (code == NULL) {
        return PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    }
    if (strcmp(code, "AGENT_POLICY_DENIED") == 0
            || strcmp(code, "AGENT_APPROVAL_DENIED") == 0) {
        return PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED;
    }
    if (strcmp(code, "AGENT_CANCELLED") == 0) {
        return PRAXO_LIFECYCLE_OUTCOME_CANCELLED;
    }
    if (strcmp(code, "AGENT_DEADLINE_EXCEEDED") == 0
            || strstr(code, "DEADLINE") != NULL
            || strstr(code, "TIMEOUT") != NULL) {
        return PRAXO_LIFECYCLE_OUTCOME_TIMEOUT;
    }
    return PRAXO_LIFECYCLE_OUTCOME_FAILED;
}

static void agent_lifecycle_classify(const char *code, const char *operation,
        PxCandidateFailure *failure) {
    px_candidate_failure_init(failure);
    const char *boundary = operation == NULL ? "run.execute" : operation;
    if (strcmp(code, "AGENT_POLICY_DENIED") == 0
            || strcmp(code, "AGENT_POLICY_FAILED") == 0) {
        failure->code = strcmp(code, "AGENT_POLICY_DENIED") == 0
            ? "AGENT_POLICY_DENIED" : "AGENT_POLICY_FAILED";
        failure->category = "governance";
        failure->operation = "policy.authorize";
        failure->cause = code;
        return;
    }
    if (strcmp(code, "AGENT_APPROVAL_DENIED") == 0) {
        failure->code = "AGENT_APPROVAL_DENIED";
        failure->category = "governance";
        failure->operation = "approval.decide";
        failure->cause = code;
        return;
    }
    if ((strcmp(code, "AGENT_CANCELLED") == 0
            || strcmp(code, "AGENT_DEADLINE_EXCEEDED") == 0)
            && (strcmp(boundary, "run.execute") != 0
                && strcmp(boundary, "model.generate") != 0
                && strcmp(boundary, "model.stream") != 0
                && strcmp(boundary, "tool.invoke") != 0)) {
        failure->code = code;
        failure->category = "lifecycle";
        failure->operation = operation;
        failure->cause = code;
        return;
    }
    (void)px_candidate_classify(code, boundary, failure);
    if (failure->code == NULL) {
        failure->code = "EXECUTION_INTERNAL";
        failure->category = "internal";
        failure->operation = "run.execute";
        failure->cause = code;
    }
}

static void agent_lifecycle_emit(AgentLifecycleScope *scope,
        const char *kind, const char *phase, const char *action_id,
        const char *attempt_id, const char *error_code) {
    if (scope == NULL || scope->options == NULL
            || scope->options->on_lifecycle == NULL) {
        return;
    }
    PxLifecycleEvent event;
    event.kind = kind;
    event.phase = phase;
    event.run_id = scope->run_id == NULL ? "" : scope->run_id;
    event.root_run_id = scope->root_run_id == NULL ? "" : scope->root_run_id;
    event.parent_run_id = scope->parent_run_id == NULL
        ? "" : scope->parent_run_id;
    event.action_id = action_id == NULL ? "" : action_id;
    event.attempt_id = attempt_id == NULL ? "" : attempt_id;
    event.session_id = scope->session_id == NULL ? "" : scope->session_id;
    event.at_ns = px_now_ns();
    PxLifecycleError error;
    event.error = NULL;
    if (error_code != NULL) {
        PxCandidateFailure failure;
        agent_lifecycle_classify(error_code,
            agent_lifecycle_operation(kind), &failure);
        error.code = failure.code;
        error.category = failure.category;
        error.operation = failure.operation;
        event.outcome = agent_lifecycle_outcome(error_code);
        event.error = &error;
    } else if (phase != NULL && strcmp(phase, PRAXO_LIFECYCLE_END) == 0) {
        event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    } else {
        event.outcome = "";
    }
    scope->options->on_lifecycle(&event, scope->options->lifecycle_ctx);
}

static const char *agent_lifecycle_attempt_id(AgentLifecycleScope *scope,
        const char *action_id, const char *attempt_kind, char *buffer,
        size_t size) {
    if (scope == NULL || action_id == NULL || action_id[0] == '\0') {
        if (buffer != NULL && size > 0) {
            buffer[0] = '\0';
        }
        return buffer;
    }
    unsigned long long next = atomic_fetch_add_explicit(&scope->sequence, 1,
        memory_order_relaxed) + 1;
    snprintf(buffer, size, "%s:%s:%llu", action_id, attempt_kind, next);
    return buffer;
}

static const char *agent_lifecycle_authorize(const PxAgentOptions *options,
        AgentLifecycleScope *scope, const char *action_id, const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments) {
    if (options->authorize == NULL) {
        return NULL;
    }
    char attempt_buffer[320];
    const char *attempt_id = "";
    if (scope != NULL && scope->options != NULL
            && scope->options->on_lifecycle != NULL) {
        attempt_id = agent_lifecycle_attempt_id(scope, action_id, "policy",
            attempt_buffer, sizeof(attempt_buffer));
        agent_lifecycle_emit(scope, PRAXO_LIFECYCLE_POLICY,
            PRAXO_LIFECYCLE_START, action_id, attempt_id, NULL);
    }
    const char *denied = agent_authorize(options, kind, session_id,
        tool_name, arguments);
    if (scope != NULL && scope->options != NULL
            && scope->options->on_lifecycle != NULL) {
        agent_lifecycle_emit(scope, PRAXO_LIFECYCLE_POLICY,
            PRAXO_LIFECYCLE_END, action_id, attempt_id, denied);
    }
    return denied;
}
