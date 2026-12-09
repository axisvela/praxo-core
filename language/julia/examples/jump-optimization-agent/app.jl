using PraxoCore
using JuMP
using HiGHS

const SCENARIO = "plan-100"
const INFEASIBLE = "plan-100-infeasible"
const TENANT = "factory-ops"
const PRODUCTS = ["alpha", "beta"]

mutable struct PlanState
    tenant::String
    solves::Int
    drafts::Int
    writes::Int
    last_solution::Union{Nothing,Dict{String,Any}}
end

PlanState(tenant::String) = PlanState(tenant, 0, 0, 0, nothing)

struct PlanModel <: PraxoCore.AbstractModel
    mode::String
end

function PraxoCore.generate(model::PlanModel, request::PraxoCore.Request)
    tools = filter(message -> message.role == PraxoCore.Roles.TOOL, request.messages)
    if model.mode == "direct"
        return PraxoCore.Response(PraxoCore.Models.message_assistant("", [
            PraxoCore.ToolCall("apply-1", "apply_plan", Dict("scenario" => SCENARIO)),
        ]))
    elseif model.mode == "other"
        return PraxoCore.Response(PraxoCore.Models.message_assistant("", [
            PraxoCore.ToolCall("solve-1", "solve_plan", Dict("scenario" => "plan-200")),
        ]))
    elseif isempty(tools)
        scenario = model.mode == "infeasible" ? INFEASIBLE : SCENARIO
        return PraxoCore.Response(PraxoCore.Models.message_assistant("", [
            PraxoCore.ToolCall("solve-1", "solve_plan", Dict("scenario" => scenario)),
        ]))
    elseif length(tools) == 1
        content = tools[1].content
        occursin("infeasible", lowercase(content)) &&
            return PraxoCore.Response(PraxoCore.Models.message_assistant(
                "The fixed plan is infeasible; review the capacity and demand assumptions.",
            ))
        return PraxoCore.Response(PraxoCore.Models.message_assistant("", [
            PraxoCore.ToolCall("review-1", "draft_plan_review",
                     Dict("scenario" => SCENARIO, "action" => "review_plan")),
        ]))
    end
    return PraxoCore.Response(PraxoCore.Models.message_assistant(
        "The fixed plan is solved; the allocation remains review-only.",
    ))
end

struct PlanPolicy <: PraxoCore.AbstractPolicy
    tenant::String
end

function PraxoCore.authorize(policy::PlanPolicy, action::PraxoCore.Action)
    policy.tenant == TENANT || return PraxoCore.Decision(false, "tenant mismatch")
    action.kind == "model.generate" && return PraxoCore.Decision(true, "fixture generation")
    action.kind == "tool.invoke" ||
        return PraxoCore.Decision(false, "unsupported action")
    args = action.arguments === nothing ? Dict{String,Any}() : action.arguments
    scenario = get(args, "scenario", "")
    if action.tool_name == "solve_plan"
        return PraxoCore.Decision(scenario in (SCENARIO, INFEASIBLE),
                        "only fixed plan fixtures are allowed")
    elseif action.tool_name == "draft_plan_review"
        return PraxoCore.Decision(scenario == SCENARIO && get(args, "action", "") == "review_plan",
                        "only review-only plan drafts are allowed")
    end
    return PraxoCore.Decision(false, "apply_plan is not part of the agent path")
end

function solve_plan(state::PlanState, scenario::String)
    scenario in (SCENARIO, INFEASIBLE) || error("unknown plan fixture")
    state.solves += 1
    model = Model(HiGHS.Optimizer)
    set_silent(model)
    @variable(model, 0 <= x[1:2])
    @constraint(model, x[1] <= 8)
    @constraint(model, x[2] <= 4)
    @constraint(model, x[1] + x[2] >= 10)
    @objective(model, Max, 3x[1] + 2x[2])
    if scenario == INFEASIBLE
        @constraint(model, x[1] <= 1)
    end
    optimize!(model)
    status = termination_status(model)
    if status != OPTIMAL
        return Dict{String,Any}(
            "status" => "infeasible",
            "termination" => string(status),
            "scenario" => scenario,
            "solver" => "HiGHS",
            "validated" => true,
        )
    end
    allocation = value.(x)
    total = sum(allocation)
    total >= 10 - 1e-6 || error("allocation validation failed")
    any(allocation .> [8, 4] .+ 1e-6) && error("capacity validation failed")
    solution = Dict{String,Any}(
        "status" => "optimal",
        "scenario" => scenario,
        "solver" => "HiGHS",
        "objective" => objective_value(model),
        "allocation" => [PRODUCTS[1] => allocation[1], PRODUCTS[2] => allocation[2]],
        "demand" => total,
        "validated" => true,
    )
    state.last_solution = solution
    return solution
end

function solve_tool(state::PlanState)
    return PraxoCore.FuncTool("solve_plan",
        "Solve a fixed JuMP/HiGHS production allocation fixture; no arbitrary model code.",
        args -> solve_plan(state, get(args, "scenario", "")))
end

function draft_tool(state::PlanState)
    return PraxoCore.FuncTool("draft_plan_review",
        "Draft a review-only production plan; never applies or deploys it.",
        args -> begin
            state.drafts += 1
            get(args, "action", "") == "review_plan" || error("unsupported draft action")
            Dict{String,Any}(
                "review_id" => "plan-review-100",
                "scenario" => SCENARIO,
                "status" => "draft_only",
                "review_required" => true,
                "deployments" => 0,
            )
        end)
end

function apply_tool(state::PlanState)
    return PraxoCore.FuncTool("apply_plan",
        "Would apply the plan; always denied.",
        args -> begin
            state.writes += 1
            Dict{String,Any}("applied" => true)
        end)
end

function run_plan(mode::String; tenant::String=TENANT)
    state = PlanState(tenant)
    registry = PraxoCore.ToolRegistry()
    PraxoCore.AgentRuntime.register!(registry, solve_tool(state))
    PraxoCore.AgentRuntime.register!(registry, draft_tool(state))
    PraxoCore.AgentRuntime.register!(registry, apply_tool(state))
    options = PraxoCore.AgentOptions(PlanModel(mode))
    options.tools = registry
    options.allowed_tools = ["solve_plan", "draft_plan_review", "apply_plan"]
    options.policy = PlanPolicy(tenant)
    options.require_policy = true
    options.require_tool_scope = true
    options.max_steps = 5
    result = nothing
    caught = nothing
    try
        result = PraxoCore.run_agent(PraxoCore.Agent(options), PraxoCore.Session("jump-plan-review"),
            "Solve the fixed production allocation and draft a review-only plan.")
    catch error
        caught = error
    end
    state.writes == 0 || error("unexpected plan application")
    return (result=result, error=caught, state=state)
end

function test()
    ok = run_plan("normal")
    ok.error === nothing || error("success path failed: $(ok.error)")
    ok.state.solves == 1 || error("expected one solve")
    ok.state.drafts == 1 || error("expected one draft")
    ok.state.last_solution["status"] == "optimal" || error("expected optimal solution")
    ok.state.last_solution["validated"] === true || error("expected validation")
    isapprox(ok.state.last_solution["objective"], 32; atol=1e-6) || error("unexpected objective")

    infeasible = run_plan("infeasible")
    infeasible.error === nothing || error("infeasible path failed: $(infeasible.error)")
    infeasible.state.solves == 1 || error("expected one infeasible solve")
    infeasible.state.drafts == 0 || error("infeasible plan must not draft")
    infeasible.result.output |> lowercase |> x -> occursin("infeasible", x) ||
        error("infeasible output missing")

    denied = run_plan("direct")
    denied.error !== nothing || error("apply path was not denied")
    denied.state.solves == 0 || error("apply must not solve")
    denied.state.writes == 0 || error("apply must not write")

    other = run_plan("other")
    other.error !== nothing || error("out-of-scope scenario was not denied")
    other.state.solves == 0 || error("other scenario must not solve")

    println("Julia JuMP/HiGHS reference application: review-only checks passed")
end

if "--test" in ARGS
    test()
else
    outcome = run_plan("normal")
    outcome.error === nothing || error("plan review failed: $(outcome.error)")
    println(outcome.result.output)
end

