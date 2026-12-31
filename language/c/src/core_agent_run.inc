static PxValue *agent_advertised_tools(PxArena *arena,
        const PxAgentOptions *options) {
    if (options->tools == NULL || options->tools->type != PX_ARR) {
        return NULL;
    }
    PxValue *out = px_arr(arena);
    for (size_t index = 0; index < options->tools->as.array.len; index++) {
        PxValue *tool = options->tools->as.array.items[index];
        if (tool == NULL || tool->type != PX_OBJ) {
            continue;
        }
        const char *name = px_get_str(tool, "name");
        if (name != NULL && agent_tool_allowed(options, name)) {
            px_arr_push(arena, out, tool);
        }
    }
    return out;
}

#if !defined(_WIN32)
static void *agent_worker(void *raw) {
    CWorker *worker = raw;
    if (worker->job->skip) {
        return NULL;
    }
    PxExecutionCorrelation previous = agent_current_correlation;
    int previous_active = agent_correlation_active;
    if (worker->has_correlation) {
        agent_current_correlation = worker->correlation;
        agent_correlation_active = 1;
    }
    AgentLifecycleScope *lifecycle = worker->lifecycle;
    char attempt_buffer[384];
    const char *attempt_id = "";
    if (lifecycle != NULL && lifecycle->options != NULL
            && lifecycle->options->on_lifecycle != NULL) {
        attempt_id = agent_lifecycle_attempt_id(lifecycle,
            worker->job->action_id, "tool", attempt_buffer,
            sizeof(attempt_buffer));
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_TOOL_ATTEMPT,
            PRAXO_LIFECYCLE_START, worker->job->action_id, attempt_id, NULL);
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *arguments = px_parse(&arena, worker->job->arguments_json);
    PxValue *value = worker->options->invoke == NULL ? arguments
        : worker->options->invoke(&arena, worker->job->name, arguments,
            worker->options->ctx);
    if (lifecycle != NULL && lifecycle->options != NULL
            && lifecycle->options->on_lifecycle != NULL) {
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_TOOL_ATTEMPT,
            PRAXO_LIFECYCLE_END, worker->job->action_id, attempt_id, NULL);
    }
    const char *json = value == NULL ? "null" : px_stringify(&arena, value);
    size_t length = strlen(json);
    worker->job->result_json = malloc(length + 1);
    if (worker->job->result_json != NULL) {
        memcpy(worker->job->result_json, json, length + 1);
        worker->job->owns_result = 1;
    }
    px_arena_free(&arena);
    agent_current_correlation = previous;
    agent_correlation_active = previous_active;
    return NULL;
}
#endif

static const char *agent_run_impl(PxArena *arena,
        const PxAgentOptions *options, AgentLifecycleScope *lifecycle,
        PxValue *session_messages, const char *prompt,
        PxAgentResult *result) {
    result->output = "";
    result->steps = 0;
    result->input_tokens = 0;
    result->output_tokens = 0;
    if (options == NULL || options->generate == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (options->require_policy && options->authorize == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (options->require_tool_scope && options->allowed_tools_count == 0) {
        return "AGENT_INVALID_OPTIONS";
    }
    size_t entered = 0;
    for (size_t index = 0; index < options->middleware_count; index++) {
        const PxAgentMiddleware *middleware = &options->middleware[index];
        entered++;
        if (middleware->before_run == NULL) {
            continue;
        }
        const char *error = middleware->before_run(middleware->ctx);
        if (error != NULL) {
            const char *cleanup = agent_after_run(options, entered, error);
            if (cleanup != NULL && strcmp(cleanup, error) != 0) {
                agent_attach_secondary(cleanup);
            }
            return error;
        }
    }
    if (lifecycle != NULL) {
        lifecycle->started = 1;
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_RUN,
            PRAXO_LIFECYCLE_START, "", "", NULL);
    }
    const char *cancelled = agent_stop_code(options);
    if (cancelled != NULL) {
        const char *cleanup = agent_after_run(options, entered, cancelled);
        if (cleanup != NULL && strcmp(cleanup, cancelled) != 0) {
            agent_attach_secondary(cleanup);
        }
        return cancelled;
    }
    PxValue *messages = px_arr(arena);
    if (session_messages != NULL && session_messages->type == PX_ARR) {
        for (size_t index = 0; index < session_messages->as.array.len; index++) {
            px_arr_push(arena, messages, session_messages->as.array.items[index]);
        }
    }
    PxValue *user = px_obj(arena);
    px_obj_set(arena, user, "role", px_str(arena, "user"));
    px_obj_set(arena, user, "content", px_str(arena, prompt));
    px_arr_push(arena, messages, user);
    int limit = options->max_steps > 0 ? options->max_steps : 8;
    PxValue *advertised_tools = agent_advertised_tools(arena, options);
    PxValue *values_data = px_obj(arena);
    px_obj_set(arena, values_data, "prompt", px_str(arena, prompt));
    px_obj_set(arena, values_data, "messages", px_num(arena, (double)messages->as.array.len));
    const char *stream_error_code = agent_stream(options, "values", 0, values_data);
    if (stream_error_code != NULL) {
        return agent_fail_run(arena, options, entered, stream_error_code);
    }
    agent_emit(options, "run.started");
    for (int step = 1; step <= limit; step++) {
        cancelled = agent_stop_code(options);
        if (cancelled != NULL) {
            return agent_fail_run(arena, options, entered, cancelled);
        }
        char model_action[320];
        snprintf(model_action, sizeof(model_action), "%s:model:%d",
            lifecycle != NULL && lifecycle->run_id != NULL
                ? lifecycle->run_id : agent_correlation_run_id(), step);
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ACTION,
            PRAXO_LIFECYCLE_START, model_action, "", NULL);
        const char *model_denied = agent_lifecycle_authorize(options,
            lifecycle, model_action, "model.generate", "", "", NULL);
        if (model_denied != NULL) {
            agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ACTION,
                PRAXO_LIFECYCLE_END, model_action, "", model_denied);
            return agent_fail_run(arena, options, entered, model_denied);
        }
        cancelled = agent_stop_code(options);
        if (cancelled != NULL) {
            agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ACTION,
                PRAXO_LIFECYCLE_END, model_action, "", cancelled);
            return agent_fail_run(arena, options, entered, cancelled);
        }
        char model_attempt_buffer[384];
        const char *model_attempt_id = "";
        if (lifecycle != NULL && lifecycle->options != NULL
                && lifecycle->options->on_lifecycle != NULL) {
            model_attempt_id = agent_lifecycle_attempt_id(lifecycle,
                model_action, "model", model_attempt_buffer,
                sizeof(model_attempt_buffer));
            agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ATTEMPT,
                PRAXO_LIFECYCLE_START, model_action, model_attempt_id, NULL);
        }
        const char *stream_error = NULL;
        const char *(*on_delta)(const char *, void *) = options->on_delta;
        PxValue *response = agent_model_chain(options, 0, arena, messages,
            advertised_tools, on_delta, &stream_error);
        const char *attempt_error = NULL;
        if (px_execution_deadline_expired()) {
            attempt_error = "AGENT_DEADLINE_EXCEEDED";
        } else if (stream_error != NULL) {
            attempt_error = stream_error;
        } else if (response == NULL || response->type != PX_OBJ) {
            attempt_error = "MODEL_ERROR";
        }
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ATTEMPT,
            PRAXO_LIFECYCLE_END, model_action, model_attempt_id,
            attempt_error);
        if (attempt_error != NULL) {
            agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ACTION,
                PRAXO_LIFECYCLE_END, model_action, "", attempt_error);
            return agent_fail_run(arena, options, entered, attempt_error);
        }
        agent_lifecycle_emit(lifecycle, PRAXO_LIFECYCLE_MODEL_ACTION,
            PRAXO_LIFECYCLE_END, model_action, "", NULL);
        cancelled = agent_stop_code(options);
        if (cancelled != NULL) {
            return agent_fail_run(arena, options, entered, cancelled);
        }
        const char *content = px_get_str(response, "content");
        if (content == NULL) {
            content = "";
        }
        double input = px_get_num(response, "inputTokens", 0);
        double output = px_get_num(response, "outputTokens", 0);
        /* Reject non-finite or out-of-range counts before the integer cast
         * (casting NaN/inf/overflow to long is undefined behavior). */
        if (!isfinite(input) || !isfinite(output) || input < 0 || output < 0
                || input > (double)(LONG_MAX / 2)
                || output > (double)(LONG_MAX / 2)) {
            return agent_fail_run(arena, options, entered, "AGENT_INVALID_USAGE");
        }
        result->input_tokens += (long)input;
        result->output_tokens += (long)output;
        if (options->max_tokens > 0
                && result->input_tokens + result->output_tokens > options->max_tokens) {
            return agent_fail_run(arena, options, entered, "AGENT_MAX_TOKENS");
        }
        PxValue *calls = px_obj_get(response, "toolCalls");
        stream_error_code = agent_stream(options, "messages", step, response);
        if (stream_error_code != NULL) {
            return agent_fail_run(arena, options, entered, stream_error_code);
        }
        result->steps = step;
        if (calls == NULL || calls->type != PX_ARR || calls->as.array.len == 0) {
            PxValue *assistant = px_obj(arena);
            px_obj_set(arena, assistant, "role", px_str(arena, "assistant"));
            px_obj_set(arena, assistant, "content", px_str(arena, content));
            px_arr_push(arena, messages, assistant);
            cancelled = agent_stop_code(options);
            if (cancelled != NULL) {
                return agent_fail_run(arena, options, entered, cancelled);
            }
            const char *cleanup = agent_after_run(options, entered, NULL);
            if (cleanup != NULL) {
                agent_fail(arena, options, cleanup);
                return cleanup;
            }
            cancelled = agent_stop_code(options);
            if (cancelled != NULL) {
                agent_fail(arena, options, cancelled);
                return cancelled;
            }
            result->output = content;
            PxValue *checkpoint = px_obj(arena);
            px_obj_set(arena, checkpoint, "runId",
                px_str(arena, agent_correlation_run_id()));
            px_obj_set(arena, checkpoint, "output", px_str(arena, content));
            px_obj_set(arena, checkpoint, "steps", px_num(arena, (double)result->steps));
            px_obj_set(arena, checkpoint, "inputTokens", px_num(arena, (double)result->input_tokens));
            px_obj_set(arena, checkpoint, "outputTokens", px_num(arena, (double)result->output_tokens));
            stream_error_code = agent_stream(options, "checkpoint", result->steps, checkpoint);
            if (stream_error_code != NULL) {
                return stream_error_code;
            }
            const char *deliver_error = NULL;
            if (options->deliver_event != NULL) {
                deliver_error = options->deliver_event("run.completed",
                    options->ctx);
            } else if (options->emit != NULL) {
                options->emit("run.completed", options->ctx);
            }
            if (deliver_error != NULL) {
                return deliver_error;
            }
            cancelled = agent_stop_code(options);
            if (cancelled != NULL) {
                return cancelled;
            }
            return NULL;
        }
        size_t job_count = calls->as.array.len;
        CAgentJob *jobs = calloc(job_count, sizeof(CAgentJob));
        if (jobs == NULL) {
            return agent_fail_run(arena, options, entered, "AGENT_INTERNAL");
        }
        PxValue *effective_calls = px_arr(arena);
        for (size_t index = 0; index < job_count; index++) {
            cancelled = agent_stop_code(options);
            if (cancelled != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, cancelled);
            }
            PxValue *call = calls->as.array.items[index];
            snprintf(jobs[index].action_id, sizeof(jobs[index].action_id),
                "%s:tool:%d:%zu",
                lifecycle != NULL && lifecycle->run_id != NULL
                    ? lifecycle->run_id : agent_correlation_run_id(),
                step, index);
            if (call == NULL || call->type != PX_OBJ) {
                free(jobs);
                return agent_fail_run(arena, options, entered, "MODEL_ERROR");
            }
            const char *original_name = px_get_str(call, "name");
            const char *id = px_get_str(call, "id");
            PxValue *original_arguments = px_obj_get(call, "arguments");
            if (original_name == NULL || id == NULL || original_arguments == NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, "MODEL_ERROR");
            }
            if (!agent_tool_allowed(options, original_name)) {
                free(jobs);
                return agent_fail_run(arena, options, entered, "AGENT_TOOL_NOT_ALLOWED");
            }
            const char *denied = agent_lifecycle_authorize(options, lifecycle,
                jobs[index].action_id, "tool.invoke", "", original_name,
                original_arguments);
            if (denied != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, denied);
            }
            char *original_json = px_stringify(arena, original_arguments);
            const char *active_name = original_name;
            PxValue *active_arguments = original_arguments;
            for (size_t hook = 0; hook < options->middleware_count; hook++) {
                const PxAgentMiddleware *middleware = &options->middleware[hook];
                if (middleware->before_tool == NULL) {
                    continue;
                }
                PxValue *next = middleware->before_tool(arena, &active_name,
                    active_arguments, middleware->ctx);
                if (next != NULL) {
                    active_arguments = next;
                }
            }
            if (!agent_tool_allowed(options, active_name)) {
                free(jobs);
                return agent_fail_run(arena, options, entered, "AGENT_TOOL_NOT_ALLOWED");
            }
            int skip = 0;
            char *skip_json = NULL;
            const char *interrupt_error = agent_interrupt(arena, options,
                active_name, &active_arguments, &skip, &skip_json);
            if (interrupt_error != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, interrupt_error);
            }
            char *active_json = px_stringify(arena, active_arguments);
            PxValue *effective = px_obj(arena);
            px_obj_set(arena, effective, "id", px_str(arena, id));
            px_obj_set(arena, effective, "name", px_str(arena, active_name));
            px_obj_set(arena, effective, "arguments", active_arguments);
            px_arr_push(arena, effective_calls, effective);
            if (skip) {
                jobs[index].name = active_name;
                jobs[index].id = id;
                jobs[index].arguments_json = active_json;
                jobs[index].result_json = skip_json;
                jobs[index].owns_result = 0;
                jobs[index].skip = 1;
                continue;
            }
            if (strcmp(active_name, original_name) != 0
                    || strcmp(active_json, original_json) != 0) {
                denied = agent_lifecycle_authorize(options, lifecycle,
                    jobs[index].action_id, "tool.invoke", "", active_name,
                    active_arguments);
                if (denied != NULL) {
                    free(jobs);
                    return agent_fail_run(arena, options, entered, denied);
                }
            }
            cancelled = agent_stop_code(options);
            if (cancelled != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, cancelled);
            }
            agent_emit(options, "tool.call");
            PxValue *task_start = px_obj(arena);
            px_obj_set(arena, task_start, "status", px_str(arena, "start"));
            px_obj_set(arena, task_start, "name", px_str(arena, active_name));
            px_obj_set(arena, task_start, "arguments", active_arguments);
            stream_error_code = agent_stream(options, "tasks", step, task_start);
            if (stream_error_code != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, stream_error_code);
            }
            jobs[index].name = active_name;
            jobs[index].id = id;
            jobs[index].arguments_json = active_json;
            jobs[index].skip = 0;
        }
        PxValue *assistant = px_obj(arena);
        px_obj_set(arena, assistant, "role", px_str(arena, "assistant"));
        px_obj_set(arena, assistant, "content", px_str(arena, content));
        px_obj_set(arena, assistant, "toolCalls", effective_calls);
        px_arr_push(arena, messages, assistant);
        int workers = options->max_parallel_tools > 0
            ? options->max_parallel_tools : 1;
        if (options->on_tool_result != NULL || options->tool_error != NULL) {
            workers = 1;
        }
        const char *first_tool_error = NULL;
#if !defined(_WIN32)
        if (workers > 1 && job_count > 1) {
            for (size_t offset = 0; offset < job_count; offset += (size_t)workers) {
                size_t batch = job_count - offset < (size_t)workers
                    ? job_count - offset : (size_t)workers;
                pthread_t *threads = calloc(batch, sizeof(pthread_t));
                CWorker *contexts = calloc(batch, sizeof(CWorker));
                if (threads == NULL || contexts == NULL) {
                    free(threads);
                    free(contexts);
                    free(jobs);
                    return agent_fail_run(arena, options, entered, "AGENT_INTERNAL");
                }
                for (size_t item = 0; item < batch; item++) {
                    CAgentJob *job = &jobs[offset + item];
                    if (!job->skip) {
                        agent_lifecycle_emit(lifecycle,
                            PRAXO_LIFECYCLE_TOOL_ACTION,
                            PRAXO_LIFECYCLE_START, job->action_id, "", NULL);
                    }
                }
                for (size_t item = 0; item < batch; item++) {
                    contexts[item].options = options;
                    contexts[item].job = &jobs[offset + item];
                    contexts[item].correlation = agent_current_correlation;
                    contexts[item].has_correlation = agent_correlation_active;
                    contexts[item].lifecycle = lifecycle;
                    if (pthread_create(&threads[item], NULL, agent_worker,
                            &contexts[item]) != 0) {
                        agent_worker(&contexts[item]);
                        threads[item] = 0;
                    }
                }
                for (size_t item = 0; item < batch; item++) {
                    if (threads[item] != 0) {
                        pthread_join(threads[item], NULL);
                    }
                }
                const char *batch_error = px_execution_deadline_expired()
                    ? "AGENT_DEADLINE_EXCEEDED" : NULL;
                for (size_t item = 0; item < batch; item++) {
                    CAgentJob *job = &jobs[offset + item];
                    if (!job->skip) {
                        agent_lifecycle_emit(lifecycle,
                            PRAXO_LIFECYCLE_TOOL_ACTION,
                            PRAXO_LIFECYCLE_END, job->action_id, "",
                            batch_error);
                    }
                }
                free(threads);
                free(contexts);
            }
        } else
#endif
        {
            for (size_t index = 0; index < job_count; index++) {
                cancelled = agent_stop_code(options);
                if (cancelled != NULL) {
                    for (size_t clear = 0; clear < job_count; clear++) {
                        if (jobs[clear].owns_result) {
                            free(jobs[clear].result_json);
                        }
                    }
                    free(jobs);
                    return agent_fail_run(arena, options, entered, cancelled);
                }
                if (jobs[index].skip) {
                    if (options->on_tool_result != NULL) {
                        options->on_tool_result(jobs[index].id, jobs[index].name,
                            jobs[index].result_json, NULL,
                            options->tool_result_ctx);
                    }
                    continue;
                }
                agent_lifecycle_emit(lifecycle,
                    PRAXO_LIFECYCLE_TOOL_ACTION, PRAXO_LIFECYCLE_START,
                    jobs[index].action_id, "", NULL);
                char tool_attempt_buffer[384];
                const char *tool_attempt_id = "";
                if (lifecycle != NULL && lifecycle->options != NULL
                        && lifecycle->options->on_lifecycle != NULL) {
                    tool_attempt_id = agent_lifecycle_attempt_id(lifecycle,
                        jobs[index].action_id, "tool", tool_attempt_buffer,
                        sizeof(tool_attempt_buffer));
                    agent_lifecycle_emit(lifecycle,
                        PRAXO_LIFECYCLE_TOOL_ATTEMPT,
                        PRAXO_LIFECYCLE_START, jobs[index].action_id,
                        tool_attempt_id, NULL);
                }
                const char *tool_code = NULL;
                if (options->tool_error != NULL) {
                    PxValue *arguments = px_parse(arena,
                        jobs[index].arguments_json);
                    tool_code = options->tool_error(jobs[index].name,
                        arguments, options->ctx);
                }
                if (tool_code != NULL) {
                    jobs[index].result_json = NULL;
                    jobs[index].error = tool_code;
                    if (first_tool_error == NULL) {
                        first_tool_error = tool_code;
                    }
                } else if (options->invoke == NULL) {
                    jobs[index].result_json = jobs[index].arguments_json;
                } else {
                    PxValue *arguments = px_parse(arena,
                        jobs[index].arguments_json);
                    PxValue *value = options->invoke(arena, jobs[index].name,
                        arguments, options->ctx);
                    jobs[index].result_json = px_arena_strdup(arena,
                        value == NULL ? "null" : px_stringify(arena, value));
                }
                agent_lifecycle_emit(lifecycle,
                    PRAXO_LIFECYCLE_TOOL_ATTEMPT, PRAXO_LIFECYCLE_END,
                    jobs[index].action_id, tool_attempt_id, tool_code);
                agent_lifecycle_emit(lifecycle,
                    PRAXO_LIFECYCLE_TOOL_ACTION, PRAXO_LIFECYCLE_END,
                    jobs[index].action_id, "", tool_code);
                if (options->on_tool_result != NULL) {
                    options->on_tool_result(jobs[index].id, jobs[index].name,
                        jobs[index].result_json, jobs[index].error,
                        options->tool_result_ctx);
                }
            }
        }
        if (px_execution_deadline_expired()) {
            for (size_t clear = 0; clear < job_count; clear++) {
                if (jobs[clear].owns_result) {
                    free(jobs[clear].result_json);
                }
            }
            free(jobs);
            return agent_fail_run(arena, options, entered,
                "AGENT_DEADLINE_EXCEEDED");
        }
        for (size_t index = 0; index < job_count; index++) {
            PxValue *task_end = px_obj(arena);
            px_obj_set(arena, task_end, "status", px_str(arena, "end"));
            px_obj_set(arena, task_end, "name", px_str(arena, jobs[index].name));
            PxValue *result_value = jobs[index].result_json == NULL ? NULL
                : px_parse(arena, jobs[index].result_json);
            px_obj_set(arena, task_end, "result",
                result_value == NULL ? px_null(arena) : result_value);
            if (jobs[index].error != NULL) {
                px_obj_set(arena, task_end, "error", px_str(arena, jobs[index].error));
            }
            stream_error_code = agent_stream(options, "tasks", step, task_end);
            if (stream_error_code != NULL) {
                for (size_t clear = 0; clear < job_count; clear++) {
                    if (jobs[clear].owns_result) {
                        free(jobs[clear].result_json);
                    }
                }
                free(jobs);
                return agent_fail_run(arena, options, entered,
                    first_tool_error != NULL ? first_tool_error : stream_error_code);
            }
        }
        if (first_tool_error != NULL) {
            for (size_t clear = 0; clear < job_count; clear++) {
                if (jobs[clear].owns_result) {
                    free(jobs[clear].result_json);
                }
            }
            free(jobs);
            return agent_fail_run(arena, options, entered, first_tool_error);
        }
        for (size_t index = 0; index < job_count; index++) {
            PxValue *message = px_obj(arena);
            px_obj_set(arena, message, "role", px_str(arena, "tool"));
            px_obj_set(arena, message, "toolId", px_str(arena, jobs[index].id));
            px_obj_set(arena, message, "content",
                px_str(arena, jobs[index].result_json == NULL
                    ? "null" : jobs[index].result_json));
            px_arr_push(arena, messages, message);
            if (jobs[index].owns_result) {
                free(jobs[index].result_json);
            }
            PxValue *update = px_obj(arena);
            px_obj_set(arena, update, "messages", px_num(arena, (double)messages->as.array.len));
            px_obj_set(arena, update, "tool", px_str(arena, jobs[index].name));
            stream_error_code = agent_stream(options, "updates", step, update);
            if (stream_error_code != NULL) {
                free(jobs);
                return agent_fail_run(arena, options, entered, stream_error_code);
            }
        }
        free(jobs);
    }
    return agent_fail_run(arena, options, entered, "AGENT_MAX_STEPS");
}

static void agent_record_outcome(PxArena *arena, const PxAgentOptions *options,
        PxAgentResult *result, const char *code) {
    if (options == NULL || options->outcome_ledger == NULL
            || options->outcome_ledger->record_outcome == NULL) {
        return;
    }
    PxOutcomeRecord record = {
        .run_id = agent_correlation_run_id(),
        .session_id = agent_correlation_session_id(),
        .state = "failed",
        .reason = "EXECUTION_INTERNAL",
        .effect_certainty = "unknown",
        .retry_authorized = false,
    };
    if (code == NULL) {
        record.state = "succeeded";
        record.reason = "OK";
    } else if (strcmp(code, "AGENT_CANCELLED") == 0) {
        record.state = "cancelled";
        record.reason = "AGENT_CANCELLED";
    } else if (strcmp(code, "AGENT_DEADLINE_EXCEEDED") == 0) {
        record.state = "failed";
        record.reason = "AGENT_DEADLINE_EXCEEDED";
    } else {
        PxCandidateFailure failure;
        px_candidate_failure_init(&failure);
        px_candidate_classify(code, "run.execute", &failure);
        if (failure.code != NULL) {
            record.reason = failure.code;
        } else {
            record.reason = code;
        }
    }
    const char *ledger_error = NULL;
    if (!options->outcome_ledger->record_outcome(
            options->outcome_ledger->ctx, &record, &ledger_error)) {
        if (ledger_error == NULL) {
            ledger_error = "OUTCOME_LEDGER_FAILED";
        }
        px_execution_attach_secondary(arena, result, ledger_error);
    }
}

static const char *agent_new_run_id(PxArena *arena) {
    static atomic_uint_fast64_t sequence = 0;
    unsigned long long next = atomic_fetch_add_explicit(&sequence, 1,
        memory_order_relaxed) + 1;
    char buffer[96];
    snprintf(buffer, sizeof(buffer), "run-%lld-%llu",
        (long long)px_now_ns(), next);
    return px_arena_strdup(arena, buffer);
}

const char *px_agent_run(PxArena *arena, const PxAgentOptions *options,
        PxValue *session_messages, const char *prompt, PxAgentResult *result) {
    if (result != NULL) {
        result->output = "";
        result->steps = 0;
        result->input_tokens = 0;
        result->output_tokens = 0;
        result->secondary_errors = NULL;
        result->secondary_error_count = 0;
        result->run_id = "";
    }
    if (result == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    const char *run_id = agent_new_run_id(arena);
    result->run_id = run_id;
    PxExecutionCorrelation previous_correlation = agent_current_correlation;
    int previous_correlation_active = agent_correlation_active;
    const char *session_id = options != NULL && options->session_id != NULL
        ? options->session_id : "";
    PxExecutionCorrelation next_correlation = {
        .run_id = run_id,
        .root_run_id = run_id,
        .parent_run_id = "",
        .session_id = session_id,
    };
    if (previous_correlation_active && previous_correlation.run_id != NULL
            && previous_correlation.run_id[0] != '\0') {
        next_correlation.root_run_id =
            previous_correlation.root_run_id != NULL
                && previous_correlation.root_run_id[0] != '\0'
            ? previous_correlation.root_run_id
            : previous_correlation.run_id;
        next_correlation.parent_run_id = previous_correlation.run_id;
    }
    agent_current_correlation = next_correlation;
    agent_correlation_active = 1;
    AgentLifecycleScope lifecycle = {
        .options = options,
        .run_id = next_correlation.run_id,
        .root_run_id = next_correlation.root_run_id,
        .parent_run_id = next_correlation.parent_run_id,
        .session_id = next_correlation.session_id,
        .sequence = 0,
        .started = 0,
    };
    if (options != NULL && options->deadline_provided
            && options->deadline_ms <= 0) {
        const char *code = "AGENT_DEADLINE_EXCEEDED";
        agent_record_outcome(arena, options, result, code);
        agent_current_correlation = previous_correlation;
        agent_correlation_active = previous_correlation_active;
        return code;
    }
    PxExecutionDeadlineScope scope;
    bool entered_deadline = false;
    if (options != NULL && options->deadline_provided) {
        entered_deadline = px_execution_deadline_enter(&scope,
            options->deadline_ms);
    }
    PxArena *previous_arena = agent_current_arena;
    PxAgentResult *previous_result = agent_current_result;
    agent_current_arena = arena;
    agent_current_result = result;
    const char *code = agent_run_impl(arena, options, &lifecycle,
        session_messages, prompt, result);
    agent_current_arena = previous_arena;
    agent_current_result = previous_result;
    if (entered_deadline) {
        px_execution_deadline_leave(&scope);
    }
    agent_record_outcome(arena, options, result, code);
    if (lifecycle.started) {
        agent_lifecycle_emit(&lifecycle, PRAXO_LIFECYCLE_RUN,
            PRAXO_LIFECYCLE_END, "", "", code);
    }
    agent_current_correlation = previous_correlation;
    agent_correlation_active = previous_correlation_active;
    return code;
}
