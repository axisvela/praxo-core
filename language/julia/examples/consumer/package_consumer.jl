using Pkg

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))

function stage_package(destination)
    mkpath(destination)
    cp(joinpath(ROOT, "Project.toml"), joinpath(destination, "Project.toml"))
    cp(joinpath(ROOT, "src"), joinpath(destination, "src"))
    isfile(joinpath(ROOT, "LICENSE")) &&
        cp(joinpath(ROOT, "LICENSE"), joinpath(destination, "LICENSE"))
    destination
end

const sandbox = mktempdir()
const staged = stage_package(joinpath(sandbox, "PraxoCore"))
const environment = joinpath(sandbox, "consumer")
mkpath(environment)
write(joinpath(environment, "Project.toml"), "")
Pkg.offline(true)
Pkg.activate(environment; io=devnull)
Pkg.develop(path=staged; io=devnull)
Pkg.instantiate(io=devnull)

using PraxoCore

const Candidate = PraxoCore.Candidate

struct PackageFixtureModel <: AbstractModel
    target::String
end

function PraxoCore.AgentRuntime.generate(model::PackageFixtureModel, request::Request)
    if !isempty(request.messages) && request.messages[end].role == Roles.TOOL
        return Response(PraxoCore.Models.message_assistant("recorded"))
    end
    call = ToolCall("record-1", "record", Dict{String,Any}("target" => model.target))
    Response(PraxoCore.Models.message_assistant("", [call]))
end

struct PackagePolicy <: AbstractPolicy end

function PraxoCore.AgentRuntime.authorize(::PackagePolicy, action::Action)
    if action.kind == "model.generate"
        return Decision(true, "model generation")
    elseif action.kind == "tool.invoke"
        target = action.arguments === nothing ? nothing : get(action.arguments, "target", nothing)
        if action.tool_name == "record" && target == "public"
            return Decision(true, "public target")
        end
        return Decision(false, "only the public target is permitted")
    end
    Decision(false, "unsupported action")
end

function run_case(target::String)
    effects = Ref(0)
    tool = FuncTool("record", "Record a target in an in-memory counter.", args -> begin
        effects[] += 1
        "recorded"
    end)
    registry = ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry, tool)
    base = AgentOptions(PackageFixtureModel(target))
    base.tools = registry
    base.policy = PackagePolicy()
    options = Candidate.Options(base; scope=["record"])
    result = nothing
    caught = nothing
    try
        result = Candidate.run(Candidate.Runner(options), Session("consumer-" * target), "go")
    catch error
        caught = error
    end
    (result=result, error=caught, effects=effects[])
end

function fail(message)
    println(stderr, "packaged consumer: ", message)
    exit(1)
end

allow = run_case("public")
if allow.error !== nothing || allow.result === nothing ||
   allow.result.output != "recorded" || allow.effects != 1
    fail("allow verification failed: error=" * (allow.error === nothing ? "<none>" :
         sprint(showerror, allow.error)) * " effects=" * string(allow.effects))
end
println("packaged allow: recorded; effects=1")

deny = run_case("private")
if !(deny.error isa Candidate.ExecutionFailure) ||
   deny.error.code != "AGENT_POLICY_DENIED" || deny.effects != 0
    fail("deny verification failed: error=" * (deny.error === nothing ? "<none>" :
         sprint(showerror, deny.error)) * " effects=" * string(deny.effects))
end
println("packaged deny: policy rejected; effects=0")
