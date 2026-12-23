include("../tool/portable_config.jl")

const RepoRoot = abspath(joinpath(@__DIR__, "..", "..", ".."))
const PortableRoot = joinpath(RepoRoot, "spec", "proposals", "portable-config")
const PortableCandidate = PraxoCore.Candidate

mutable struct PortableScriptModel <: AbstractModel
    responses::Vector{Response}
end

function PraxoCore.AgentRuntime.generate(model::PortableScriptModel, request::Request)
    popfirst!(model.responses)
end

struct PortableAllowPolicy <: AbstractPolicy end
PraxoCore.AgentRuntime.authorize(::PortableAllowPolicy, ::Action) = Decision(true, "")

struct PortableDenyToolPolicy <: AbstractPolicy end
function PraxoCore.AgentRuntime.authorize(::PortableDenyToolPolicy, action::Action)
    action.kind == "tool.invoke" ? Decision(false, "denied") : Decision(true, "")
end

@testset "portable config" begin
    for manifest_name in ("manifest.json", "mcp-manifest.json")
        manifest = Json.parse_json(read(joinpath(PortableRoot, "fixtures", manifest_name), String))
        for item in manifest["cases"]
            diagnostics = PortableConfig.validate_bytes(
                read(joinpath(PortableRoot, item["file"])),
                allow_no_policy=get(item, "hostAllowNoPolicy", false),
            )
            @test isempty(diagnostics) == item["valid"]
            keys = Set("$(entry.stage)/$(entry.code)" for entry in diagnostics)
            for expected in get(item, "expect", Any[])
                @test "$(expected["stage"])/$(expected["code"])" in keys
            end
        end
    end

    calls = Ref(0)
    tool = FuncTool("catalog.lookup", "catalog.lookup", arguments -> begin
        calls[] += 1
        arguments
    end)
    bindings = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([
            Response(PraxoCore.message_assistant("", [ToolCall("c1", "catalog.lookup", Dict{String,Any}())])),
            Response(PraxoCore.message_assistant("done")),
        ]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> id in ["final-tool-reauthorization"],
        id -> false,
        (id, config) -> nothing,
    )
    loaded = PortableConfig.load(
        read(joinpath(PortableRoot, "example.catalog-read.json"), String),
        bindings,
    )
    result = PortableCandidate.run(loaded.runner, Session("s"), "go")
    @test result.output == "done"
    @test calls[] == 1

    denied_calls = Ref(0)
    denied_tool = FuncTool("catalog.lookup", "catalog.lookup", arguments -> begin
        denied_calls[] += 1
        arguments
    end)
    denied = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([
            Response(PraxoCore.message_assistant("", [ToolCall("c1", "catalog.lookup", Dict{String,Any}())])),
            Response(PraxoCore.message_assistant("done")),
        ]),
        (name, binding) -> denied_tool,
        binding -> PortableDenyToolPolicy(),
        id -> id in ["final-tool-reauthorization"],
        id -> false,
        (id, config) -> nothing,
    )
    denied_loaded = PortableConfig.load(
        read(joinpath(PortableRoot, "example.catalog-read.json"), String),
        denied,
    )
    denied_error = try
        PortableCandidate.run(denied_loaded.runner, Session("s"), "go")
        nothing
    catch caught
        caught
    end
    @test denied_error isa PortableCandidate.ExecutionFailure
    @test denied_error.code == "AGENT_POLICY_DENIED"
    @test denied_calls[] == 0

    extension_data = read(joinpath(PortableRoot, "valid/with-extensions.json"), String)
    missing = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> false,
        id -> false,
        (id, config) -> nothing,
    )
    extension_error = try
        PortableConfig.load(extension_data, missing)
        nothing
    catch caught
        caught
    end
    @test extension_error isa PortableConfig.ConfigError
    @test any(item -> item.code == "CONFIG_EXTENSION_UNSUPPORTED", extension_error.diagnostics)

    optional = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> false,
        id -> id == "middleware.pii-redaction.v1",
        (id, config) -> nothing,
    )
    optional_loaded = PortableConfig.load(extension_data, optional)
    @test optional_loaded.report.extensions == ["middleware.pii-redaction.v1"]
    @test optional_loaded.report.skipped_extensions == ["memory.vector.v1"]

    resolved = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> false,
        id -> id in ["middleware.pii-redaction.v1", "memory.vector.v1"],
        (id, config) -> nothing,
    )
    resolved_loaded = PortableConfig.load(extension_data, resolved)
    @test isempty(resolved_loaded.report.skipped_extensions)
    @test "memory.vector.v1" in resolved_loaded.report.extensions

    @test any(item -> item.code == "CONFIG_JSON_TOO_LARGE",
        PortableConfig.validate(repeat(" ", (1 << 20) + 1)))
    @test any(item -> item.code == "CONFIG_JSON_TOO_DEEP",
        PortableConfig.validate("{\"agent\":" * repeat("[", 65) * repeat("]", 65) * "}"))

    no_limits = "{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.3.0\"," *
        "\"agent\":{\"model\":{\"adapter\":\"reference\",\"model\":\"fixture\"}," *
        "\"governance\":{\"policy\":{\"mode\":\"none\"},\"toolScope\":{\"mode\":\"none\"}}}}"
    ceiling_bindings = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> false,
        id -> false,
        (id, config) -> nothing,
    )
    ceiling_error = try
        PortableConfig.load(no_limits, ceiling_bindings;
            allow_no_policy=true, max_steps_ceiling=4)
        nothing
    catch caught
        caught
    end
    @test ceiling_error isa PortableConfig.ConfigError
    @test any(item -> item.code == "CONFIG_LIMIT_EXCEEDS_CEILING",
        ceiling_error.diagnostics)

    mcp_data = read(joinpath(PortableRoot, "valid/with-mcp-servers.json"), String)
    mcp_servers = Dict{String,Any}()
    mcp_bindings = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> id == "final-tool-reauthorization",
        id -> false,
        (id, config) -> nothing,
        (id, binding) -> get(mcp_servers, binding, nothing),
    )
    mcp_error = try
        PortableConfig.load(mcp_data, mcp_bindings)
        nothing
    catch caught
        caught
    end
    @test mcp_error isa PortableConfig.ConfigError
    @test any(item -> item.stage == "binding" && item.code == "CONFIG_BINDING_UNRESOLVED",
        mcp_error.diagnostics)
    mcp_servers["calendar.remote.v1"] = (
        id="calendar.calendar-read.v1",
        binding="calendar.remote.v1",
        capabilities=["tools.list", "tools.call"],
    )
    mcp_loaded = PortableConfig.load(mcp_data, mcp_bindings)
    @test mcp_loaded.report.mcp_servers == ["calendar.calendar-read.v1"]
    @test isempty(mcp_loaded.report.skipped_mcp_servers)

    optional_document = Json.parse_json(read(
        joinpath(PortableRoot, "valid/with-mcp-servers.json"), String))
    optional_document["mcpServers"][1]["required"] = false
    optional_servers = Dict{String,Any}()
    optional_mcp_bindings = PortableConfig.Bindings(
        (adapter, name) -> PortableScriptModel([Response(PraxoCore.message_assistant("done"))]),
        (name, binding) -> tool,
        binding -> PortableAllowPolicy(),
        id -> id == "final-tool-reauthorization",
        id -> false,
        (id, config) -> nothing,
        (id, binding) -> get(optional_servers, binding, nothing),
    )
    optional_mcp_loaded = PortableConfig.load(
        Json.stringify(optional_document), optional_mcp_bindings)
    @test isempty(optional_mcp_loaded.report.mcp_servers)
    @test optional_mcp_loaded.report.skipped_mcp_servers == ["calendar.calendar-read.v1"]
end
