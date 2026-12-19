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
    PxArena arena;
    px_arena_init(&arena);
    PxValue *arguments = px_parse(&arena, worker->job->arguments_json);
    PxValue *value = worker->options->invoke == NULL ? arguments
        : worker->options->invoke(&arena, worker->job->name, arguments,
            worker->options->ctx);
    const char *json = value == NULL ? "null" : px_stringify(&arena, value);
    size_t length = strlen(json);
    worker->job->result_json = malloc(length + 1);
    if (worker->job->result_json != NULL) {
        memcpy(worker->job->result_json, json, length + 1);
        worker->job->owns_result = 1;
    }
    px_arena_free(&arena);
    return NULL;
}
#endif

const char *px_agent_run(PxArena *arena, const PxAgentOptions *options,
        PxValue *session_messages, const char *prompt, PxAgentResult *result) {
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
            (void)agent_after_run(options, entered, error);
            return error;
        }
    }
    const char *cancelled = agent_cancel_code(options);
    if (cancelled != NULL) {
        (void)agent_after_run(options, entered, cancelled);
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
    agent_emit(options, "run.started");
    for (int step = 1; step <= limit; step++) {
        cancelled = agent_cancel_code(options);
        if (cancelled != NULL) {
            return agent_fail_run(options, entered, cancelled);
        }
        const char *model_denied = agent_authorize(options, "model.generate",
            "", "", NULL);
        if (model_denied != NULL) {
            return agent_fail_run(options, entered, model_denied);
        }
        const char *stream_error = NULL;
        const char *(*on_delta)(const char *, void *) = options->on_delta;
        PxValue *response = agent_model_chain(options, 0, arena, messages,
            advertised_tools, on_delta, &stream_error);
        if (stream_error != NULL) {
            return agent_fail_run(options, entered, stream_error);
        }
        if (response == NULL || response->type != PX_OBJ) {
            return agent_fail_run(options, entered, "MODEL_ERROR");
        }
        cancelled = agent_cancel_code(options);
        if (cancelled != NULL) {
            return agent_fail_run(options, entered, cancelled);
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
            return agent_fail_run(options, entered, "AGENT_INVALID_USAGE");
        }
        result->input_tokens += (long)input;
        result->output_tokens += (long)output;
        if (options->max_tokens > 0
                && result->input_tokens + result->output_tokens > options->max_tokens) {
            return agent_fail_run(options, entered, "AGENT_MAX_TOKENS");
        }
        PxValue *calls = px_obj_get(response, "toolCalls");
        result->steps = step;
        if (calls == NULL || calls->type != PX_ARR || calls->as.array.len == 0) {
            PxValue *assistant = px_obj(arena);
            px_obj_set(arena, assistant, "role", px_str(arena, "assistant"));
            px_obj_set(arena, assistant, "content", px_str(arena, content));
            px_arr_push(arena, messages, assistant);
            cancelled = agent_cancel_code(options);
            if (cancelled != NULL) {
                return agent_fail_run(options, entered, cancelled);
            }
            const char *cleanup = agent_after_run(options, entered, NULL);
            if (cleanup != NULL) {
                agent_fail(options, cleanup);
                return cleanup;
            }
            cancelled = agent_cancel_code(options);
            if (cancelled != NULL) {
                agent_fail(options, cancelled);
                return cancelled;
            }
            result->output = content;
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
            cancelled = agent_cancel_code(options);
            if (cancelled != NULL) {
                return cancelled;
            }
            return NULL;
        }
        size_t job_count = calls->as.array.len;
        CAgentJob *jobs = calloc(job_count, sizeof(CAgentJob));
        if (jobs == NULL) {
            return agent_fail_run(options, entered, "AGENT_INTERNAL");
        }
        PxValue *effective_calls = px_arr(arena);
        for (size_t index = 0; index < job_count; index++) {
            cancelled = agent_cancel_code(options);
            if (cancelled != NULL) {
                free(jobs);
                return agent_fail_run(options, entered, cancelled);
            }
            PxValue *call = calls->as.array.items[index];
            if (call == NULL || call->type != PX_OBJ) {
                free(jobs);
                return agent_fail_run(options, entered, "MODEL_ERROR");
            }
            const char *original_name = px_get_str(call, "name");
            const char *id = px_get_str(call, "id");
            PxValue *original_arguments = px_obj_get(call, "arguments");
            if (original_name == NULL || id == NULL || original_arguments == NULL) {
                free(jobs);
                return agent_fail_run(options, entered, "MODEL_ERROR");
            }
            if (!agent_tool_allowed(options, original_name)) {
                free(jobs);
                return agent_fail_run(options, entered, "AGENT_TOOL_NOT_ALLOWED");
            }
            const char *denied = agent_authorize(options, "tool.invoke", "",
                original_name, original_arguments);
            if (denied != NULL) {
                free(jobs);
                return agent_fail_run(options, entered, denied);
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
                return agent_fail_run(options, entered, "AGENT_TOOL_NOT_ALLOWED");
            }
            int skip = 0;
            char *skip_json = NULL;
            const char *interrupt_error = agent_interrupt(arena, options,
                active_name, &active_arguments, &skip, &skip_json);
            if (interrupt_error != NULL) {
                free(jobs);
                return agent_fail_run(options, entered, interrupt_error);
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
                denied = agent_authorize(options, "tool.invoke", "",
                    active_name, active_arguments);
                if (denied != NULL) {
                    free(jobs);
                    return agent_fail_run(options, entered, denied);
                }
            }
            cancelled = agent_cancel_code(options);
            if (cancelled != NULL) {
                free(jobs);
                return agent_fail_run(options, entered, cancelled);
            }
            agent_emit(options, "tool.call");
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
                    return agent_fail_run(options, entered, "AGENT_INTERNAL");
                }
                for (size_t item = 0; item < batch; item++) {
                    contexts[item].options = options;
                    contexts[item].job = &jobs[offset + item];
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
                free(threads);
                free(contexts);
            }
        } else
#endif
        {
            for (size_t index = 0; index < job_count; index++) {
                cancelled = agent_cancel_code(options);
                if (cancelled != NULL) {
                    for (size_t clear = 0; clear < job_count; clear++) {
                        if (jobs[clear].owns_result) {
                            free(jobs[clear].result_json);
                        }
                    }
                    free(jobs);
                    return agent_fail_run(options, entered, cancelled);
                }
                if (jobs[index].skip) {
                    if (options->on_tool_result != NULL) {
                        options->on_tool_result(jobs[index].id, jobs[index].name,
                            jobs[index].result_json, NULL,
                            options->tool_result_ctx);
                    }
                    continue;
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
                if (options->on_tool_result != NULL) {
                    options->on_tool_result(jobs[index].id, jobs[index].name,
                        jobs[index].result_json, jobs[index].error,
                        options->tool_result_ctx);
                }
            }
        }
        if (first_tool_error != NULL) {
            for (size_t clear = 0; clear < job_count; clear++) {
                if (jobs[clear].owns_result) {
                    free(jobs[clear].result_json);
                }
            }
            free(jobs);
            return agent_fail_run(options, entered, first_tool_error);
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
        }
        free(jobs);
    }
    return agent_fail_run(options, entered, "AGENT_MAX_STEPS");
}
