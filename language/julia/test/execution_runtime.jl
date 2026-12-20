@testset "Execution deadline and outcome ledger" begin
    ledger = MemoryOutcomeLedger()
    options = cand_options(cand_static("done"); policy=CandPolicy(true),
                           scope=String[], deadline_ms=1000,
                           outcome_ledger=ledger)
    result = cand_run(options)
    @test result.output == "done"
    @test !deadline_active()
    records = all_records(ledger)
    @test length(records) == 1
    @test records[1].state == "succeeded"
    @test records[1].reason == "OK"
    @test records[1].effect_certainty == "unknown"
    @test !records[1].retry_authorized

    expired_ledger = MemoryOutcomeLedger()
    slow = CandModel((request, call) -> begin
        while !deadline_expired()
        end
        Response(CandModels.message_assistant("late"))
    end)
    expired = cand_options(slow; policy=CandPolicy(true), scope=String[],
                           deadline_ms=1, outcome_ledger=expired_ledger)
    failure = candidate_failure("AGENT_DEADLINE_EXCEEDED", "run.execute",
                                () -> cand_run(expired))
    @test failure.effect_certainty == "unknown"
    @test !deadline_active()
    expired_records = all_records(expired_ledger)
    @test length(expired_records) == 1
    @test expired_records[1].state == "failed"
    @test expired_records[1].reason == "AGENT_DEADLINE_EXCEEDED"

    cancel_ledger = MemoryOutcomeLedger()
    cancelled = cand_options(cand_static("done"); policy=CandPolicy(true),
                             scope=String[], outcome_ledger=cancel_ledger)
    cancelled.cancellation = () -> true
    candidate_failure("AGENT_CANCELLED", "run.execute", () -> cand_run(cancelled))
    cancel_records = all_records(cancel_ledger)
    @test length(cancel_records) == 1
    @test cancel_records[1].state == "cancelled"
    @test cancel_records[1].reason == "AGENT_CANCELLED"

    secondary = cand_options(cand_static("done"); policy=CandPolicy(true),
                             scope=String[])
    secondary.base.model = CandModel((request, call) -> error("model failed"))
    push!(secondary.base.middleware, CandMiddleware(after = (result, error) -> begin
        error("cleanup failed")
    end))
    secondary.base.outcome_ledger = record -> error("ledger failed")
    primary = candidate_failure("AGENT_MODEL_FAILED", "model.generate",
                                () -> cand_run(secondary))
    @test primary.cause !== nothing
    @test length(secondary_errors(primary)) >= 2

    @test_throws ArgumentError validate_outcome_record(
        outcome_record("", "s", "failed", "X"))
    @test_throws ArgumentError validate_outcome_record(
        OutcomeRecord("r", "s", "failed", "X", "unknown", true))

    agent_ledger = MemoryOutcomeLedger()
    agent = Agent(AgentOptions(cand_static("done"); deadline_ms=1000,
                               outcome_ledger=agent_ledger))
    legacy = PraxoCore.run_agent(agent, Session("legacy"), "go")
    @test legacy.output == "done"
    @test !deadline_active()
    @test length(all_records(agent_ledger)) == 1
    @test all_records(agent_ledger)[1].state == "succeeded"
end
