#if defined(_MSC_VER)
#define PX_AGENT_THREAD_LOCAL __declspec(thread)
#else
#define PX_AGENT_THREAD_LOCAL _Thread_local
#endif

static PX_AGENT_THREAD_LOCAL PxArena *agent_current_arena = NULL;
static PX_AGENT_THREAD_LOCAL PxAgentResult *agent_current_result = NULL;
static PX_AGENT_THREAD_LOCAL PxExecutionCorrelation agent_current_correlation;
static PX_AGENT_THREAD_LOCAL int agent_correlation_active = 0;

const PxExecutionCorrelation *px_execution_correlation(void) {
    return agent_correlation_active ? &agent_current_correlation : NULL;
}

static const char *agent_correlation_run_id(void) {
    if (agent_correlation_active && agent_current_correlation.run_id != NULL) {
        return agent_current_correlation.run_id;
    }
    return "run-1";
}

static const char *agent_correlation_session_id(void) {
    if (agent_correlation_active
            && agent_current_correlation.session_id != NULL) {
        return agent_current_correlation.session_id;
    }
    return "";
}

static void agent_attach_secondary(const char *error) {
    if (agent_current_result != NULL && error != NULL) {
        px_execution_attach_secondary(agent_current_arena,
            agent_current_result, error);
    }
}

static const char *agent_emit(const PxAgentOptions *options,
        const char *kind) {
    if (options->deliver_event != NULL) {
        return options->deliver_event(kind, options->ctx);
    }
    if (options->emit != NULL) {
        options->emit(kind, options->ctx);
    }
    return NULL;
}

static void agent_stream_time(char *out, size_t size) {
    time_t now = time(NULL);
    struct tm value;
#if defined(_WIN32)
    gmtime_s(&value, &now);
#else
    gmtime_r(&now, &value);
#endif
    strftime(out, size, "%Y-%m-%dT%H:%M:%SZ", &value);
}

static const char *agent_stream(const PxAgentOptions *options,
        const char *kind, int step, PxValue *data) {
    if (options->on_stream == NULL) {
        return NULL;
    }
    char at[32];
    agent_stream_time(at, sizeof(at));
    PxStreamPart part = {
        .run_id = agent_correlation_run_id(),
        .session_id = agent_correlation_session_id(),
        .kind = kind,
        .step = step,
        .data = data,
        .at = at,
    };
    return options->on_stream(&part, options->stream_ctx);
}

static void agent_emit_cancel_projection(PxArena *arena,
        const PxAgentOptions *options) {
    if (options->on_stream == NULL) {
        return;
    }
    PxValue *data = px_obj(arena);
    px_obj_set(arena, data, "status", px_str(arena, "cancelled"));
    px_obj_set(arena, data, "reason", px_str(arena, "AGENT_CANCELLED"));
    (void)agent_stream(options, "values", 0, data);
}

static PxValue *agent_fail(PxArena *arena, const PxAgentOptions *options,
        const char *code) {
    if (code != NULL && strcmp(code, "AGENT_CANCELLED") == 0) {
        agent_emit_cancel_projection(arena, options);
    }
    const char *report_error = agent_emit(options, "run.failed");
    if (report_error != NULL && (code == NULL || strcmp(report_error, code) != 0)) {
        agent_attach_secondary(report_error);
    }
    return (PxValue *)code;
}

typedef struct {
    const PxAgentOptions *options;
    size_t index;
} CModelChain;

static PxValue *agent_model_chain(const PxAgentOptions *options, size_t index,
        PxArena *arena, PxValue *messages, PxValue *tools,
        const char *(*on_delta)(const char *, void *), const char **error);

static PxValue *agent_model_next(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        const char **error, void *ctx) {
    CModelChain *chain = ctx;
    return agent_model_chain(chain->options, chain->index, arena, messages,
        tools, on_delta, error);
}

static PxValue *agent_model_chain(const PxAgentOptions *options, size_t index,
        PxArena *arena, PxValue *messages, PxValue *tools,
        const char *(*on_delta)(const char *, void *), const char **error) {
    if (index < options->model_middleware_count
            && options->model_middleware != NULL) {
        CModelChain next = {options, index + 1};
        const PxModelMiddlewareEntry *entry = &options->model_middleware[index];
        return entry->fn(arena, messages, tools, on_delta, error,
            agent_model_next, &next, entry->ctx);
    }
    if (on_delta != NULL) {
        if (options->generate_stream == NULL) {
            if (error != NULL) {
                *error = "MODEL_OPERATION_UNSUPPORTED";
            }
            return NULL;
        }
        const char *stream_error = NULL;
        PxValue *response = options->generate_stream(arena, messages, tools,
            on_delta, options->ctx, &stream_error);
        if (error != NULL) {
            *error = stream_error;
        }
        return response;
    }
    return options->generate(arena, messages, tools, options->ctx);
}

static const char *agent_after_run(const PxAgentOptions *options, size_t entered,
        const char *error) {
    const char *first = NULL;
    size_t count = entered < options->middleware_count
        ? entered : options->middleware_count;
    for (size_t index = 0; index < count; index++) {
        const PxAgentMiddleware *middleware = &options->middleware[index];
        if (middleware->after_run == NULL) {
            continue;
        }
        const char *caught = middleware->after_run(error, middleware->ctx);
        if (caught != NULL && first == NULL) {
            first = caught;
        }
    }
    return first;
}

static int agent_tool_allowed(const PxAgentOptions *options, const char *name) {
    if (options->allowed_tools_count == 0) {
        return 1;
    }
    for (size_t index = 0; index < options->allowed_tools_count; index++) {
        if (strcmp(options->allowed_tools[index], name) == 0) {
            return 1;
        }
    }
    return 0;
}

static const char *agent_authorize(const PxAgentOptions *options,
        const char *kind, const char *session_id, const char *tool_name,
        PxValue *arguments) {
    if (options->authorize == NULL) {
        return NULL;
    }
    return options->authorize(kind, session_id, tool_name, arguments,
        options->ctx);
}

static const char *agent_interrupt(PxArena *arena,
        const PxAgentOptions *options, const char *name,
        PxValue **arguments, int *skip, char **value_json) {
    *skip = 0;
    *value_json = NULL;
    int wanted = 0;
    for (size_t index = 0; index < options->interrupt_on_count; index++) {
        if (options->interrupt_on[index] != NULL
                && strcmp(options->interrupt_on[index], name) == 0) {
            wanted = 1;
            break;
        }
    }
    if (!wanted) {
        return NULL;
    }
    if (options->on_interrupt == NULL) {
        return "AGENT_INTERRUPT_UNHANDLED";
    }
    agent_emit(options, "tool.interrupt");
    char *snapshot_json = px_stringify(arena, *arguments);
    const PxInterruptDecision *decision = options->on_interrupt(name, *arguments,
        options->ctx);
    char *current_json = px_stringify(arena, *arguments);
    if (snapshot_json == NULL || current_json == NULL
            || strcmp(snapshot_json, current_json) != 0) {
        return "AGENT_APPROVAL_DENIED";
    }
    if (decision == NULL || decision->action == NULL) {
        return "AGENT_INTERRUPT_DECISION_INVALID";
    }
    if (strcmp(decision->action, "approve") == 0) {
        return NULL;
    }
    if (strcmp(decision->action, "edit") == 0) {
        if (decision->arguments == NULL) {
            return "AGENT_INTERRUPT_DECISION_INVALID";
        }
        *arguments = decision->arguments;
        return NULL;
    }
    if (strcmp(decision->action, "reject") == 0) {
        return "AGENT_APPROVAL_DENIED";
    }
    if (strcmp(decision->action, "respond") == 0) {
        *skip = 1;
        *value_json = px_stringify(arena,
            px_str(arena, decision->response == NULL ? "" : decision->response));
        return NULL;
    }
    return "AGENT_INTERRUPT_DECISION_INVALID";
}

static const char *agent_fail_run(PxArena *arena,
        const PxAgentOptions *options, size_t entered, const char *code) {
    const char *cleanup = agent_after_run(options, entered, code);
    if (cleanup != NULL && (code == NULL || strcmp(cleanup, code) != 0)) {
        agent_attach_secondary(cleanup);
    }
    agent_fail(arena, options, code);
    return code;
}

static const char *agent_cancel_code(const PxAgentOptions *options) {
    return options->cancelled != NULL && options->cancelled(options->ctx)
        ? "AGENT_CANCELLED" : NULL;
}

static const char *agent_stop_code(const PxAgentOptions *options) {
    if (px_execution_deadline_expired()) {
        return "AGENT_DEADLINE_EXCEEDED";
    }
    return agent_cancel_code(options);
}

static char *sse_next_line(char **cursor) {
    char *start = *cursor;
    if (start == NULL || *start == '\0') {
        *cursor = NULL;
        return NULL;
    }
    char *newline = strchr(start, '\n');
    if (newline != NULL) {
        *newline = '\0';
        *cursor = newline + 1;
    } else {
        *cursor = NULL;
    }
    return start;
}

const char *px_parse_sse_stream(PxArena *arena, const char *text,
        PxValue **response) {
    char *copy = px_arena_strdup(arena, text == NULL ? "" : text);
    char *content = px_arena_alloc(arena, strlen(text == NULL ? "" : text) + 1);
    size_t used = 0;
    const char *finish_reason = NULL;
    int done = 0;
    char *line_cursor = copy;
    char *line;
    while ((line = sse_next_line(&line_cursor)) != NULL) {
        size_t length = strlen(line);
        if (length > 0 && line[length - 1] == '\r') {
            line[length - 1] = '\0';
        }
        if (strncmp(line, "data:", 5) != 0) {
            continue;
        }
        char *data = line + 5;
        while (*data == ' ') {
            data++;
        }
        if (strcmp(data, "[DONE]") == 0) {
            done = 1;
            break;
        }
        PxValue *chunk = px_parse(arena, data);
        if (chunk == NULL || chunk->type != PX_OBJ) {
            return "MODEL_STREAM";
        }
        PxValue *choices = px_obj_get(chunk, "choices");
        if (choices != NULL && choices->type == PX_ARR && choices->as.array.len > 0) {
            PxValue *choice = choices->as.array.items[0];
            const char *reason = px_get_str(choice, "finish_reason");
            if (reason != NULL) {
                finish_reason = reason;
            }
            const char *delta = px_get_str(px_obj_get(choice, "delta"), "content");
            if (delta != NULL && delta[0] != '\0') {
                size_t delta_length = strlen(delta);
                memcpy(content + used, delta, delta_length);
                used += delta_length;
            }
        }
    }
    if (!done && finish_reason == NULL) {
        return "MODEL_STREAM";
    }
    content[used] = '\0';
    PxValue *out = px_obj(arena);
    px_obj_set(arena, out, "content", px_str(arena, content));
    *response = out;
    return NULL;
}

