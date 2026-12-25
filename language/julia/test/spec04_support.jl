function spec04_spec_root()
    configured = get(ENV, "PRAXO_SPEC_ROOT", "")
    !isempty(configured) && return abspath(configured)
    directory = abspath(@__DIR__)
    for _ in 1:8
        candidate = joinpath(directory, "spec")
        isfile(joinpath(candidate, "contract-0.4.0", "governance.json")) &&
            return candidate
        parent = dirname(directory)
        parent == directory && break
        directory = parent
    end
    error("SPEC04: active spec fixtures missing")
end

function spec04_fixture(name::String)
    path = joinpath(spec04_spec_root(), name)
    value = Json.parse_json(read(path, String))
    value isa AbstractDict || error("SPEC04: fixture must be an object: $(name)")
    value
end

check04(condition, message) =
    condition || error("SPEC04: " * string(message))

equal04(actual, expected, message) =
    Json.equals(actual, expected) ||
        error("SPEC04 $(message): actual=$(repr(actual)) expected=$(repr(expected))")

copy04(value) = deepcopy(value)

mutable struct Spec04ScriptModel <: AbstractModel
    steps::Vector{Any}
    history::Vector{Vector{Message}}
    calls::Int
end

Spec04ScriptModel(steps) =
    Spec04ScriptModel(Any[copy04(item) for item in steps], Vector{Message}[], 0)

function PraxoCore.AgentRuntime.generate(model::Spec04ScriptModel,
                                         request::Request)
    push!(model.history, copy(request.messages))
    model.calls += 1
    model.calls <= length(model.steps) ||
        error("SPEC04: script exhausted")
    item = model.steps[model.calls]
    calls = ToolCall[]
    for raw in Json.getvalue(item, "toolCalls", Any[])
        raw isa AbstractDict || continue
        args = Dict{String,Any}()
        raw_args = get(raw, "arguments", Dict{String,Any}())
        if raw_args isa AbstractDict
            for (key, value) in raw_args
                args[String(key)] = copy04(value)
            end
        end
        push!(calls, ToolCall(Json.getstring(raw, "id", ""),
            Json.getstring(raw, "name", ""), args))
    end
    Response(Message(Roles.ASSISTANT, Json.getstring(item, "content", ""),
                     ContentBlock[], calls, nothing))
end

mutable struct Spec04CallbackModel <: AbstractModel
    func::Function
    calls::Int
end

Spec04CallbackModel(func::Function) = Spec04CallbackModel(func, 0)

function PraxoCore.AgentRuntime.generate(model::Spec04CallbackModel,
                                         request::Request)
    model.calls += 1
    model.func(request, model)
end

function spec04_one_tool_model(name::String)
    Spec04ScriptModel(Any[
        Dict{String,Any}("toolCalls" => Any[
            Dict{String,Any}("id" => "c1", "name" => name,
                             "arguments" => Dict{String,Any}("text" => "hello")),
        ]),
        Dict{String,Any}("content" => "done"),
    ])
end

struct Spec04AllowPolicy <: AbstractPolicy end
PraxoCore.AgentRuntime.authorize(::Spec04AllowPolicy, ::Action) =
    Decision(true, "")

struct Spec04DenyToolsPolicy <: AbstractPolicy end
PraxoCore.AgentRuntime.authorize(::Spec04DenyToolsPolicy, action::Action) =
    Decision(action.kind != "tool.invoke", "denied")

struct Spec04FunctionPolicy <: AbstractPolicy
    func::Function
end
PraxoCore.AgentRuntime.authorize(policy::Spec04FunctionPolicy, action::Action) =
    policy.func(action)

function spec04_installer(; observe=nothing, fail_activate::Bool=false,
                          fail_cleanup::Bool=false)
    record = item -> observe === nothing ? nothing : observe(item)
    Contract04.ExtensionInstaller(
        plan = (id, config) -> (record("plan:" * id);
                                Contract04.ExtensionPlan(id)),
        verify = plan -> (record("verify:" * plan.id); true),
        install = plan -> (record("install:" * plan.id); plan.id),
        activate = resource -> begin
            record("activate:" * string(resource))
            fail_activate && error("activation failed")
            nothing
        end,
        cleanup = resource -> begin
            record("cleanup:" * string(resource))
            fail_cleanup && error("cleanup failed")
            nothing
        end,
    )
end

function spec04_bindings(; model=nothing, tool=nothing, policy=nothing,
                         capabilities=String["final-tool-reauthorization"],
                         supports_capability=nothing, mcp_server=:matching,
                         mcp_servers=Dict{String,Any}(),
                         supports_extension=nothing,
                         extension_installer=:default)
    model_fn = if model === nothing
        (adapter, name, hints) -> StaticModel("done")
    elseif model isa AbstractModel
        (adapter, name, hints) -> model
    else
        model
    end
    tool_fn = if tool === nothing
        (name, binding) -> FuncTool(name, name,
            arguments -> copy04(arguments))
    elseif tool isa PraxoCore.AgentRuntime.AbstractTool
        (name, binding) -> PraxoCore.AgentRuntime.tool_name(tool) == name ?
            tool : nothing
    else
        tool
    end
    policy_fn = if policy === nothing
        binding -> Spec04AllowPolicy()
    elseif policy isa AbstractPolicy
        binding -> policy
    else
        policy
    end
    resolver = mcp_server === :matching ?
        ((id, binding) -> Contract04.McpServerBinding(id, binding;
            capabilities=["tools.list", "tools.call", "tools.read"])) :
        mcp_server
    installer = extension_installer === :default ?
        spec04_installer() : extension_installer
    extension_pred = supports_extension === nothing ?
        (id -> true) : supports_extension
    Contract04.Bindings(
        model=model_fn, tool=tool_fn, policy=policy_fn,
        capabilities=capabilities, supports_capability=supports_capability,
        mcp_server=resolver, mcp_servers=mcp_servers,
        supports_extension=extension_pred,
        extension_installer=installer,
    )
end

function spec04_config_error(action)
    try
        action()
    catch error
        error isa Contract04.ConfigError && return error
        rethrow()
    end
    error("SPEC04: expected ConfigError")
end

function spec04_load(data, bindings; kwargs...)
    Contract04.load(data, bindings; kwargs...)
end
