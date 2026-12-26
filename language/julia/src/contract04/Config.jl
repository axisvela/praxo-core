struct _McpOpenEntry
    server_id::String
    path::Vector{Any}
    open::Union{Nothing,Function}
    close::Union{Nothing,Function}
end

struct _ExtensionItem
    plan::ExtensionPlan
end

struct _Plan
    model::AbstractModel
    registry::ToolRegistry
    policy::Union{Nothing,AbstractPolicy}
    scope_names::Vector{String}
    max_steps::Int
    mcp_entries::Vector{_McpOpenEntry}
    extensions::Vector{_ExtensionItem}
end

mutable struct AssemblyHandle
    lock::ReentrantLock
    runner::Candidate.Runner
    report::AssemblyReport
    revision::String
    definition_digest::String
    lifetime::Lifetime
    owned_resources::Dict{String,Any}
    closed::Bool
    closing::Bool
    close_done::Bool
    active_runs::Int
    cleanup_diagnostics::Vector{Diagnostic}
end

report(handle::AssemblyHandle) = handle.report
revision(handle::AssemblyHandle) = handle.revision
definition_digest(handle::AssemblyHandle) = handle.definition_digest
mcp_resources(handle::AssemblyHandle) = copy(handle.owned_resources)

function _refusal(code::String, path::Vector{Any};
                  stage::String="binding",
                  message::String="candidate preparation rejected the definition or host binding")
    ConfigError(Diagnostic[Diagnostic(stage, code, copy(path), message)])
end

function _try_bool(predicate, value)
    try
        return predicate(value) === true
    catch
        return false
    end
end

function _cancel_requested(cancel)
    cancel === nothing && return false
    try
        return cancel() === true
    catch
        return true
    end
end

function _resolve_mcp(bindings::Bindings, id::String, binding::String)
    if bindings.mcp_resolver !== nothing
        try
            value = bindings.mcp_resolver(id, binding)
            return value === nothing ? (:absent, nothing) : (:present, value)
        catch error
            error isa McpAbsentException && return (:absent, nothing)
            return (:error, nothing)
        end
    end
    table = bindings.mcp_servers
    key = haskey(table, binding) ? binding :
          (haskey(table, id) ? id : nothing)
    key === nothing && return (:absent, nothing)
    value = table[key]
    value === nothing && return (:error, nothing)
    return (:present, value)
end

function _preflight_mcp(document::Dict{String,Any}, bindings::Bindings,
                        report::AssemblyReport)
    entries = _McpOpenEntry[]
    servers = get(document, "mcpServers", Any[])
    for (index, raw) in enumerate(servers)
        server = _as_dict(raw)
        id = String(server["id"])
        binding_id = String(server["binding"])
        required = get(server, "required", true) === true
        path = Any["mcpServers", index - 1]
        status, value = _resolve_mcp(bindings, id, binding_id)
        if status == :absent
            if required
                throw(_refusal("CONFIG_BINDING_UNRESOLVED", path))
            end
            push!(report.skipped_mcp_servers, id)
            continue
        end
        status == :error &&
            throw(_refusal("CONFIG_BINDING_UNRESOLVED", path))
        plan = if value isa McpPlan
            value
        elseif value isa McpServerBinding
            McpPlan(value, nothing, nothing)
        else
            throw(_refusal("CONFIG_BINDING_UNRESOLVED", path))
        end
        identity = plan.binding
        if identity.id != id || identity.binding != binding_id
            throw(_refusal("CONFIG_BINDING_UNRESOLVED", path))
        end
        for capability in get(server, "capabilities", Any[])
            if !(String(capability) in identity.capabilities)
                throw(_refusal("CONFIG_BINDING_UNRESOLVED",
                               Any[path...; "capabilities"]))
            end
        end
        push!(report.mcp_servers, id)
        push!(entries, _McpOpenEntry(id, path, plan.open, plan.close))
    end
    entries
end

function _preflight_extensions(document::Dict{String,Any}, bindings::Bindings,
                               report::AssemblyReport)
    items = _ExtensionItem[]
    extensions = get(document, "extensions", Any[])
    isempty(extensions) && return items
    installer = bindings.extension_installer
    for raw in extensions
        extension = _as_dict(raw)
        id = String(extension["id"])
        required = get(extension, "required", true) === true
        supported = _try_bool(bindings.supports_extension, id)
        if !supported
            if required
                throw(_refusal("CONFIG_EXTENSION_UNSUPPORTED", Any["extensions"];
                               stage="semantics"))
            end
            push!(report.skipped_extensions, id)
            continue
        end
        if installer === nothing || !is_complete(installer)
            throw(_refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED",
                           Any["extensions"]))
        end
        config = get(extension, "config", Dict{String,Any}())
        config isa AbstractDict || (config = Dict{String,Any}())
        plan = try
            installer.plan(id, deepcopy(Dict{String,Any}(String(k) => v
                for (k, v) in config)))
        catch
            nothing
        end
        if plan === nothing
            if required
                throw(_refusal("CONFIG_EXTENSION_UNSUPPORTED", Any["extensions"];
                               stage="semantics"))
            end
            push!(report.skipped_extensions, id)
            continue
        end
        (plan isa ExtensionPlan && plan.id == id) ||
            throw(_refusal("CONFIG_EXTENSION_UNRESOLVED", Any["extensions"]))
        verified = try
            installer.verify(plan) === true
        catch
            false
        end
        verified ||
            throw(_refusal("CONFIG_EXTENSION_UNRESOLVED", Any["extensions"]))
        push!(items, _ExtensionItem(plan))
    end
    items
end

function _preflight(document::Dict{String,Any}, bindings::Bindings,
                    report::AssemblyReport, max_steps_ceiling,
                    host_allow_no_policy::Bool)
    agent = _as_dict(document["agent"])
    limits = _as_dict(get(agent, "limits", nothing))
    max_steps = limits === nothing ? 8 :
        Int(get(limits, "maxSteps", 8))
    if max_steps_ceiling !== nothing
        ceiling_ok = _is_int_value(max_steps_ceiling) &&
            1 <= max_steps_ceiling <= 2_147_483_647
        ceiling_ok ||
            throw(_refusal("CONFIG_HOST_LIMIT_INVALID",
                Any["agent", "limits", "maxSteps"]; stage="semantics"))
        max_steps <= max_steps_ceiling ||
            throw(_refusal("CONFIG_LIMIT_EXCEEDS_CEILING",
                Any["agent", "limits", "maxSteps"]; stage="semantics"))
    end
    for requirement in get(agent, "requirements", Any[])
        _try_bool(bindings.supports_capability, String(requirement)) ||
            throw(_refusal("CONFIG_CAPABILITY_UNSUPPORTED",
                Any["agent", "requirements"]; stage="semantics"))
    end
    mcp_entries = _preflight_mcp(document, bindings, report)
    extensions = _preflight_extensions(document, bindings, report)
    declared_names = String[]
    tools_by_name = Dict{String,AbstractTool}()
    for raw in get(agent, "tools", Any[])
        tool_spec_decl = _as_dict(raw)
        name = String(tool_spec_decl["name"])
        binding_id = String(tool_spec_decl["binding"])
        tool = try
            bindings.tool(name, binding_id)
        catch
            nothing
        end
        resolved = tool !== nothing && tool isa AbstractTool &&
            try
                tool_name(tool) == name
            catch
                false
            end
        resolved ||
            throw(_refusal("CONFIG_BINDING_UNRESOLVED",
                           Any["agent", "tools"]))
        tools_by_name[name] = tool
        push!(declared_names, name)
    end
    registry = ToolRegistry(Dict{String,AbstractTool}(tools_by_name))
    governance = _as_dict(agent["governance"])
    scope_spec = _as_dict(governance["toolScope"])
    scope_mode = String(scope_spec["mode"])
    scope_names = if scope_mode == "named"
        String[String(name) for name in scope_spec["names"]]
    elseif scope_mode == "all-registered"
        copy(declared_names)
    else
        String[]
    end
    policy_spec = _as_dict(governance["policy"])
    policy = nothing
    if String(policy_spec["mode"]) == "required"
        binding_id = String(policy_spec["binding"])
        resolved = try
            bindings.policy(binding_id)
        catch
            nothing
        end
        resolved === nothing &&
            throw(_refusal("CONFIG_BINDING_UNRESOLVED",
                           Any["agent", "governance", "policy"]))
        if resolved isa Function
            policy = FunctionPolicy(resolved)
        elseif resolved isa AbstractPolicy
            policy = resolved
        else
            throw(_refusal("CONFIG_BINDING_UNRESOLVED",
                           Any["agent", "governance", "policy"]))
        end
    elseif !host_allow_no_policy
        throw(_refusal("CONFIG_POLICY_NOT_PERMITTED",
            Any["agent", "governance", "policy", "mode"]; stage="semantics"))
    end
    model_spec = _as_dict(agent["model"])
    credentials = _as_dict(get(model_spec, "credentials", nothing))
    hints = ModelHints(
        get(model_spec, "baseUrl", nothing) === nothing ? nothing :
            String(model_spec["baseUrl"]),
        credentials === nothing || !haskey(credentials, "apiKeyEnv") ?
            nothing : String(credentials["apiKeyEnv"]),
        haskey(model_spec, "timeoutMs") ? Int(model_spec["timeoutMs"]) : nothing,
    )
    model = try
        bindings.model(String(model_spec["adapter"]),
                       String(model_spec["model"]), hints)
    catch
        nothing
    end
    model isa AbstractModel ||
        throw(_refusal("CONFIG_BINDING_UNRESOLVED",
                       Any["agent", "model"]))
    _Plan(model, registry, policy, scope_names, max_steps,
          mcp_entries, extensions)
end

function _build_options(plan::_Plan)
    base = AgentOptions(plan.model)
    base.tools = plan.registry
    base.policy = plan.policy
    base.allowed_tools = copy(plan.scope_names)
    base.max_steps = plan.max_steps
    Candidate.Options(base; scope=copy(plan.scope_names),
                      allow_no_policy=(plan.policy === nothing))
end

function _install_activate!(installer::ExtensionInstaller, plan::ExtensionPlan)
    installed = installer.install(plan)
    installed === nothing &&
        error("extension install returned no owned resource")
    try
        installer.activate(installed)
    catch error
        throw(PartialResourceException(installed))
    end
    installed
end

function load(data, bindings::Bindings;
              host_allow_no_policy::Bool=false,
              allow_no_policy::Bool=false,
              installed_contract=nothing,
              max_steps_ceiling=nothing,
              open_timeout::Real=5.0,
              cleanup_timeout::Real=1.0,
              cancel=nothing)
    if open_timeout <= 0 || cleanup_timeout <= 0
        throw(_refusal("CONFIG_BINDING_UNRESOLVED", Any[]))
    end
    bytes = try
        config_input_bytes(data)
    catch error
        error isa JsonParseException || rethrow()
        throw(ConfigError(Diagnostic[Diagnostic("parse", error.code, Any[],
            error.message)]))
    end
    if length(bytes) > MAX_INPUT_BYTES
        throw(ConfigError(Diagnostic[Diagnostic("parse", "CONFIG_JSON_TOO_LARGE",
            Any[], "configuration exceeds the input limit")]))
    end
    revision_hex = sha256_hex(bytes)
    lifetime = Lifetime(cleanup_timeout)
    report = AssemblyReport()
    report.revision = revision_hex
    try
        document = try
            strict_parse_document(bytes)
        catch error
            error isa JsonParseException || rethrow()
            throw(ConfigError(Diagnostic[Diagnostic("parse", error.code,
                Any[], error.message)]))
        end
        host_allow = host_allow_no_policy || allow_no_policy
        diagnostics = validate_document(document;
            host_allow_no_policy=host_allow)
        !isempty(diagnostics) && throw(ConfigError(diagnostics))
        expected = installed_contract === nothing ?
            SUPPORTED_CONTRACT : String(installed_contract)
        if expected != SUPPORTED_CONTRACT ||
           String(get(document, "contractVersion", "")) != expected
            throw(ConfigError(Diagnostic[Diagnostic("semantics",
                "CONFIG_CONTRACT_UNSUPPORTED", Any["contractVersion"],
                "execution contract is not supported by this implementation")]))
        end
        _cancel_requested(cancel) &&
            throw(_refusal("CONFIG_BINDING_UNRESOLVED", Any[]))
        plan = _preflight(document, bindings, report, max_steps_ceiling,
                          host_allow)
        owned = Dict{String,Any}()
        for entry in plan.mcp_entries
            entry.open === nothing && continue
            _cancel_requested(cancel) &&
                throw(_refusal("CONFIG_BINDING_UNRESOLVED", entry.path))
            resource = open_owned!(lifetime, entry.path, entry.open,
                entry.close; open_timeout=open_timeout,
                failure_stage="binding",
                failure_code="CONFIG_BINDING_UNRESOLVED")
            owned[entry.server_id] = resource
        end
        installer = bindings.extension_installer
        for item in plan.extensions
            _cancel_requested(cancel) &&
                throw(_refusal("CONFIG_BINDING_UNRESOLVED", Any["extensions"]))
            ext_plan = item.plan
            resource = open_owned!(lifetime, Any["extensions"],
                () -> _install_activate!(installer, ext_plan),
                installed -> installer.cleanup(installed);
                open_timeout=open_timeout,
                failure_stage="binding",
                failure_code="CONFIG_EXTENSION_UNRESOLVED")
            push!(report.extensions, ext_plan.id)
        end
        _cancel_requested(cancel) &&
            throw(_refusal("CONFIG_BINDING_UNRESOLVED", Any[]))
        options = _build_options(plan)
        runner = try
            Candidate.Runner(options)
        catch
            throw(_refusal("CONFIG_ASSEMBLY_FAILED", Any["agent"]))
        end
        digest = sha256_hex(collect(codeunits(Json.stringify(document))))
        report.definition_digest = digest
        return AssemblyHandle(ReentrantLock(), runner, report, revision_hex,
            digest, lifetime, owned, false, false, false, 0, Diagnostic[])
    catch error
        cleanup = release!(lifetime)
        if error isa ConfigError
            combined = vcat(error.diagnostics, cleanup)
            throw(ConfigError(combined, cleanup,
                error.report === nothing ? report : error.report))
        end
        primary = Diagnostic("binding", "CONFIG_ASSEMBLY_FAILED",
            Any["agent"], "candidate preparation failed")
        throw(ConfigError(vcat(Diagnostic[primary], cleanup), cleanup, report))
    end
end

assemble(data, bindings::Bindings; kwargs...) = load(data, bindings; kwargs...)

function run(handle::AssemblyHandle, session::Session, prompt::String)
    lock(handle.lock) do
        handle.closed &&
            throw(PraxoError("AGENT_INVALID_OPTIONS",
                "contract04 assembly handle is closed"))
        handle.active_runs += 1
    end
    try
        Candidate.run(handle.runner, session, prompt)
    finally
        lock(handle.lock) do
            handle.active_runs -= 1
        end
    end
end

function release(handle::AssemblyHandle)
    owner = false
    existing = nothing
    lock(handle.lock) do
        if handle.close_done
            existing = copy(handle.cleanup_diagnostics)
        elseif !handle.closing
            handle.closed = true
            handle.closing = true
            owner = true
        else
            handle.closed = true
        end
    end
    existing !== nothing && return existing
    if !owner
        while true
            done, diagnostics = lock(handle.lock) do
                (handle.close_done, copy(handle.cleanup_diagnostics))
            end
            done && return diagnostics
            sleep(0.002)
        end
    end
    while true
        active = lock(handle.lock) do
            handle.active_runs
        end
        active == 0 && break
        sleep(0.002)
    end
    diagnostics = release!(handle.lifetime)
    lock(handle.lock) do
        handle.cleanup_diagnostics = diagnostics
        handle.close_done = true
        handle.closing = false
    end
    copy(diagnostics)
end
