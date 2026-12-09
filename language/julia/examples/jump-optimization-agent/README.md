# JuMP + HiGHS Production Plan Review

A Julia reference example for governed optimization. JuMP builds a fixed
production-allocation model and HiGHS solves it; PraxoCore supplies the policy,
tool scope, review-only draft, and execution boundary.

This is not an autonomous solver that accepts arbitrary generated Julia code.
The model template and scenario identifiers are fixed. The agent chooses when to
call `solve_plan` and `draft_plan_review`; it cannot apply a plan.

## Workflow

1. `solve_plan` solves `plan-100` or the fixed `plan-100-infeasible` fixture.
2. The application checks `termination_status`, primal status, capacity, demand,
   and objective evidence. Infeasible results return an explicit status.
3. `draft_plan_review` returns `draft_only` with `deployments=0`.
4. `apply_plan` is registered for denial testing and is never allowed by policy.

Checkpoints are workflow recovery hints, not live solver state or exactly-once
execution. A host that resumes an optimization must replay or persist solver
state itself.

## Run

From the repository root:

```bash
julia --project=language/julia/examples/jump-optimization-agent \
  -e 'using Pkg; Pkg.instantiate()'
julia --project=language/julia/examples/jump-optimization-agent \
  language/julia/examples/jump-optimization-agent/app.jl --test
```

Expected test output:

```text
Julia JuMP/HiGHS reference application: review-only checks passed
```

The first command may download JuMP, MathOptInterface, and HiGHS artifacts.

## Limits

- Fixed two-product model, capacities, demand, and objective only.
- Deterministic fixture model; no live provider, arbitrary model code, real
  factory data, solver-time campaign, deployment, or portfolio acceptance.
- HiGHS provides the numerical solve; the agent does not replace the solver.
- No claim of production planning quality, infeasibility proof, or exactly-once
  recovery.
