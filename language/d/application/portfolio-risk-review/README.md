# D Portfolio Risk Review

A native D reference application that reads a fixed portfolio, computes proposed-order exposure, and drafts a review-only order. It fits an existing D service or CLI and can be hosted behind vibe.d or Hunt without moving identity, market data, or trade execution into the framework.

## Ecosystem Fit

Primary host ecosystem: vibe.d/Hunt (DUB package). The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
dmd -c -Ilanguage/d/source language/d/application/portfolio-risk-review/risk.d -of=build/portfolio-risk-review.o
```

## Limits

Source/object compile only; no trade execution, live market data, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
