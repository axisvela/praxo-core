# Lua Irrigation Plan Review

A native Lua reference application that evaluates fixed soil and weather observations and drafts a review-only bounded irrigation request. It never commands a valve or drone and does not provide agronomic advice.

## Workflow

1. Read the fixed `field-100` soil/weather fixture.
2. Draft a 400-litre `draft_only` request with zero valve/drone commands.
3. Deny `field-200` before the read.
4. Fail after one read when the field store is unavailable.

## Run

```bash
lua language/lua/application/irrigation-plan-review/app.lua --test
```

## Limits

Fixed fixture and deterministic model. No live provider, production data, durable store, real device/actuator effect, independent consumer, or portfolio acceptance.
