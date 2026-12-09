# Drupal Content Copilot

A review-only Drupal module host for PRAXO-CORE. The agent answers questions
about Drupal nodes the current account may view and drafts a revision for editor
review. It never publishes a node.

## Workflow

1. An editor opens `/admin/content/praxo-copilot/{node}`.
2. The request carries the editor's Drupal session and a prompt.
3. The agent calls `read_node` for the accessible node.
4. For a question, it returns a cited review answer.
5. For a revision request, it calls `draft_revision` and returns a
   `review_only` draft with the creator recorded.
6. A Drupal editor reviews and saves the revision through normal Drupal
   permissions. The module has no publish tool in scope.

`publish_node` is registered only as a denial target. The governed scope excludes
it, so a prompt such as "publish this now" fails before any effect.

## Files

- `praxo_content_copilot.info.yml` — Drupal module metadata.
- `praxo_content_copilot.routing.yml` — authenticated JSON endpoint.
- `praxo_content_copilot.permissions.yml` — `access praxo content copilot`.
- `praxo_content_copilot.services.yml` — node store, review revision store,
  and per-request copilot factory.
- `src/Controller/ContentCopilotController.php` — request and permission
  boundary.
- `src/Service/ContentCopilot.php` — governed tools and policy.
- `src/Service/DrupalNodeStore.php` — Drupal node access and tenant check.
- `src/Service/InMemoryRevisionStore.php` — in-memory review drafts; replace
  with a host repository in production.

## Install

Drupal core is an external GPL dependency and is not vendored in this MIT
repository. Install the module in a Drupal 10.3/11 codebase with Composer and
enable it with `drush en praxo_content_copilot`. The module needs the published
PHP package:

```bash
composer require axisvela/praxo-core:0.15.0
```

The default service uses a deterministic fixture model. Replace the third
factory argument with an application-owned model in a site-specific service
override for a live provider.

## Verify

```bash
php language/php/application/drupal-content-copilot/tests/run-tests.php
```

Expected: `drupal content copilot tests passed`.

The standalone test covers question answering, review-only draft creation,
publish denial with zero effects, cross-tenant denial, and missing-node failure.

## Limits

- The module is source-level host integration, not a Drupal runtime acceptance
  or security review.
- In-memory revision storage is a teaching fixture; production sites must
  provide durable, revision-aware storage.
- No live model, real production node data, SSO hardening, moderation workflow,
  self-review prevention, or direct publishing is claimed.
