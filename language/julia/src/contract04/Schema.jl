const _SEMVER = r"^[0-9]+\.[0-9]+\.[0-9]+$"
const _EXTENSION_ID = r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$"
const _MCP_ID = r"^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*\.v[0-9]+$"
const _ENV_NAME = r"^[A-Za-z_][A-Za-z0-9_]*$"
const _REQUIREMENT = r"^[a-z0-9][a-z0-9.-]*$"
const _BAD_URL_CHAR = r"[\s\x00-\x1f]"

_is_int_value(value) = value isa Integer && !(value isa Bool)

function _portable_int(value; min::Int=0)
    _is_int_value(value) && min <= value <= 2_147_483_647
end

_nonempty_string(value) = value isa AbstractString && !isempty(String(value))

function _binding_safe(value)
    value isa AbstractString || return false
    text = String(value)
    !isempty(text) && !startswith(text, ".") &&
        !occursin("://", text) && !occursin("/", text) &&
        !occursin("\\", text) && !occursin(r"[\s\x00-\x1f]", text)
end

_path_of(path::Vector{Any}, item) = Any[path...; item]

function _check_keys(object::Dict{String,Any}, allowed::Set{String},
                     required::Set{String}, path::Vector{Any}, add)
    for key in sort(collect(required))
        haskey(object, key) || add(_path_of(path, key), "required field is missing")
    end
    for key in sort(collect(keys(object)))
        key in allowed || add(_path_of(path, key), "unknown field")
    end
    nothing
end

function _as_dict(value)
    value isa AbstractDict || return nothing
    out = Dict{String,Any}()
    for (key, item) in value
        key isa AbstractString || return nothing
        out[String(key)] = item
    end
    out
end

function schema_diagnostics(document::AbstractDict)
    out = Diagnostic[]
    add(path::Vector{Any}, message::String) =
        push!(out, Diagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message))
    doc = _as_dict(document)
    doc === nothing &&
        (add(Any[], "document must be an object"); return out)
    _check_keys(doc, Set(["apiVersion", "contractVersion", "agent",
                          "extensions", "mcpServers"]),
                Set(["apiVersion", "contractVersion", "agent"]), Any[], add)
    get(doc, "apiVersion", nothing) == "praxo.config/v1" ||
        add(Any["apiVersion"], "unsupported apiVersion")
    contract = get(doc, "contractVersion", nothing)
    (contract isa AbstractString && occursin(_SEMVER, String(contract))) ||
        add(Any["contractVersion"], "contractVersion must be a semantic version")
    haskey(doc, "agent") && _check_agent(doc["agent"], add)
    haskey(doc, "extensions") && _check_extensions(doc["extensions"], add)
    haskey(doc, "mcpServers") && _check_mcp_servers(doc["mcpServers"], add)
    out
end

function _check_agent(value, add)
    path = Any["agent"]
    agent = _as_dict(value)
    agent === nothing &&
        (add(path, "agent must be an object"); return nothing)
    _check_keys(agent, Set(["model", "governance", "tools", "limits",
                            "requirements"]),
                Set(["model", "governance"]), path, add)
    haskey(agent, "model") && _check_model(agent["model"], add)
    haskey(agent, "governance") && _check_governance(agent["governance"], add)
    haskey(agent, "tools") && _check_tools(agent["tools"], add)
    haskey(agent, "limits") && _check_limits(agent["limits"], add)
    haskey(agent, "requirements") &&
        _check_requirements(agent["requirements"], add)
    nothing
end

function _check_model(value, add)
    path = Any["agent", "model"]
    model = _as_dict(value)
    model === nothing &&
        (add(path, "model must be an object"); return nothing)
    _check_keys(model, Set(["adapter", "model", "baseUrl", "credentials",
                            "timeoutMs"]),
                Set(["adapter", "model"]), path, add)
    for field in ("adapter", "model")
        _nonempty_string(get(model, field, nothing)) ||
            add(_path_of(path, field), "$(field) must be a non-empty string")
    end
    if haskey(model, "baseUrl")
        base = model["baseUrl"]
        valid = _nonempty_string(base) &&
            (startswith(String(base), "http://") ||
             startswith(String(base), "https://")) &&
            !occursin(_BAD_URL_CHAR, String(base)) &&
            length(String(base)) > length(startswith(String(base), "https://") ?
                "https://" : "http://")
        valid || add(_path_of(path, "baseUrl"), "baseUrl must be an HTTP(S) URI")
    end
    haskey(model, "credentials") &&
        _check_credentials(model["credentials"], _path_of(path, "credentials"), add)
    if haskey(model, "timeoutMs") && !_portable_int(model["timeoutMs"], min=1)
        add(_path_of(path, "timeoutMs"), "timeoutMs is outside the portable range")
    end
    nothing
end

function _check_credentials(value, path::Vector{Any}, add)
    credentials = _as_dict(value)
    credentials === nothing &&
        (add(path, "credentials must be an object"); return nothing)
    _check_keys(credentials, Set(["apiKeyEnv"]), Set(["apiKeyEnv"]), path, add)
    env = get(credentials, "apiKeyEnv", nothing)
    (env isa AbstractString && occursin(_ENV_NAME, String(env))) ||
        add(_path_of(path, "apiKeyEnv"), "apiKeyEnv must be an environment variable name")
    nothing
end

function _check_governance(value, add)
    path = Any["agent", "governance"]
    governance = _as_dict(value)
    governance === nothing &&
        (add(path, "governance must be an object"); return nothing)
    _check_keys(governance, Set(["policy", "toolScope"]), Set(["toolScope"]),
                path, add)
    haskey(governance, "policy") &&
        _check_policy(governance["policy"], _path_of(path, "policy"), add)
    haskey(governance, "toolScope") &&
        _check_tool_scope(governance["toolScope"], _path_of(path, "toolScope"), add)
    nothing
end

function _check_policy(value, path::Vector{Any}, add)
    policy = _as_dict(value)
    policy === nothing &&
        (add(path, "policy must be an object"); return nothing)
    _check_keys(policy, Set(["mode", "binding"]), Set(["mode"]), path, add)
    mode = get(policy, "mode", nothing)
    (mode isa AbstractString && mode in ("required", "none")) ||
        add(_path_of(path, "mode"), "unsupported policy mode")
    if haskey(policy, "binding") && !_nonempty_string(policy["binding"])
        add(_path_of(path, "binding"), "binding must be a non-empty string")
    end
    if mode == "required"
        haskey(policy, "binding") ||
            add(_path_of(path, "binding"), "required policy needs a binding")
    elseif mode == "none" && haskey(policy, "binding")
        add(_path_of(path, "binding"), "binding is not permitted for this policy mode")
    end
    nothing
end

function _check_tool_scope(value, path::Vector{Any}, add)
    scope = _as_dict(value)
    scope === nothing &&
        (add(path, "toolScope must be an object"); return nothing)
    _check_keys(scope, Set(["mode", "names"]), Set(["mode"]), path, add)
    mode = get(scope, "mode", nothing)
    (mode isa AbstractString && mode in ("none", "named", "all-registered")) ||
        add(_path_of(path, "mode"), "unsupported tool scope mode")
    if haskey(scope, "names")
        names = scope["names"]
        valid = names isa AbstractVector && !isempty(names) &&
            all(_nonempty_string, names) &&
            length(unique(String.(names))) == length(names)
        valid ||
            add(_path_of(path, "names"), "names must be a non-empty unique string array")
    end
    if mode == "named"
        haskey(scope, "names") ||
            add(_path_of(path, "names"), "named scope requires names")
    elseif haskey(scope, "names")
        add(_path_of(path, "names"), "names are not permitted for this scope mode")
    end
    nothing
end

function _check_tools(value, add)
    path = Any["agent", "tools"]
    value isa AbstractVector ||
        (add(path, "tools must be an array"); return nothing)
    for (index, item) in enumerate(value)
        entry_path = Any[path...; index - 1]
        tool = _as_dict(item)
        tool === nothing &&
            (add(entry_path, "tool entry must be an object"); continue)
        _check_keys(tool, Set(["name", "binding"]), Set(["name", "binding"]),
                    entry_path, add)
        for field in ("name", "binding")
            _nonempty_string(get(tool, field, nothing)) ||
                add(_path_of(entry_path, field), "$(field) must be a non-empty string")
        end
    end
    nothing
end

function _check_limits(value, add)
    path = Any["agent", "limits"]
    limits = _as_dict(value)
    limits === nothing &&
        (add(path, "limits must be an object"); return nothing)
    _check_keys(limits, Set(["maxSteps"]), Set{String}(), path, add)
    if haskey(limits, "maxSteps") && !_portable_int(limits["maxSteps"], min=1)
        add(_path_of(path, "maxSteps"), "maxSteps is outside the portable range")
    end
    nothing
end

function _check_requirements(value, add)
    path = Any["agent", "requirements"]
    value isa AbstractVector ||
        (add(path, "requirements must be an array"); return nothing)
    all(item -> item isa AbstractString, value) &&
        length(unique(String.(value))) == length(value) ||
        add(path, "requirements must be unique strings")
    for (index, item) in enumerate(value)
        (item isa AbstractString && occursin(_REQUIREMENT, String(item))) ||
            add(Any[path...; index - 1], "invalid capability identifier")
    end
    nothing
end

function _check_extensions(value, add)
    path = Any["extensions"]
    value isa AbstractVector ||
        (add(path, "extensions must be an array"); return nothing)
    for (index, item) in enumerate(value)
        entry_path = Any[path...; index - 1]
        extension = _as_dict(item)
        extension === nothing &&
            (add(entry_path, "extension entry must be an object"); continue)
        _check_keys(extension, Set(["id", "required", "config"]), Set(["id"]),
                    entry_path, add)
        id = get(extension, "id", nothing)
        (id isa AbstractString && occursin(_EXTENSION_ID, String(id))) ||
            add(_path_of(entry_path, "id"),
                "extension id must be a versioned stable identifier")
        haskey(extension, "required") && !(extension["required"] isa Bool) &&
            add(_path_of(entry_path, "required"), "required must be a boolean")
        haskey(extension, "config") && !(extension["config"] isa AbstractDict) &&
            add(_path_of(entry_path, "config"), "extension config must be a JSON object")
    end
    nothing
end

function _check_mcp_servers(value, add)
    path = Any["mcpServers"]
    value isa AbstractVector ||
        (add(path, "mcpServers must be an array"); return nothing)
    allowed_capabilities = Set(["tools.list", "tools.call", "tools.read"])
    for (index, item) in enumerate(value)
        entry_path = Any[path...; index - 1]
        server = _as_dict(item)
        server === nothing &&
            (add(entry_path, "MCP server entry must be an object"); continue)
        _check_keys(server, Set(["id", "transport", "required", "capabilities",
                                 "binding"]),
                    Set(["id", "transport", "binding"]), entry_path, add)
        id = get(server, "id", nothing)
        (id isa AbstractString && occursin(_MCP_ID, String(id))) ||
            add(_path_of(entry_path, "id"), "invalid MCP server id")
        get(server, "transport", nothing) == "host-bound" ||
            add(_path_of(entry_path, "transport"), "transport must be host-bound")
        haskey(server, "required") && !(server["required"] isa Bool) &&
            add(_path_of(entry_path, "required"), "required must be a boolean")
        _nonempty_string(get(server, "binding", nothing)) ||
            add(_path_of(entry_path, "binding"), "binding must be a non-empty string")
        if haskey(server, "capabilities")
            caps = server["capabilities"]
            valid = caps isa AbstractVector &&
                length(unique(String.(filter(item -> item isa AbstractString, caps)))) ==
                    length(caps) &&
                all(item -> item isa AbstractString &&
                           String(item) in allowed_capabilities, caps)
            valid ||
                add(_path_of(entry_path, "capabilities"),
                    "unsupported or duplicate MCP capability")
        end
    end
    nothing
end

function semantic_diagnostics(document::AbstractDict;
                             host_allow_no_policy::Bool=false)
    out = Diagnostic[]
    add(code::String, path::Vector{Any}, message::String) =
        push!(out, Diagnostic("semantics", code, path, message))
    doc = _as_dict(document)
    doc === nothing && return out
    contract = get(doc, "contractVersion", nothing)
    if contract isa AbstractString && occursin(_SEMVER, String(contract)) &&
       String(contract) != SUPPORTED_CONTRACT
        add("CONFIG_CONTRACT_UNSUPPORTED", Any["contractVersion"],
            "execution contract must match the installed release")
    end
    agent = _as_dict(get(doc, "agent", nothing))
    agent === nothing && return out
    governance = _as_dict(get(agent, "governance", nothing))
    governance === nothing && (governance = Dict{String,Any}())
    policy_value = get(governance, "policy", nothing)
    if policy_value === nothing
        add("CONFIG_POLICY_REQUIRED", Any["agent", "governance", "policy"],
            "policy must be explicitly configured or explicitly opted out")
    else
        policy = _as_dict(policy_value)
        if policy === nothing
            add("CONFIG_POLICY_REQUIRED", Any["agent", "governance", "policy"],
                "policy must be explicitly configured or explicitly opted out")
        else
            policy["mode"] == "none" && !host_allow_no_policy &&
                add("CONFIG_POLICY_NOT_PERMITTED",
                    Any["agent", "governance", "policy", "mode"],
                    "no-policy mode requires a trusted host opt-in")
            binding = get(policy, "binding", nothing)
            _nonempty_string(binding) && !_binding_safe(binding) &&
                add("CONFIG_BINDING_INVALID",
                    Any["agent", "governance", "policy", "binding"],
                    "binding must be a stable identifier, not a URL or path")
        end
    end
    declared_tools = Set{String}()
    duplicate_tools = Set{String}()
    tools = get(agent, "tools", Any[])
    if tools isa AbstractVector
        for (index, item) in enumerate(tools)
            tool = _as_dict(item)
            tool === nothing && continue
            name = get(tool, "name", nothing)
            if name isa AbstractString
                text = String(name)
                if text in declared_tools
                    push!(duplicate_tools, text)
                else
                    push!(declared_tools, text)
                end
            end
            binding = get(tool, "binding", nothing)
            _nonempty_string(binding) && !_binding_safe(binding) &&
                add("CONFIG_BINDING_INVALID",
                    Any["agent", "tools", index - 1, "binding"],
                    "binding must be a stable identifier, not a URL or path")
        end
    end
    for _ in sort(collect(duplicate_tools))
        add("CONFIG_DUPLICATE_TOOL", Any["agent", "tools"], "duplicate tool name")
    end
    scope = _as_dict(get(governance, "toolScope", nothing))
    if scope !== nothing && get(scope, "mode", nothing) == "named"
        names = get(scope, "names", Any[])
        if names isa AbstractVector
            for (index, name) in enumerate(names)
                (name isa AbstractString && !(String(name) in declared_tools)) &&
                    add("CONFIG_SCOPE_UNKNOWN_TOOL",
                        Any["agent", "governance", "toolScope", "names", index - 1],
                        "named scope references an undeclared tool")
            end
        end
    end
    declared_extensions = Set{String}()
    duplicate_extension = false
    extensions = get(doc, "extensions", Any[])
    if extensions isa AbstractVector
        for item in extensions
            extension = _as_dict(item)
            extension === nothing && continue
            id = get(extension, "id", nothing)
            if id isa AbstractString
                text = String(id)
                if text in declared_extensions
                    duplicate_extension = true
                else
                    push!(declared_extensions, text)
                end
            end
        end
    end
    duplicate_extension &&
        add("CONFIG_DUPLICATE_EXTENSION", Any["extensions"], "duplicate extension id")
    declared_servers = Set{String}()
    duplicate_server = false
    servers = get(doc, "mcpServers", Any[])
    if servers isa AbstractVector
        for (index, item) in enumerate(servers)
            server = _as_dict(item)
            server === nothing && continue
            id = get(server, "id", nothing)
            if id isa AbstractString
                text = String(id)
                if text in declared_servers
                    duplicate_server = true
                else
                    push!(declared_servers, text)
                end
            end
            binding = get(server, "binding", nothing)
            _nonempty_string(binding) && !_binding_safe(binding) &&
                add("CONFIG_BINDING_INVALID",
                    Any["mcpServers", index - 1, "binding"],
                    "binding must be a stable identifier, not a URL or path")
        end
    end
    duplicate_server &&
        add("CONFIG_DUPLICATE_MCP_SERVER", Any["mcpServers"],
            "duplicate MCP server id")
    out
end

function _stage_order(stage::String)
    stage == "parse" && return 0
    stage == "schema" && return 1
    stage == "semantics" && return 2
    stage == "binding" && return 3
    stage == "run" && return 4
    9
end

function sort_diagnostics(items::Vector{Diagnostic})
    sort!(items, by = item ->
        (_stage_order(item.stage), join(string.(item.path), "."), item.code))
end

function validate_document(document::AbstractDict;
                          host_allow_no_policy::Bool=false)
    items = Diagnostic[]
    append!(items, schema_diagnostics(document))
    append!(items, semantic_diagnostics(document;
        host_allow_no_policy=host_allow_no_policy))
    sort_diagnostics(items)
    items
end

function parse_config(data; host_allow_no_policy::Bool=false)
    document = try
        strict_parse_document(data)
    catch error
        error isa JsonParseException ||
            rethrow()
        return ParseResult(nothing,
            Diagnostic[Diagnostic("parse", error.code, Any[], error.message)])
    end
    diagnostics = validate_document(document;
        host_allow_no_policy=host_allow_no_policy)
    ParseResult(document, diagnostics)
end

function validate(data; host_allow_no_policy::Bool=false)
    parse_config(data; host_allow_no_policy=host_allow_no_policy).diagnostics
end

validate_bytes(bytes; host_allow_no_policy::Bool=false) =
    validate(bytes; host_allow_no_policy=host_allow_no_policy)

function validate_file(path::AbstractString; host_allow_no_policy::Bool=false)
    try
        bytes = read(path)
        length(bytes) > MAX_INPUT_BYTES &&
            return Diagnostic[Diagnostic("parse", "CONFIG_JSON_TOO_LARGE",
                Any[], "configuration exceeds the input limit")]
        return validate(bytes; host_allow_no_policy=host_allow_no_policy)
    catch error
        error isa ConfigError && rethrow()
        return Diagnostic[Diagnostic("parse", "CONFIG_JSON_INVALID",
            Any[], "configuration file could not be read")]
    end
end
