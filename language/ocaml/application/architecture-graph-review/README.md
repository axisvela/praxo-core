# OCaml Architecture Graph Review

A native OCaml reference application that compares a fixed application/API graph with stated standards and drafts review-only change findings. It does not scan a production CMDB or block changes.

## Workflow

1. Read the fixed `graph-100` fixture.
2. Draft `draft_only` change findings with zero blocks.
3. Deny `graph-200` before the graph tool runs.
4. Return `GRAPH_UNAVAILABLE` after one read when the fixture fails.

## Run

```bash
cd language/ocaml/application/architecture-graph-review && ocaml unix.cma review.ml --test
```

## Limits

Fixed fixture and deterministic model. No live provider, production data, durable store, real device/actuator effect, independent consumer, or portfolio acceptance.
