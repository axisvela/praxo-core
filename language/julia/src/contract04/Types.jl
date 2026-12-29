const SUPPORTED_CONTRACT = "0.4.0"
const LEGACY_CONTRACT = "0.3.0"

struct Diagnostic
    stage::String
    code::String
    path::Vector{Any}
    message::String
end

Diagnostic(stage::String, code::String) =
    Diagnostic(stage, code, Any[], code)

struct ConfigError <: Exception
    diagnostics::Vector{Diagnostic}
    cleanup_diagnostics::Vector{Diagnostic}
    report::Any
end

ConfigError(diagnostics::Vector{Diagnostic}) =
    ConfigError(diagnostics, Diagnostic[], nothing)

Base.showerror(io::IO, error::ConfigError) =
    print(io, join(["$(item.stage)/$(item.code)" for item in error.diagnostics], "; "))

primary_code(error::ConfigError) =
    isempty(error.diagnostics) ? "" : error.diagnostics[1].code

struct ParseResult
    document::Union{Nothing,Dict{String,Any}}
    diagnostics::Vector{Diagnostic}
end

is_valid(result::ParseResult) = isempty(result.diagnostics)

struct McpServerBinding
    id::String
    binding::String
    capabilities::Set{String}
    value::Any
end

function McpServerBinding(id::AbstractString, binding::AbstractString;
                          capabilities=String[], value=nothing)
    caps = Set{String}(String[String(item) for item in capabilities])
    McpServerBinding(String(id), String(binding), caps, value)
end

struct McpPlan
    binding::McpServerBinding
    open::Union{Nothing,Function}
    close::Union{Nothing,Function}
end

McpPlan(binding::McpServerBinding; open=nothing, close=nothing) =
    McpPlan(binding, open, close)

struct McpAbsentException <: Exception
    message::String
end

McpAbsentException() = McpAbsentException("MCP binding is absent")

struct PartialResourceException <: Exception
    resource::Any
end

struct ExtensionPlan
    id::String
    version::String
    digest::String
end

ExtensionPlan(id::AbstractString; version::AbstractString="1.0.0",
              digest::AbstractString="") =
    ExtensionPlan(String(id), String(version), String(digest))

struct ExtensionInstaller
    plan::Union{Nothing,Function}
    verify::Union{Nothing,Function}
    install::Union{Nothing,Function}
    activate::Union{Nothing,Function}
    cleanup::Union{Nothing,Function}
end

ExtensionInstaller(; plan=nothing, verify=nothing, install=nothing,
                   activate=nothing, cleanup=nothing) =
    ExtensionInstaller(plan, verify, install, activate, cleanup)

is_complete(installer::ExtensionInstaller) =
    installer.plan !== nothing && installer.verify !== nothing &&
    installer.install !== nothing && installer.activate !== nothing &&
    installer.cleanup !== nothing

struct ModelHints
    base_url::Union{Nothing,String}
    credential_env::Union{Nothing,String}
    timeout_ms::Union{Nothing,Int}
end

struct Bindings
    model::Function
    tool::Function
    policy::Function
    supports_capability::Function
    mcp_resolver::Union{Nothing,Function}
    mcp_servers::Dict{String,Any}
    supports_extension::Function
    extension_installer::Union{Nothing,ExtensionInstaller}
end

function Bindings(; model=nothing, tool=nothing, policy=nothing,
                  capabilities=nothing, supports_capability=nothing,
                  mcp_servers=Dict{String,Any}(), mcp_planner=nothing,
                  mcp_server=nothing, supports_extension=nothing,
                  extension_installer=nothing)
    model_fn = model === nothing ? (_, _, _) -> nothing : model
    tool_fn = tool === nothing ? (_, _) -> nothing : tool
    policy_fn = policy === nothing ? _ -> nothing : policy
    capability_predicate = if supports_capability !== nothing
        supports_capability
    else
        allowed = Set{String}(String[String(item) for item in
            (capabilities === nothing ? String[] : capabilities)])
        id -> String(id) in allowed
    end
    resolver = if mcp_planner !== nothing
        mcp_planner
    elseif mcp_server !== nothing
        mcp_server
    else
        nothing
    end
    extension_predicate = if supports_extension !== nothing
        supports_extension
    else
        id -> extension_installer !== nothing
    end
    server_table = Dict{String,Any}()
    for (key, value) in mcp_servers
        server_table[String(key)] = value
    end
    Bindings(model_fn, tool_fn, policy_fn, capability_predicate, resolver,
             server_table, extension_predicate, extension_installer)
end

struct FunctionPolicy <: AbstractPolicy
    func::Function
end

function authorize(policy::FunctionPolicy, action::Action)
    decision = policy.func(action)
    decision isa Decision ||
        throw(PraxoError("AGENT_POLICY_FAILED", "policy: invalid decision"))
    decision
end

mutable struct AssemblyReport
    extensions::Vector{String}
    skipped_extensions::Vector{String}
    mcp_servers::Vector{String}
    skipped_mcp_servers::Vector{String}
    revision::String
    definition_digest::String
end

AssemblyReport() = AssemblyReport(String[], String[], String[], String[], "", "")
