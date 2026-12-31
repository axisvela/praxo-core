struct ToolOutcome
    call::ToolCall
    value::Any
    message::Union{Nothing,Message}
    error::Union{Nothing,Any}
end

function ensure_not_cancelled(cancellation)
    cancellation_requested(cancellation) || return nothing
    throw(ExecutionFailure("AGENT_CANCELLED", "lifecycle", "run.execute"))
end

function first_outcome_error(outcomes::Vector{ToolOutcome})
    for outcome in outcomes
        outcome.error === nothing || return outcome.error
    end
    nothing
end

function effective_assistant_message(proposal::Message, outcomes::Vector{ToolOutcome})
    Message(proposal.role, proposal.content, copy(proposal.content_blocks),
            ToolCall[outcome.call for outcome in outcomes], proposal.tool_id)
end

function notify_tool_result(handler, outcome::ToolOutcome)
    handler === nothing && return nothing
    try
        Boundary.call("hook.invoke") do
            handler(outcome.call, outcome.value, outcome.error)
        end
    catch
    end
    nothing
end

function execute(prepared::Prepared, session::Session, prompt::String)
    deadline = prepared.agent.options.deadline_ms
    if deadline === nothing
        return _execute(prepared, session, prompt)
    end
    deadline isa Real && isfinite(deadline) ||
        throw(Boundary.classify(PraxoError("AGENT_INVALID_OPTIONS",
            "agent: deadline must be finite"), "run.validate"))
    if deadline <= 0
        failure = Boundary.classify(PraxoError("AGENT_DEADLINE_EXCEEDED",
            "agent: execution deadline exceeded"), "run.execute")
        ledger = prepared.agent.options.outcome_ledger
        if ledger !== nothing
            record = outcome_record("run-precheck", session.id, "failed",
                                    "AGENT_DEADLINE_EXCEEDED")
            try
                record_outcome!(ledger, record)
            catch ledger_error
                attach_secondary!(failure, ledger_error)
            end
        end
        throw(failure)
    end
    return with_deadline(() -> _execute(prepared, session, prompt), deadline)
end

function ensure_deadline()
    deadline_expired() &&
        throw(PraxoError("AGENT_DEADLINE_EXCEEDED",
                         "agent: execution deadline exceeded"))
    nothing
end

function record_candidate_outcome(options::AgentOptions, run_id::String,
                                  session_id::String, state::String,
                                  reason::String, primary, result)
    ledger = options.outcome_ledger
    ledger === nothing && return nothing
    record = outcome_record(run_id, session_id, state, reason)
    try
        record_outcome!(ledger, record)
    catch ledger_error
        if primary !== nothing
            attach_secondary!(primary, ledger_error)
        elseif result !== nothing
            push!(result.secondary_errors, ledger_error)
        end
    end
    nothing
end

function _execute(prepared::Prepared, session::Session, prompt::String)
    agent = prepared.agent
    options = agent.options
    cancellation = prepared.cancellation
    max_steps = options.max_steps > 0 ? options.max_steps : 8
    sequence = Base.Threads.atomic_add!(AgentRuntime._RUN_SEQUENCE, 1)
    run_id = "run-$(time_ns())-$(sequence)"
    correlation = _run_correlation(run_id, session.id)
    return _with_execution_correlation(correlation) do
    lifecycle = agent.options.lifecycle
    attempt_counter = 0
    run_lifecycle_finished = false
    run_lifecycle = function(phase, error=nothing)
        lifecycle === nothing && return
        run_lifecycle_finished && return
        phase == "end" && (run_lifecycle_finished = true)
        Lifecycle.lifecycle_observe(lifecycle, Lifecycle.lifecycle_event("run", phase;
            run_id=correlation.run_id, root_run_id=correlation.root_run_id,
            parent_run_id=correlation.parent_run_id, session_id=correlation.session_id,
            error=error))
    end
    messages = copy(session.messages)
    isempty(agent.system_prompt) ||
        pushfirst!(messages, Message(Roles.SYSTEM, agent.system_prompt))
    push!(messages, Message(Roles.USER, prompt))
    usage = Usage()
    entered = false
    after_run_invoked = false
    terminal_attempted = false
    try
        Boundary.call("middleware.invoke") do
            AgentRuntime.before_run!(agent, RunState(run_id, prompt))
        end
        entered = true
        run_lifecycle("start")
        AgentRuntime.emit_stream(agent, run_id, session.id, STREAM_VALUES, 0,
            Dict{String,Any}("prompt" => prompt, "messages" => length(messages)))
        AgentRuntime.emit_event(agent, "run.started", session.id, run_id, nothing)
        for step in 1:max_steps
            model_action_id = "$(run_id):model:$(step)"
            response = Lifecycle.lifecycle_span(lifecycle, "modelAction",
                model_action_id, "", "model.generate", correlation, () -> begin
                ensure_not_cancelled(cancellation)
                ensure_deadline()
                Boundary.call("policy.authorize") do
                    AgentRuntime.authorize(agent, Action("model.generate", session.id);
                                           action_id=model_action_id)
                end
                messages = Boundary.call("context.prepare") do
                    AgentRuntime.compact(agent, messages)
                end
                request = Request(messages, copy(prepared.specs), options.tool_choice,
                                  options.response_format, 0.0)
                call = ModelCall(run_id, session.id, request)
                Boundary.call("middleware.invoke"; also=["model.generate", "model.stream"]) do
                    AgentRuntime.before_model!(agent, call)
                end
                attempt_counter += 1
                attempt_id = "$(model_action_id):model:$(attempt_counter)"
                result_value = Lifecycle.lifecycle_span(lifecycle, "modelAttempt",
                    model_action_id, attempt_id, "model.generate", correlation, () -> begin
                    if call.skip
                        call.response === nothing &&
                            throw(PraxoError("AGENT_MIDDLEWARE",
                                "agent: skipped without response"))
                        call.response
                    elseif options.on_delta === nothing
                        Boundary.call("model.generate") do
                            validate_response(AgentRuntime.generate_chain(agent, call.request))
                        end
                    else
                        stream_response(agent, call.request)
                    end
                end)
                ensure_deadline()
                Boundary.call("middleware.invoke"; also=["model.generate", "model.stream"]) do
                    AgentRuntime.after_model!(agent, call, result_value)
                end
                result_value
            end)
            AgentRuntime.emit_stream(agent, run_id, session.id, STREAM_MESSAGES,
                                     step, response.message)
            usage = plus(usage, response.usage)
            if options.max_tokens > 0 &&
               usage.input_tokens + usage.output_tokens > options.max_tokens
                throw(PraxoError("AGENT_MAX_TOKENS", "agent: token budget exceeded"))
            end
            if isempty(response.message.tool_calls)
                result = RunResult(run_id, something(response.message.content, ""),
                                   step, usage)
                after_run_invoked = true
                Boundary.call("middleware.invoke") do
                    AgentRuntime.after_run!(agent, result, nothing)
                end
                ensure_not_cancelled(cancellation)
                AgentRuntime.emit_stream(agent, run_id, session.id,
                                         STREAM_CHECKPOINT, result.steps, result)
                terminal_commit(cancellation)
                terminal_attempted = true
                AgentRuntime.emit_event(agent, "run.completed", session.id, run_id,
                                        nothing)
                record_candidate_outcome(options, run_id, session.id,
                                         "succeeded", "OK", nothing, result)
                run_lifecycle("end")
                return result
            end
            outcomes = ToolOutcome[]
            for (tool_index, tool_call) in enumerate(response.message.tool_calls)
                ensure_deadline()
                outcome = invoke_tool(prepared, agent, tool_call, run_id,
                                      session.id, step, tool_index)
                ensure_deadline()
                push!(outcomes, outcome)
            end
            push!(messages, effective_assistant_message(response.message, outcomes))
            first_error = nothing
            for outcome in outcomes
                task_data = Dict{String,Any}("status" => "end",
                                             "name" => outcome.call.name,
                                             "result" => outcome.value)
                outcome.error === nothing ||
                    (task_data["error"] = sprint(showerror, outcome.error))
                try
                    AgentRuntime.emit_stream(agent, run_id, session.id,
                                             STREAM_TASKS, step, task_data)
                catch stream_error
                    first_error === nothing || throw(first_error)
                    throw(stream_error)
                end
                notify_tool_result(prepared.on_tool_result, outcome)
                if outcome.error !== nothing
                    first_error === nothing && (first_error = outcome.error)
                    continue
                end
                first_error === nothing || continue
                outcome.message === nothing && continue
                push!(messages, outcome.message)
                AgentRuntime.emit_stream(agent, run_id, session.id,
                                         STREAM_UPDATES, step,
                                         Dict{String,Any}(
                                             "messages" => length(messages),
                                             "tool" => outcome.call.name))
            end
            first_error === nothing || throw(first_error)
        end
        throw(PraxoError("AGENT_MAX_STEPS", "agent: maximum steps exceeded"))
    catch error
        primary = Boundary.classify(error, "run.execute")
        if deadline_expired() &&
                primary.code in ("AGENT_CANCELLED", "AGENT_ABORTED")
            deadline_failure = Boundary.classify(PraxoError("AGENT_DEADLINE_EXCEEDED",
                "agent: execution deadline exceeded"), "run.execute")
            attach_secondary!(deadline_failure, primary)
            primary = deadline_failure
        end
        if entered && !after_run_invoked
            try
                Boundary.call("middleware.invoke") do
                    AgentRuntime.after_run!(agent, nothing, primary)
                end
            catch cleanup_error
                attach_secondary!(primary, cleanup_error)
            end
        end
        if entered && !terminal_attempted
            if primary.code == "AGENT_CANCELLED"
                try
                    AgentRuntime.emit_stream(
                        agent, run_id, session.id, STREAM_VALUES, 0,
                        Dict{String,Any}("status" => "cancelled",
                                         "reason" => "AGENT_CANCELLED"))
                catch stream_error
                    attach_secondary!(primary, stream_error)
                end
            end
            try
                AgentRuntime.emit_event(agent, "run.failed", session.id, run_id,
                                        Boundary.projection(primary))
            catch report_error
                attach_secondary!(primary, report_error)
            end
        end
        state = primary.code in ("AGENT_CANCELLED", "AGENT_ABORTED") ? "cancelled" : "failed"
        reason = primary.code in ("AGENT_CANCELLED", "AGENT_ABORTED") ? "AGENT_CANCELLED" :
                 (isempty(primary.code) ? "EXECUTION_INTERNAL" : primary.code)
        record_candidate_outcome(options, run_id, session.id, state, reason,
                                 primary, nothing)
        run_lifecycle("end", primary)
        throw(primary)
    end
    end
end

function validate_response(value)
    value isa Response ||
        throw(PraxoError("MODEL_RESPONSE", "agent: invalid model response"))
    value
end

function streaming_supported(model::AbstractModel)
    generic = which(AgentRuntime.generate_stream,
                    Tuple{AbstractModel, Request, Function})
    specific = which(AgentRuntime.generate_stream,
                     Tuple{typeof(model), Request, Function})
    specific !== generic
end

function stream_response(agent::Agent, request::Request)
    Boundary.call("model.stream") do
        streaming_supported(agent.options.model) ||
            throw(PraxoError("MODEL_OPERATION_UNSUPPORTED",
                "agent: streaming is unsupported"))
        validate_response(AgentRuntime.generate_chain_stream(agent, request,
                                                             agent.options.on_delta))
    end
end

function invoke_tool(prepared::Prepared, agent::Agent, call::ToolCall,
                     run_id::String, session_id::String, step::Integer=0,
                     tool_index::Integer=0)
    working = ToolCall(call.id, call.name, deepcopy(call.arguments))
    original_name = working.name
    original_arguments = deepcopy(working.arguments)
    tool_action_id = "$(run_id):tool:$(step):$(tool_index)"
    lifecycle = agent.options.lifecycle
    ensure_scope(prepared, original_name)
    Boundary.call("policy.authorize") do
        AgentRuntime.authorize(agent, Action("tool.invoke", session_id, original_name,
                                             original_arguments);
                               action_id=tool_action_id)
    end
    context = ToolCallContext(run_id, session_id, working)
    Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
        AgentRuntime.before_tool!(agent, context)
    end
    if context.skip
        return finish_tool(agent, context, context.result, context.error,
                           context.call.id, step)
    end
    outcome = Boundary.call("approval.decide") do
        AgentRuntime.apply_interrupt(agent, context.call, run_id, session_id)
    end
    if outcome.skip
        context.call = outcome.call
        return finish_tool(agent, context, outcome.response, nothing,
                           outcome.call.id, step)
    end
    active = outcome.call
    context.call = active
    ensure_scope(prepared, active.name)
    if outcome.edited || active.name != original_name ||
       !Json.equals(active.arguments, original_arguments)
        Boundary.call("policy.authorize") do
            AgentRuntime.authorize(agent, Action("tool.invoke", session_id, active.name,
                                                 active.arguments);
                                   action_id=tool_action_id)
        end
    end
    tool = resolve_tool(prepared, active.name)
    AgentRuntime.emit_event(agent, "tool.call", session_id, run_id,
                            Dict{String,Any}("name" => active.name,
                                             "arguments" => active.arguments))
    AgentRuntime.emit_stream(agent, run_id, session_id, STREAM_TASKS, step,
                             Dict{String,Any}("status" => "start",
                                              "name" => active.name,
                                              "arguments" => active.arguments))
    value = nothing
    caught = nothing
    try
        value = Lifecycle.lifecycle_span(lifecycle, "toolAction",
            tool_action_id, "", "tool.invoke", current_correlation(), () -> begin
            attempt_id = "$(tool_action_id):tool:$(time_ns())"
            Lifecycle.lifecycle_span(lifecycle, "toolAttempt",
                tool_action_id, attempt_id, "tool.invoke", current_correlation(),
                () -> Boundary.call("tool.invoke") do
                    AgentRuntime.invoke(tool, active.arguments)
                end)
        end)
    catch exception
        caught = exception
    end
    caught === nothing &&
        return finish_tool(agent, context, value, nothing, active.id, step)
    proxy = caught isa PraxoError ? caught :
        PraxoError(caught isa ExecutionFailure ? caught.code : "TOOL_INVOCATION_FAILED",
                   "agent: tool invocation failed")
    result = ToolResult(nothing, proxy)
    try
        Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
            AgentRuntime.after_tool!(agent, context, result)
        end
    catch
    end
    ToolOutcome(active, nothing, nothing, caught)
end

function finish_tool(agent::Agent, context::ToolCallContext, value, error,
                     tool_id::String, step::Integer=0)
    result = ToolResult(value, error)
    Boundary.call("middleware.invoke"; also=["tool.invoke"]) do
        AgentRuntime.after_tool!(agent, context, result)
    end
    if result.error !== nothing
        return ToolOutcome(context.call, result.value, nothing, result.error)
    end
    text = try
        Boundary.call("tool.result") do
            Json.stringify(result.value)
        end
    catch caught
        return ToolOutcome(context.call, result.value, nothing, caught)
    end
    ToolOutcome(context.call, result.value,
                Message(Roles.TOOL, text, ContentBlock[], ToolCall[], tool_id), nothing)
end

function ensure_scope(prepared::Prepared, name::String)
    name in prepared.scope ||
        throw(PraxoError("AGENT_TOOL_NOT_ALLOWED",
            "agent: tool $(name) is not allowed"))
end

function resolve_tool(prepared::Prepared, name::String)
    Boundary.call("tool.resolve") do
        haskey(prepared.tools, name) ? prepared.tools[name] :
            throw(PraxoError("TOOL_NOT_FOUND", "agent: tool $(name) is not registered"))
    end
end
