mutable struct CandMetadataTool <: PraxoCore.AgentRuntime.AbstractTool
    failure::Any
    metadata_calls::Int
    calls::Int
end

function PraxoCore.AgentRuntime.tool_name(tool::CandMetadataTool)
    tool.metadata_calls += 1
    throw(tool.failure)
end

function PraxoCore.AgentRuntime.invoke(tool::CandMetadataTool, arguments::Dict{String,Any})
    tool.calls += 1
end

@testset "Julia deferred assembly metadata" begin
    native = ErrorException("metadata credential")
    tool = CandMetadataTool(native, 0, 0)
    registry = ToolRegistry()
    registry.tools["echo"] = tool
    model = cand_static("done")
    source = cand_options(model; allow_all_tools=true, tools=registry)
    runner = Candidate.Runner(source)
    invoke = () -> Candidate.run(runner, Session("metadata"), "go")
    candidate_failure("AGENT_POLICY_REQUIRED", "run.validate", invoke)
    source.base.policy = CandPolicy(true)
    source.base.require_tool_scope = true
    candidate_failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", invoke)
    source.base.require_tool_scope = false
    source.scope = String[]
    candidate_failure("AGENT_INVALID_OPTIONS", "run.validate", invoke)
    source.scope = nothing
    tool.failure = ErrorException("must not resnapshot")
    for _ in 1:2
        failure = candidate_failure("AGENT_INVALID_OPTIONS", "run.validate", invoke)
        @test failure.cause === native
    end
    @test tool.metadata_calls == 1
    @test model.calls == 0
    @test tool.calls == 0
    tool.failure = InterruptException()
    @test_throws InterruptException Candidate.Runner(source)
    tool.failure = "non-exception"
    try
        Candidate.Runner(source)
        @test false
    catch error
        @test error === tool.failure
    end
end
