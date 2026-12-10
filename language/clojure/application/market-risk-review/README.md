# Clojure Market Risk Review

A Clojure finance reference application that reads a fixed portfolio, validates it with clojure.spec, computes proposed exposure, and drafts a review-only rebalance. Trade execution remains host-owned.

## Ecosystem Fit

Clojure data-oriented finance; clojure.spec + Ring/Compojure seam. Identity, ticket/portfolio data, approval, and effects stay with the host.

## Governance

The application inherits the Java Core `Agent`/`AgentOptions` enforcement for
`requirePolicy`, `requireToolScope`, `allowedTools`/`ToolScope`, policy
decisions, and step limits. The Clojure `Hook` only narrows account and tool
access; it does not replace or widen the Java Core governance assembly.

## Verification

```bash
CLASSPATH=language/java/build/classes clojure language/clojure/application/market-risk-review/app.clj
```

## Limits

Fixed fixtures and deterministic models. No live provider, real customer/portfolio data, durable store, trade execution, message send, production identity, or portfolio acceptance.
