struct DelegationJob
    model::AbstractModel
    session::Session
    prompt::String
    policy::Any
    interrupt_on::Set{String}
    on_interrupt_decision::Any
    on_interrupt::Any
end

struct DelegationTask
    manager::DelegationManager
    parent::NodeHandle
    handle::NodeHandle
end

struct TaskOutcome
    state::Symbol
    result::Any
    error::Any
end

function _delegation_error_code(outcome::String, unit::String)
    outcome == "budget-denied" &&
        return unit == "modelCalls" ? "AGENT_MODEL_CALL_LIMIT" :
               unit == "toolCalls" ? "AGENT_TOOL_CALL_LIMIT" :
               "AGENT_INVALID_OPTIONS"
    outcome == "scope-denied" &&
        return unit == "toolCalls" ? "AGENT_TOOL_NOT_ALLOWED" :
               "AGENT_INVALID_OPTIONS"
    outcome == "policy-denied" && return "AGENT_POLICY_DENIED"
    outcome == "policy-error" && return "AGENT_POLICY_FAILED"
    outcome == "cancelled" && return "AGENT_CANCELLED"
    "AGENT_INVALID_OPTIONS"
end

struct DelegationPolicy <: AbstractPolicy
    manager::DelegationManager
    handle::NodeHandle
end

function authorize(policy::DelegationPolicy, action::Action)
    unit = action.kind == "model.generate" ? "modelCalls" :
           action.kind == "tool.invoke" ? "toolCalls" : ""
    unit == "" && return Decision(true, "")
    outcome = lock(policy.manager.lock) do
        node = _node_from_handle(policy.manager, policy.handle)
        node === nothing && return "parent-denied"
        _authorize_node_locked(policy.manager, policy.handle.id, unit,
                               action.tool_name, action.arguments)
    end
    outcome == "allowed" ||
        throw(PraxoError(_delegation_error_code(outcome, unit),
            "governed delegation $(outcome)"))
    Decision(true, "")
end

struct BudgetModel <: AbstractModel
    manager::DelegationManager
    handle::NodeHandle
    inner::AbstractModel
end

function generate(model::BudgetModel, request::Request)
    outcome = call(model.manager, model.handle, "modelCalls")
    outcome == "dispatched" ||
        throw(PraxoError(_delegation_error_code(outcome, "modelCalls"),
            "governed delegation $(outcome)"))
    generate(model.inner, request)
end

struct BudgetTool <: AbstractTool
    manager::DelegationManager
    handle::NodeHandle
    inner::AbstractTool
    session_id::String
end

tool_name(tool::BudgetTool) = tool_name(tool.inner)
tool_description(tool::BudgetTool) = tool_description(tool.inner)
tool_parameters(tool::BudgetTool) = tool_parameters(tool.inner)
tool_risk(tool::BudgetTool) = tool_risk(tool.inner)

function invoke(tool::BudgetTool, arguments::Dict{String,Any})
    outcome = call(tool.manager, tool.handle, "toolCalls",
                   tool_name(tool.inner); arguments=arguments)
    outcome == "dispatched" ||
        throw(PraxoError(_delegation_error_code(outcome, "toolCalls"),
            "governed delegation $(outcome)"))
    invoke(tool.inner, deepcopy(arguments))
end

function _node_cancelled(manager::DelegationManager, handle::NodeHandle)
    lock(manager.lock) do
        node = _node_from_handle(manager, handle)
        node === nothing || node.cancelled
    end
end

function _run_child_agent(manager::DelegationManager, handle::NodeHandle,
                          job::DelegationJob)
    tools = String[]
    tool_map = Dict{String,AbstractTool}()
    lock(manager.lock) do
        node = _node_from_handle(manager, handle)
        node === nothing &&
            throw(PraxoError("AGENT_INVALID_OPTIONS",
                "governed delegation parent-denied"))
        tools = sort!(collect(node.tools))
        for name in tools
            haskey(manager.registry, name) &&
                (tool_map[name] = manager.registry[name])
        end
    end
    registry = ToolRegistry()
    for name in sort!(collect(keys(tool_map)))
        tool = tool_map[name]
        registry.tools[name] = BudgetTool(manager, handle, tool,
                                          job.session.id)
    end
    base = AgentOptions(BudgetModel(manager, handle, job.model))
    base.tools = registry
    base.policy = DelegationPolicy(manager, handle)
    base.allowed_tools = copy(tools)
    base.max_steps = 8
    base.interrupt_on = copy(job.interrupt_on)
    base.on_interrupt_decision = job.on_interrupt_decision
    base.on_interrupt = job.on_interrupt
    options = Candidate.Options(base; scope=copy(tools),
        cancellation=() -> _node_cancelled(manager, handle))
    Candidate.run(Candidate.Runner(options), job.session, job.prompt)
end

function _schedule_locked(manager::DelegationManager)
    while !manager.paused && manager.active < manager.workers &&
          !isempty(manager.queue)
        handle = popfirst!(manager.queue)
        job = pop!(manager.jobs, handle.id, nothing)
        node = get(manager.nodes, handle.id, nothing)
        node === nothing && continue
        if node.cancelled || job === nothing
            if !(node.status in (:completed, :failed))
                node.status = :cancelled
                node.result = nothing
                node.error = nothing
            end
            continue
        end
        manager.active += 1
        node.status = :running
        Threads.@spawn _worker_finish!(manager, handle, job)
    end
    nothing
end

function _worker_finish!(manager::DelegationManager, handle::NodeHandle,
                         job::DelegationJob)
    result = nothing
    failure = nothing
    try
        result = _run_child_agent(manager, handle, job)
    catch error
        failure = error
    end
    lock(manager.lock) do
        node = manager.nodes[handle.id]
        if !(node.status in (:completed, :failed))
            if node.cancelled
                node.status = :cancelled
                node.result = nothing
                node.error = nothing
            elseif failure === nothing
                node.status = :completed
                node.result = result
                node.error = nothing
            else
                node.status = :failed
                node.result = nothing
                node.error = failure
            end
        end
        manager.active -= 1
        _schedule_locked(manager)
    end
    nothing
end

function launch_agent(manager::DelegationManager, parent,
                      request::AbstractDict, model::AbstractModel,
                      session::Session, prompt::String;
                      policy=nothing, interrupt_on=String[],
                      on_interrupt_decision=nothing, on_interrupt=nothing)
    lock(manager.lock) do
        length(manager.queue) + manager.active >= manager.queue_capacity &&
            _delegation_invalid("delegation queue capacity exceeded")
        admission = _admit_locked(manager, parent, request; policy=policy)
        if admission.outcome != "admitted"
            throw(PraxoError(
                _delegation_error_code(admission.outcome, "childRuns"),
                "governed delegation $(admission.outcome)"))
        end
        handle = admission.handle
        node = manager.nodes[handle.id]
        node.status = :queued
        job = DelegationJob(model, session, prompt, policy,
            Set{String}(String.(interrupt_on)), on_interrupt_decision,
            on_interrupt)
        manager.jobs[handle.id] = job
        push!(manager.queue, handle)
        _schedule_locked(manager)
        DelegationTask(manager, parent, handle)
    end
end

function launch_agent(manager::DelegationManager, parent,
                      model::AbstractModel, session::Session, prompt::String;
                      tools=String[], policy=nothing,
                      request=Dict{String,Any}(),
                      interrupt_on=String[],
                      on_interrupt_decision=nothing, on_interrupt=nothing)
    payload = Dict{String,Any}()
    for (key, value) in request
        payload[String(key)] = value
    end
    haskey(payload, "tools") || (payload["tools"] = collect(String, tools))
    launch_agent(manager, parent, payload, model, session, prompt;
        policy=policy, interrupt_on=interrupt_on,
        on_interrupt_decision=on_interrupt_decision,
        on_interrupt=on_interrupt)
end

run_child(manager::DelegationManager, parent, request::AbstractDict,
          model::AbstractModel, session::Session, prompt::String; kwargs...) =
    launch_agent(manager, parent, request, model, session, prompt; kwargs...)

run_child(manager::DelegationManager, parent, model::AbstractModel,
          session::Session, prompt::String; kwargs...) =
    launch_agent(manager, parent, model, session, prompt; kwargs...)

function await_task(task::DelegationTask; timeout::Real=5.0)
    deadline = time() + Float64(timeout)
    while true
        current = status(task.manager, task.handle)
        if current.state in (:completed, :failed, :cancelled)
            return TaskOutcome(current.state, current.result, current.error)
        end
        if time() >= deadline
            return TaskOutcome(:timeout, nothing, nothing)
        end
        sleep(0.002)
    end
end

await_task(manager::DelegationManager, handle::NodeHandle; kwargs...) =
    await_task(DelegationTask(manager, manager.root_handle, handle); kwargs...)
