module PortableConfig

using PraxoCore
using PraxoCore.Candidate

const A = PraxoCore.AgentRuntime
const API_VERSION = "praxo.config/v1"
const MAX_PORTABLE_INT = 2_147_483_647
const MAX_INPUT_BYTES = 1 << 20
const MAX_DEPTH = 64
const SEMVER = r"^[0-9]+\.[0-9]+\.[0-9]+$"
const ENV_NAME = r"^[A-Za-z_][A-Za-z0-9_]*$"
const REQUIREMENT = r"^[a-z0-9][a-z0-9.-]*$"
const EXTENSION_ID = r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.[v][0-9]+$"

struct Diagnostic
    stage::String
    code::String
    path::Vector{String}
    message::String
end

struct ConfigError <: Exception
    diagnostics::Vector{Diagnostic}
end

Base.showerror(io::IO, error::ConfigError) =
    print(io, join([item.code for item in error.diagnostics], "; "))

struct AssemblyReport
    extensions::Vector{String}
    skipped_extensions::Vector{String}
    mcp_servers::Vector{String}
    skipped_mcp_servers::Vector{String}
end

AssemblyReport() = AssemblyReport(String[], String[], String[], String[])

struct LoadResult
    runner::Runner
    report::AssemblyReport
end

struct Bindings{FM,FT,FP,FC,FE,FX,FMCP}
    model::FM
    tool::FT
    policy::FP
    supports_capability::FC
    supports_extension::FE
    extension::FX
    mcp_server::FMCP
end

Bindings(model, tool, policy, supports_capability, supports_extension, extension) =
    Bindings(model, tool, policy, supports_capability, supports_extension, extension,
             (id, binding) -> nothing)

function validate(data::AbstractString; allow_no_policy::Bool=false)
    document = try
        parse_document(data)
    catch error
        error isa ConfigError && return error.diagnostics
        rethrow()
    end
    out = vcat(schema(document), semantics(document, allow_no_policy))
    sort!(out, by = item -> (stage_order(item.stage), join(item.path, "."), item.code))
    out
end

function validate_bytes(bytes::Vector{UInt8}; allow_no_policy::Bool=false)
    isvalid(String, bytes) || return [Diagnostic("parse", "CONFIG_JSON_INVALID_UTF8", String[],
        "input is not valid UTF-8")]
    validate(String(bytes); allow_no_policy=allow_no_policy)
end

function load(data::AbstractString, bindings::Bindings;
              allow_no_policy::Bool=false, max_steps_ceiling::Union{Nothing,Integer}=nothing)
    diagnostics = validate(data; allow_no_policy=allow_no_policy)
    isempty(diagnostics) || throw(ConfigError(diagnostics))
    document = parse_document(data)
    agent = document["agent"]
    report = AssemblyReport()

    for (index, server) in enumerate(get(document, "mcpServers", Any[]))
        id = String(server["id"])
        server_binding = String(server["binding"])
        required = get(server, "required", true)
        instance = bindings.mcp_server(id, server_binding)
        matched = instance !== nothing &&
                  hasproperty(instance, :id) && instance.id == id &&
                  hasproperty(instance, :binding) && instance.binding == server_binding
        if !matched
            required && throw(binding_failure("CONFIG_BINDING_UNRESOLVED",
                ["mcpServers", string(index - 1)],
                "MCP server binding is not supplied by the host"))
            push!(report.skipped_mcp_servers, id)
            continue
        end
        supplied = Set(String[String(capability) for capability in
            get(instance, :capabilities, String[])])
        requested = String[String(capability) for capability in get(server, "capabilities", Any[])]
        missing = any(capability -> !(capability in supplied), requested)
        if missing
            required && throw(binding_failure("CONFIG_BINDING_UNRESOLVED",
                ["mcpServers", string(index - 1), "capabilities"],
                "MCP server capability is not supplied by the host"))
            push!(report.skipped_mcp_servers, id)
            continue
        end
        push!(report.mcp_servers, id)
    end

    for requirement in get(agent, "requirements", Any[])
        bindings.supports_capability(String(requirement)) ||
            throw(failure("CONFIG_CAPABILITY_UNSUPPORTED", ["agent", "requirements"],
                "mandatory capability is not supported by the selected implementation"))
    end
    pending = Tuple{String,Any}[]
    for item in get(document, "extensions", Any[])
        id = String(item["id"])
        required = get(item, "required", true)
        if !bindings.supports_extension(id)
            required && throw(failure("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"],
                "required extension is not supported by the selected implementation"))
            push!(report.skipped_extensions, id)
            continue
        end
        push!(pending, (id, get(item, "config", Dict{String,Any}())))
    end

    model_spec = agent["model"]
    model = bindings.model(String(model_spec["adapter"]), String(model_spec["model"]))
    registry = ToolRegistry()
    for item in get(agent, "tools", Any[])
        name = String(item["name"])
        tool = bindings.tool(name, String(item["binding"]))
        A.tool_name(tool) == name ||
            throw(failure("CONFIG_BINDING_UNRESOLVED", ["agent", "tools"],
                "declared tool binding is not supplied by the host"))
        A.register!(registry, tool)
    end

    governance = agent["governance"]
    policy_spec = get(governance, "policy", nothing)
    policy = nothing
    if policy_spec isa AbstractDict && policy_spec["mode"] == "required"
        policy = bindings.policy(String(policy_spec["binding"]))
        policy === nothing &&
            throw(failure("CONFIG_BINDING_UNRESOLVED", ["agent", "governance", "policy"],
                "policy binding is not supplied by the host"))
    end

    for (id, config) in pending
        try
            bindings.extension(id, config)
        catch
            throw(failure("CONFIG_EXTENSION_UNRESOLVED", ["extensions"],
                "extension binding is not supplied by the host"))
        end
        push!(report.extensions, id)
    end

    base = AgentOptions(model)
    base.tools = registry
    base.policy = policy
    limits = get(agent, "limits", nothing)
    max_steps = limits isa AbstractDict && haskey(limits, "maxSteps") ? Int(limits["maxSteps"]) : 8
    if max_steps_ceiling !== nothing && max_steps > max_steps_ceiling
        throw(failure("CONFIG_LIMIT_EXCEEDS_CEILING", ["agent", "limits", "maxSteps"],
            "maxSteps exceeds the host ceiling"))
    end
    base.max_steps = max_steps
    scope_spec = governance["toolScope"]
    mode = String(scope_spec["mode"])
    if mode == "none"
        scope = String[]
        allow_all = false
    elseif mode == "named"
        scope = String[String(name) for name in scope_spec["names"]]
        allow_all = false
    else
        scope = nothing
        allow_all = true
    end
    options = Candidate.Options(base;
        scope=scope,
        allow_no_policy=(policy_spec isa AbstractDict && policy_spec["mode"] == "none"),
        allow_all_tools=allow_all)
    LoadResult(Candidate.Runner(options), report)
end

function parse_document(data::AbstractString)
    sizeof(data) > MAX_INPUT_BYTES &&
        throw(parse_error("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"))
    status = scan(data)
    status == :duplicate && throw(parse_error("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key"))
    status == :trailing && throw(parse_error("CONFIG_JSON_TRAILING", "trailing data after the JSON object"))
    status == :too_deep && throw(parse_error("CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit"))
    document = try
        Json.parse_json(data)
    catch
        throw(parse_error("CONFIG_JSON_INVALID", "configuration is not valid JSON"))
    end
    document isa AbstractDict ||
        throw(parse_error("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"))
    has_nonfinite(document) &&
        throw(parse_error("CONFIG_JSON_INVALID", "non-finite numbers are not supported"))
    document
end

function scan(text::AbstractString)
    bytes = collect(codeunits(text))
    stack = Vector{NamedTuple{(:object, :keys, :expect),Tuple{Bool,Set{String},Bool}}}()
    index = 1
    finished = false
    length_bytes = length(bytes)
    while index <= length_bytes
        byte = bytes[index]
        if finished
            is_json_space(byte) || return :trailing
            index += 1
            continue
        end
        if byte == UInt8('"')
            start = index
            last = index + 1
            while last <= length_bytes
                if bytes[last] == UInt8('\\')
                    last += 2
                    continue
                end
                bytes[last] == UInt8('"') && break
                last += 1
            end
            last > length_bytes && return :ok
            decoded = try
                Json.parse_json(String(bytes[start:last]))
            catch
                return :ok
            end
            index = last + 1
            if !isempty(stack)
                top = stack[end]
                if top.object && top.expect
                    lookahead = index
                    while lookahead <= length_bytes && is_json_space(bytes[lookahead])
                        lookahead += 1
                    end
                    if lookahead <= length_bytes && bytes[lookahead] == UInt8(':')
                        key = String(decoded)
                        key in top.keys && return :duplicate
                        push!(top.keys, key)
                        stack[end] = (object=true, keys=top.keys, expect=false)
                    end
                end
            end
            continue
        end
        if byte == UInt8('{')
            push!(stack, (object=true, keys=Set{String}(), expect=true))
        elseif byte == UInt8('[')
            push!(stack, (object=false, keys=Set{String}(), expect=false))
        elseif byte == UInt8('}') || byte == UInt8(']')
            isempty(stack) || pop!(stack)
            finished = isempty(stack)
        elseif byte == UInt8(',') && !isempty(stack) && stack[end].object
            stack[end] = (object=true, keys=stack[end].keys, expect=true)
        end
        length(stack) > MAX_DEPTH && return :too_deep
        index += 1
    end
    :ok
end

is_json_space(byte::UInt8) = byte in (0x20, 0x09, 0x0a, 0x0d)

function has_nonfinite(value)
    value isa AbstractFloat && return !isfinite(value)
    value isa AbstractDict && return any(has_nonfinite, values(value))
    value isa AbstractVector && return any(has_nonfinite, value)
    false
end

function schema(document::AbstractDict)
    out = Diagnostic[]
    add(path, message) = push!(out, Diagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message))
    unknown!(value, allowed, path) = value isa AbstractDict && foreach(keys(value)) do key
        key in allowed || add(vcat(path, [String(key)]), "unknown field")
    end
    unknown!(document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"], String[])
    has_null(document) && add(String[], "null is not a supported value")
    get(document, "apiVersion", nothing) == API_VERSION ||
        add(["apiVersion"], "unsupported apiVersion")
    contract = get(document, "contractVersion", nothing)
    (contract isa AbstractString && occursin(SEMVER, contract)) ||
        add(["contractVersion"], "contractVersion must be a semantic version")
    agent = get(document, "agent", nothing)
    if !(agent isa AbstractDict)
        add(["agent"], "agent is required")
        return out
    end
    unknown!(agent, ["model", "governance", "tools", "limits", "requirements"], ["agent"])
    model = get(agent, "model", nothing)
    model isa AbstractDict || add(["agent", "model"], "model is required")
    model isa AbstractDict || (model = Dict{String,Any}())
    unknown!(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"], ["agent", "model"])
    nonempty_string(get(model, "adapter", nothing)) || add(["agent", "model", "adapter"], "adapter is required")
    nonempty_string(get(model, "model", nothing)) || add(["agent", "model", "model"], "model is required")
    if haskey(model, "baseUrl")
        base = get(model, "baseUrl", nothing)
        (base isa AbstractString && (startswith(base, "http://") || startswith(base, "https://"))) ||
            add(["agent", "model", "baseUrl"], "baseUrl must be an HTTP(S) URL")
    end
    if haskey(model, "credentials")
        credentials = model["credentials"]
        if !(credentials isa AbstractDict)
            add(["agent", "model", "credentials"], "credentials must be an object")
        else
            unknown!(credentials, ["apiKeyEnv"], ["agent", "model", "credentials"])
            env = get(credentials, "apiKeyEnv", nothing)
            (env isa AbstractString && occursin(ENV_NAME, env)) ||
                add(["agent", "model", "credentials", "apiKeyEnv"],
                    "apiKeyEnv must be an environment variable name")
        end
    end
    if haskey(model, "timeoutMs")
        timeout = model["timeoutMs"]
        (timeout isa Integer && !(timeout isa Bool) && 1 <= timeout <= MAX_PORTABLE_INT) ||
            add(["agent", "model", "timeoutMs"], "timeoutMs is outside the portable range")
    end
    governance = get(agent, "governance", nothing)
    governance isa AbstractDict || add(["agent", "governance"], "governance is required")
    governance isa AbstractDict || (governance = Dict{String,Any}())
    unknown!(governance, ["policy", "toolScope"], ["agent", "governance"])
    if haskey(governance, "policy")
        policy = governance["policy"]
        if !(policy isa AbstractDict)
            add(["agent", "governance", "policy"], "policy must be an object")
        else
            unknown!(policy, ["mode", "binding"], ["agent", "governance", "policy"])
            mode = get(policy, "mode", nothing)
            if mode == "required"
                nonempty_string(get(policy, "binding", nothing)) ||
                    add(["agent", "governance", "policy", "binding"], "required policy needs a binding")
            elseif mode == "none"
                nonempty_string(get(policy, "binding", nothing)) &&
                    add(["agent", "governance", "policy", "binding"], "no-policy mode must not set a binding")
            else
                add(["agent", "governance", "policy", "mode"], "unsupported policy mode")
            end
        end
    end
    scope = get(governance, "toolScope", nothing)
    scope isa AbstractDict || add(["agent", "governance", "toolScope"], "toolScope is required")
    scope isa AbstractDict || (scope = Dict{String,Any}())
    unknown!(scope, ["mode", "names"], ["agent", "governance", "toolScope"])
    scope_mode = get(scope, "mode", nothing)
    names = get(scope, "names", nothing)
    if scope_mode in ("none", "all-registered")
        names isa AbstractVector && !isempty(names) &&
            add(["agent", "governance", "toolScope", "names"], "names are not valid for this scope mode")
    elseif scope_mode == "named"
        valid = names isa AbstractVector && !isempty(names) &&
            all(nonempty_string, names)
        if !valid
            add(["agent", "governance", "toolScope", "names"], "named scope needs non-empty names")
        elseif length(unique(names)) != length(names)
            add(["agent", "governance", "toolScope", "names"], "named scope names must be unique")
        end
    else
        add(["agent", "governance", "toolScope", "mode"], "unsupported tool scope mode")
    end
    if haskey(agent, "tools")
        tools = agent["tools"]
        if !(tools isa AbstractVector)
            add(["agent", "tools"], "tools must be an array")
        else
            for (index, item) in enumerate(tools)
                path = ["agent", "tools", string(index - 1)]
                if !(item isa AbstractDict)
                    add(path, "tool entry must be an object")
                    continue
                end
                unknown!(item, ["name", "binding"], path)
                nonempty_string(get(item, "name", nothing)) || add(vcat(path, ["name"]), "tool name is required")
                nonempty_string(get(item, "binding", nothing)) || add(vcat(path, ["binding"]), "tool binding is required")
            end
        end
    end
    if haskey(agent, "limits")
        limits = agent["limits"]
        if !(limits isa AbstractDict)
            add(["agent", "limits"], "limits must be an object")
        else
            unknown!(limits, ["maxSteps"], ["agent", "limits"])
            if haskey(limits, "maxSteps")
                max_steps = limits["maxSteps"]
                (max_steps isa Integer && !(max_steps isa Bool) && 1 <= max_steps <= MAX_PORTABLE_INT) ||
                    add(["agent", "limits", "maxSteps"], "maxSteps is outside the portable range")
            end
        end
    end
    if haskey(agent, "requirements")
        requirements = agent["requirements"]
        if !(requirements isa AbstractVector)
            add(["agent", "requirements"], "requirements must be an array")
        else
            seen = Set{String}()
            for (index, requirement) in enumerate(requirements)
                path = ["agent", "requirements", string(index - 1)]
                if !(requirement isa AbstractString) || !occursin(REQUIREMENT, requirement)
                    add(path, "invalid capability identifier")
                    continue
                end
                requirement in seen && add(path, "duplicate capability identifier")
                push!(seen, String(requirement))
            end
        end
    end
    if haskey(document, "extensions")
        extensions = document["extensions"]
        if !(extensions isa AbstractVector)
            add(["extensions"], "extensions must be an array")
        else
            for (index, extension) in enumerate(extensions)
                path = ["extensions", string(index - 1)]
                if !(extension isa AbstractDict)
                    add(path, "extension entry must be an object")
                    continue
                end
                unknown!(extension, ["id", "required", "config"], path)
                id = get(extension, "id", nothing)
                (id isa AbstractString && occursin(EXTENSION_ID, id)) ||
                    add(vcat(path, ["id"]), "extension id must be a versioned stable identifier")
                haskey(extension, "required") && !(extension["required"] isa Bool) &&
                    add(vcat(path, ["required"]), "required must be a boolean")
                haskey(extension, "config") && !(extension["config"] isa AbstractDict) &&
                    add(vcat(path, ["config"]), "extension config must be a JSON object")
            end
        end
    end
    if haskey(document, "mcpServers")
        servers = document["mcpServers"]
        if !(servers isa AbstractVector)
            add(["mcpServers"], "mcpServers must be an array")
        else
            allowed = Set(["tools.list", "tools.call", "tools.read"])
            for (index, server) in enumerate(servers)
                path = ["mcpServers", string(index - 1)]
                if !(server isa AbstractDict)
                    add(path, "MCP server entry must be an object")
                    continue
                end
                unknown!(server, ["id", "transport", "required", "capabilities", "binding"], path)
                id = get(server, "id", nothing)
                (id isa AbstractString && occursin(EXTENSION_ID, id)) ||
                    add(vcat(path, ["id"]), "MCP server id must be a versioned stable identifier")
                get(server, "transport", nothing) == "host-bound" ||
                    add(vcat(path, ["transport"]), "only host-bound MCP transport is supported")
                haskey(server, "required") && !(server["required"] isa Bool) &&
                    add(vcat(path, ["required"]), "required must be a boolean")
                nonempty_string(get(server, "binding", nothing)) ||
                    add(vcat(path, ["binding"]), "MCP server binding is required")
                if haskey(server, "capabilities")
                    capabilities = server["capabilities"]
                    if !(capabilities isa AbstractVector)
                        add(vcat(path, ["capabilities"]), "capabilities must be an array")
                    else
                        seen = Set{String}()
                        for (cap_index, capability) in enumerate(capabilities)
                            cap_path = vcat(path, ["capabilities", string(cap_index - 1)])
                            if !(capability isa AbstractString) || !(String(capability) in allowed)
                                add(cap_path, "unsupported MCP capability")
                            elseif String(capability) in seen
                                add(cap_path, "duplicate MCP capability")
                            else
                                push!(seen, String(capability))
                            end
                        end
                    end
                end
            end
        end
    end
    out
end

function semantics(document::AbstractDict, allow_no_policy::Bool)
    out = Diagnostic[]
    add(code, path, message) = push!(out, Diagnostic("semantics", code, path, message))
    contract = get(document, "contractVersion", nothing)
    if contract isa AbstractString && occursin(SEMVER, contract) &&
       contract != "0.3.0"
        add("CONFIG_CONTRACT_UNSUPPORTED", ["contractVersion"],
            "legacy loader requires contract 0.3.0")
    end
    agent = get(document, "agent", Dict{String,Any}())
    agent isa AbstractDict || (agent = Dict{String,Any}())
    governance = get(agent, "governance", Dict{String,Any}())
    governance isa AbstractDict || (governance = Dict{String,Any}())
    policy = get(governance, "policy", nothing)
    if !(policy isa AbstractDict)
        add("CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"],
            "policy must be explicitly configured or explicitly opted out")
    else
        policy["mode"] == "none" && !allow_no_policy &&
            add("CONFIG_POLICY_NOT_PERMITTED", ["agent", "governance", "policy", "mode"],
                "no-policy mode requires a trusted host opt-in")
        binding = get(policy, "binding", nothing)
        nonempty_string(binding) && !binding_safe(binding) &&
            add("CONFIG_BINDING_INVALID", ["agent", "governance", "policy", "binding"],
                "binding must be a stable identifier, not a URL or path")
    end
    declared = Set{String}()
    duplicates = Set{String}()
    tools = get(agent, "tools", Any[])
    if tools isa AbstractVector
        for (index, item) in enumerate(tools)
            item isa AbstractDict || continue
            name = get(item, "name", nothing)
            if name isa AbstractString
                name in declared ? push!(duplicates, name) : push!(declared, name)
            end
            binding = get(item, "binding", nothing)
            nonempty_string(binding) && !binding_safe(binding) &&
                add("CONFIG_BINDING_INVALID", ["agent", "tools", string(index - 1), "binding"],
                    "binding must be a stable identifier, not a URL or path")
        end
    end
    for _name in sort(collect(duplicates))
        add("CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name")
    end
    scope = get(governance, "toolScope", nothing)
    if scope isa AbstractDict && get(scope, "mode", nothing) == "named"
        names = get(scope, "names", Any[])
        if names isa AbstractVector
            for (index, name) in enumerate(names)
                name isa AbstractString && !(name in declared) &&
                    add("CONFIG_SCOPE_UNKNOWN_TOOL",
                        ["agent", "governance", "toolScope", "names", string(index - 1)],
                        "named scope references an undeclared tool")
            end
        end
    end
    declared_extensions = Set{String}()
    duplicate_extension = false
    extensions = get(document, "extensions", Any[])
    if extensions isa AbstractVector
        for item in extensions
            item isa AbstractDict || continue
            id = get(item, "id", nothing)
            if id isa AbstractString
                id in declared_extensions ? (duplicate_extension = true) : push!(declared_extensions, id)
            end
        end
    end
    duplicate_extension &&
        add("CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id")
    declared_servers = Set{String}()
    duplicate_server = false
    servers = get(document, "mcpServers", Any[])
    if servers isa AbstractVector
        for (index, item) in enumerate(servers)
            item isa AbstractDict || continue
            id = get(item, "id", nothing)
            if id isa AbstractString
                id in declared_servers ? (duplicate_server = true) : push!(declared_servers, id)
            end
            binding = get(item, "binding", nothing)
            nonempty_string(binding) && !binding_safe(binding) &&
                add("CONFIG_BINDING_INVALID",
                    ["mcpServers", string(index - 1), "binding"],
                    "binding must be a stable identifier, not a URL or path")
        end
    end
    duplicate_server &&
        add("CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"], "duplicate MCP server id")
    out
end

stage_order(stage) = stage == "parse" ? 0 : stage == "schema" ? 1 : stage == "semantics" ? 2 : 3

nonempty_string(value) = value isa AbstractString && !isempty(value)

function binding_safe(value)
    value isa AbstractString || return false
    !isempty(value) && !startswith(value, ".") &&
        !occursin("://", value) && !occursin("/", value) && !occursin("\\", value) &&
        !occursin(" ", value) && !occursin("\t", value) && !occursin("\n", value)
end

function has_null(value)
    value === nothing && return true
    value isa AbstractDict && return any(has_null, values(value))
    value isa AbstractVector && return any(has_null, value)
    false
end

function parse_error(code, message)
    ConfigError([Diagnostic("parse", code, String[], message)])
end

function failure(code, path, message)
    ConfigError([Diagnostic("semantics", code, path, message)])
end

function binding_failure(code, path, message)
    ConfigError([Diagnostic("binding", code, path, message)])
end

end
