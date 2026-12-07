# Service Desk Resolution Review (Django)

An AI-native Django reference application. An authenticated member selects a
tenant-bound ticket; the agent reads only that ticket and proposes a review-only
resolution. A different user with `desk.review_draft` approves or rejects it.
Drafts and audit rows persist through the Django ORM, and the agent never executes
remediation.

This is a separate Python host-integration line. It does not depend on or claim
interoperability with LangChain; a future LangChain path would be tracked
independently.

## Why this scenario?

- **Selection basis:** Django is common for internal tools and content/back-office
  services that already own users, permissions and relational data.
- **Demonstrated fit:** native `django.contrib.auth` sessions, ORM models and
  migrations, permission-gated views, CSRF middleware and transactional review.
- **Choose when:** adding a governed proposal-and-review step to an existing
  Django application.
- **Do not choose when:** a deterministic workflow already resolves the ticket,
  or the host cannot keep remediation behind approval.

## Governance boundaries

- The model proposes; it cannot approve or execute.
- `execute_remediation` is registered but always policy-denied.
- Drafts require a bound ticket, `review_only=true` and a bounded proposal.
- Create accepts an optional tenant-scoped `Idempotency-Key` (at most 120
  characters). Replaying the key returns the original draft with
  `replayed=true` and does not create another draft or `created` audit row.
- Review requires `desk.review_draft`, same tenant, pending state and a valid
  decision. Repeating the same decision returns `200` with `replayed=true` and no
  extra audit row; a different decision returns `409`.
- Self-review is denied, and tenant comes from membership, not a request header.
- Draft and audit writes share `transaction.atomic()`.

Login uses Django's session authentication. The repository purpose is host
integration, not production identity hardening.

## Install and test

```bash
python -m pip install -r language/python/application/django-service-desk/requirements.txt
cd language/python/application/django-service-desk
python manage.py test -v 2
```

Ten tests cover create/review/replay and audit count, idempotent create/review,
tenant-scoped keys, cross-tenant and permission boundaries, session authentication
plus CSRF, invalid output and dependency failure without persistence, forbidden
external effects, audit rollback, and two loopback OpenAI-compatible provider
paths. The provider tests start a local HTTP server and exercise the real adapter
and tool flow; they do not use a hosted endpoint.

## Run

```bash
cd language/python/application/django-service-desk
python manage.py migrate
python manage.py createsuperuser
python manage.py runserver 127.0.0.1:8000
```

Create a `Membership` row for the user with a tenant before calling `/drafts/`.
Endpoints are `GET /drafts/` and `POST /drafts/<id>/review/`.

## Evidence limits

Deterministic fixture model and local SQLite database. A loopback
OpenAI-compatible HTTP stub exercises the real adapter path; optional hosted
live-provider configuration (`PRAXO_LIVE`, `PRAXO_BASE_URL`, `PRAXO_MODEL`,
`PRAXO_API_KEY`) reuses the same tools and policy but was not executed against a
hosted endpoint.

Idempotency is best-effort within this host: a unique `(tenant, key)` constraint
prevents duplicate drafts, but the key does not hash the request body, so reusing
a key with different input returns the original draft. It is not an exactly-once
effect guarantee. No real ticket system, SSO, production database, remediation or
portfolio acceptance is claimed.
