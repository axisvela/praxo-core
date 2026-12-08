# Storefront Assistant (Next.js)

An AI-native Next.js reference application. An authenticated analyst asks for a
storefront product; the agent searches the tenant catalogue, quotes the cart and
creates a review-only draft order. A separate reviewer approves or rejects the
draft. The agent never executes checkout, payment or refund.

## Why this scenario?

- **Selection basis:** storefront and BFF applications already own customer
  sessions, tenant data, carts, orders and review workflows.
- **Demonstrated fit:** Next.js App Router route handlers and React UI, host-owned
  identity and persistence, tenant-scoped catalogue tools, Core policy denial and
  draft-order review.
- **Choose when:** adding a governed product/draft-order assistant to an existing
  commerce or BFF application.
- **Do not choose when:** a deterministic catalogue or rules engine already
  handles the request, or the host cannot keep payment behind its own approval.

## Governance boundaries

- The model proposes; it cannot approve or execute checkout.
- `complete_checkout` is registered but always policy-denied.
- The agent can search products, quote a cart and create a draft order only.
- Drafts are `reviewOnly: true`, require a customer email and valid tenant-scoped
  items, and are persisted by the host.
- Review requires a reviewer identity in the same tenant, a pending draft and a
  valid decision. The creator cannot review their own draft.
- Repeating the same review decision with the same idempotency key returns the
  existing result; a different decision returns `409`.
- Draft and audit writes share one file-store write.

Bearer tokens are demo credentials read from the environment. They are not
production authentication, key management or an SSO integration.

## Install and run

```bash
cd language/typescript/application/storefront
npm ci
export STOREFRONT_ANALYST_TOKEN="$(openssl rand -hex 16)"
export STOREFRONT_REVIEWER_TOKEN="$(openssl rand -hex 16)"
export STOREFRONT_OTHER_TOKEN="$(openssl rand -hex 16)"
npm run dev
```

Open the local Next.js URL, paste the tokens into the form, and create a draft
from `lamp-100` or `chair-200`. The default data file is
`./data/store.json`; override it with `STOREFRONT_DATA_DIR`.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/api/health` | Health probe |
| `GET` | `/api/products` | Tenant-scoped product catalogue |
| `POST` | `/api/assistant` | Create a review-only draft order |
| `GET` | `/api/drafts` | Tenant-scoped drafts |
| `POST` | `/api/review` | Approve or reject a pending draft |

`POST /api/assistant` accepts `{ prompt, customerEmail, items }` and an optional
`Idempotency-Key`. `POST /api/review` accepts `{ draftId, decision, note? }` and
an optional `Idempotency-Key`.

## Build and test

```bash
cd language/typescript/application/storefront
npm run typecheck
npm test
npm run build
```

The tests cover draft creation, tenant isolation, policy denial with zero
checkout effects, missing-draft failure, create/review idempotency, self-review
denial, persistence across reopen, route authentication and the Next.js route
handlers.

## SDK version

This application installs the published `@axisvela/praxo-core@0.15.0` package,
which implements the `0.2.0` contract. The TypeScript Core source test suite
separately covers the current `0.14.0` source and `0.3.0` governed defaults.

## Evidence limits

Deterministic fixture model, fixture catalogue and a local file-backed store.
No hosted provider was executed from this application, though the SDK has
loopback provider tests. The file store serializes writes in one process and is
not a production database. Review idempotency is best-effort within this host
and does not hash the request body. No real payment, refund, inventory,
fulfilment, production identity, independent consumer or portfolio acceptance is
claimed.
