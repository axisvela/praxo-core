# Service Desk Resolution Review (Rails + Active Record)

An integrated AI-native Rails reference application. An authenticated analyst
selects a tenant-bound ticket; the agent reads only that ticket and proposes a
review-only resolution. A reviewer approves or rejects it. Drafts and audit rows
persist in SQLite through Active Record, and the agent never executes remediation.

This is the deeper Ruby path. The introductory
[commerce assistant](../commerce-assistant/README.md) and its historical
live-model record remain unchanged.

## Why this scenario?

- **Selection basis:** Rails back-offices already own users, tenant scope,
  persistence and approval flows.
- **Demonstrated fit:** Rails API controller, `ActionController::API`, Active
  Record/SQLite transaction, and the published `praxo-core` gem.
- **Choose when:** adding a governed proposal-and-review step to an existing
  Rails application.
- **Do not choose when:** a deterministic workflow already resolves the ticket,
  or the team cannot keep remediation behind host approval.

## Governance boundaries

- The model proposes; it cannot approve or execute.
- `execute_remediation` is registered but always policy-denied.
- Drafts require a bound ticket, `review_only=true` and a bounded proposal.
- Review requires a reviewer token, same tenant, pending state and a valid
  decision; replay returns `409` without another audit row.
- Tenant comes from the authenticated token, never from a request header.

Bearer tokens are demo credentials read from the environment. They are not SSO,
key management or production authentication.

## Install and test

```bash
gem install railties actionpack activerecord sqlite3 tzinfo-data --no-document
gem install praxo-core -v 0.14.0 --no-document
ruby language/ruby/application/service-desk/run-tests.rb
```

The test script uses a temporary SQLite database and covers create/review/replay,
persistence after reconnect, authentication and role, tenant binding, invalid
review and invalid/forbidden model output.

## Run

```bash
export DESK_ANALYST_TOKEN="$(openssl rand -hex 32)"
export DESK_REVIEWER_TOKEN="$(openssl rand -hex 32)"
export DESK_OTHER_TOKEN="$(openssl rand -hex 32)"
ruby language/ruby/application/service-desk/setup.rb
rackup language/ruby/application/service-desk/config.ru
```

Endpoints are `GET /drafts`, `POST /drafts` and `POST /drafts/{id}/review`.

## Evidence limits

Deterministic fixture model and local SQLite persistence. Optional live-provider
configuration reuses the same tools and policy but was not executed for this
application. No real ticket system, SSO, production database, remediation or
portfolio acceptance is claimed.
