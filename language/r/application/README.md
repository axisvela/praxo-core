# R Retail Demand and Pricing Review Copilot

An AI-native R reference application for statistical demand forecasting and a
review-only pricing recommendation. The agent owns the primary workflow:
operator intent -> tenant-scoped sales and inventory reads -> deterministic
demand fit -> a draft pricing review -> separate human review.

This is not an automatic pricing or replenishment system. The host remains the
system of record for identity, persistence, approval and price/order effects.

## Why R

R is the natural fit for statistical forecasting, data frames, model evidence
and review-oriented reporting. This application exercises that fit without
moving the agent loop into a Python service.

## Workflow

1. The analyst asks for a demand forecast and a pricing review for one SKU.
2. The agent reads tenant-scoped sales history and inventory.
3. A deterministic linear monthly-trend forecast is fitted and backtested with
   residual RMSE.
4. The agent drafts a review-only price band with explicit assumptions.
5. A different reviewer approves or rejects the draft.
6. The agent never changes a price or places an order.

The scripted model is a deterministic test fixture, not evidence of statistical
validity or live-model reasoning.

## Tools and policy

| Tool | Effect | Policy |
| --- | --- | --- |
| `read_sales_history` | Read tenant-scoped synthetic history | Tenant and SKU must match |
| `read_inventory` | Read tenant-scoped inventory | History must be loaded first |
| `fit_demand_forecast` | Compute a deterministic forecast and RMSE | History must be loaded first |
| `draft_pricing_review` | Save a review-only draft | Forecast must exist; tenant scoped |
| `set_price` | Would change a live price | Not in agent scope; denied |
| `place_order` | Would create a production order | Not in agent scope; denied |

The governed `candidate_options` / `candidate_run` path requires a Policy and an
explicit named scope. The direct price/order tools are registered but outside the
scope, so an attempted call fails before any effect.

## Run and test

From the repository root:

```bash
Rscript language/r/application/run-tests.R
```

Expected: `R demand and pricing application tests passed`.

The tests cover an allowed draft, separate reviewer approval, direct price
remediation with zero effects, cross-tenant rejection, unknown-SKU failure,
invalid model output, self-review rejection and reviewer-role rejection.

## Limits

- Fixed synthetic history and inventory; no real POS, ERP, warehouse, competitor
  or pricing system.
- Linear trend only; no seasonality, promotion, elasticity, causal inference or
  uncertainty calibration. The forecast is review evidence, not a guarantee.
- In-memory drafts and fixture identity; no durable store, SSO or real approval
  system.
- No live model run, hosted service, external consumer or production deployment.
- The R framework is embedded from source in this application; this is not a registry
  installation.
