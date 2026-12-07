# Service Desk Resolution Review (Spring Boot)

An integrated AI-native Spring Boot reference application. An authenticated
analyst selects a tenant-bound ticket; the agent reads only that ticket and
proposes a review-only resolution. A separate reviewer with the right role
approves or rejects it. The host stores drafts and audit rows in JDBC, and the
agent never executes remediation.

This is the deeper Java path. The introductory
[commerce assistant](../commerce-assistant/README.md) remains unchanged.

## Why this scenario?

- **Selection basis:** enterprise service desks already own users, tenant
  boundaries, records and approval workflows.
- **Demonstrated fit:** Spring Boot HTTP entry, application-managed identity,
  H2/JDBC persistence, transactional state transition and Core tool policy.
- **Choose when:** adding a governed draft-and-review step to an existing ticket
  system.
- **Do not choose when:** a fixed macro or rules engine already resolves the
  ticket, or the host cannot keep remediation behind its own approval.

## Governance boundaries

- The model proposes; it cannot approve or execute.
- `execute_remediation` is registered but always policy-denied.
- Drafts require `ticket_id`, `review_only=true` and a bounded proposal.
- Create accepts an optional `Idempotency-Key` (tenant-scoped, at most 120
  characters). Replaying the key returns the original draft with
  `replayed=true` and does not create another draft or `created` audit row.
- Review requires a distinct reviewer identity, the same tenant, a pending draft
  and a valid decision. Repeating the same decision returns `200` with
  `replayed=true` and no extra audit row; a different decision returns `409`.
- Draft and audit writes share a transaction.

Bearer tokens are demo credentials read from the environment. They are not
production authentication, key management or an SSO integration.

## Build and test

```bash
cd language/java/application/service-desk
mvn -B -ntp test
```

Eight tests cover draft/review/replay, authentication and tenant separation,
invalid model output and forbidden tools, invalid review decisions, idempotent
create/review, tenant-scoped idempotency keys, and two loopback OpenAI-compatible
provider paths. The provider tests start a local HTTP server and exercise the
real adapter and tool flow; they do not use a hosted endpoint.

## Run

```bash
export DESK_ANALYST_TOKEN="$(openssl rand -hex 32)"
export DESK_REVIEWER_TOKEN="$(openssl rand -hex 32)"
export DESK_OTHER_TOKEN="$(openssl rand -hex 32)"
mvn -B -ntp spring-boot:run
```

The default database is `jdbc:h2:file:./build/desk`; override it with
`DESK_DATABASE_URL`. Endpoints are `GET /drafts`, `POST /drafts` and
`POST /drafts/{id}/review`.

## Evidence limits

Deterministic fixture model and local H2 persistence. A loopback
OpenAI-compatible HTTP stub exercises the real adapter path; optional hosted
live-provider configuration (`PRAXO_LIVE`, `PRAXO_BASE_URL`, `PRAXO_MODEL`,
`PRAXO_API_KEY`) reuses the same tools and policy but was not executed against a
hosted endpoint.

Idempotency is best-effort within this host: a unique `(tenant, key)` index
prevents duplicate drafts, but the key does not hash the request body, so reusing
a key with different input returns the original draft. It is not an exactly-once
effect guarantee. No real ticket system, SSO, production database, remediation or
portfolio acceptance is claimed.
