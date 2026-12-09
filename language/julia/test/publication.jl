@testset "Publication regressions" begin
    @test PraxoCore.put! === Base.put!
    channel = Channel{String}(1)
    @test put!(channel, "channel") == "channel"
    @test take!(channel) == "channel"
    store = MemoryStore()
    record = MemoryRecord(content = "memory")
    @test put!(store, "session", record) === record
    @test search(store, "session", "memory", 1) == [record]

    tools = ToolRegistry()
    tool = FuncTool("echo", "Echo", identity)
    @test register!(tools, tool) === tool
    @test tools.tools["echo"] === tool
    @test PraxoCore.AgentRuntime.register! === PraxoCore.Runtime.register!
    allowlist = CheckpointAllowlist()
    register!(allowlist, "example")
    @test unmarshal(allowlist, marshal(allowlist, "example", "ok")) == "ok"

    options = AgentOptions(StaticModel("done"))
    options.tools = tools
    options.allowed_tools = ["echo"]
    @test run_agent(Agent(options), Session("publication"), "hi").output == "done"
end
