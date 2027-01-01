# Multi-Agent Delegation Recipe (Go)

This recipe exercises the public governed delegation facade in `contract04`:
trusted root construction, policy-inheriting launch, shared model budgets, wait,
cancel, and bounded close over deterministic fake models and no external model service.

**Evidence level: L1 contract recipe.** It demonstrates the delegation manager's
local task semantics. It does not prove durable child execution, remote agent
identity, cross-process recovery, or product multi-agent safety. See the
[multi-agent guide](../../../../../docs/guides/multi-agent.md) and the
[test and evidence taxonomy](../../../../../docs/project/evaluation/test-and-evidence-taxonomy.md).

Run from this directory:

```sh
GOWORK=off go test -mod=readonly -v ./...
```

The tests show:

- launch requires a trusted parent handle and rejects reset fields;
- completion, failure and cancellation states;
- bounded close reports incomplete while entered work is still active;
- siblings share one cumulative model-call budget;
- Wait honors context cancellation and rejects unknown or root handles.

From the repository root, `python -m scripts.consumers.go.test_go_multi_agent_recipe -v`
repeats the checks in a fresh temporary module using the published package.
