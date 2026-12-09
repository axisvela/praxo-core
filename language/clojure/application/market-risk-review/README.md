# Clojure Market Risk Review

A Clojure finance reference application that reads a fixed portfolio, validates it with clojure.spec, computes proposed exposure, and drafts a review-only rebalance. Trade execution remains host-owned.

## Ecosystem Fit

Clojure data-oriented finance; clojure.spec + Ring/Compojure seam. Identity, ticket/portfolio data, approval, and effects stay with the host.

## Verification

```bash
CLASSPATH=language/java/build/classes clojure language/clojure/application/market-risk-review/app.clj
```

## Limits

Fixed fixtures and deterministic models. No live provider, real customer/portfolio data, durable store, trade execution, message send, production identity, or portfolio acceptance.
