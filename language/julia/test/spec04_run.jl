include("spec04_support.jl")
include("spec04_mcp.jl")
include("spec04_governance.jl")
include("spec04_config.jl")
include("spec04_delegation.jl")
include("spec04_delegation_agent.jl")
include("spec04_lifecycle.jl")

function spec04_run_all()
    spec04_governance_tests()
    spec04_config_tests()
    spec04_delegation_tests()
    spec04_delegation_agent_tests()
    spec04_lifecycle_tests()
    println("SPEC04 Julia native suite passed: governance=11 manifest=40 " *
            "scenarios=8 traces=17 realAgent=8 concurrency=1 lifecycle=6 MCP=10")
    nothing
end
