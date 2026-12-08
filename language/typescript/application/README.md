# TypeScript Reference Applications

PRAXO-CORE embeds into a host application without replacing application-owned
identity, storage, review or business effects.

| Directory | Host | Purpose | Status |
| --- | --- | --- | --- |
| `storefront/` | Next.js App Router | Authenticated storefront BFF: search, quote, draft-order review and audit, with checkout always denied | Source implementation; local tests and build pass; hosted CI job added |

The storefront application installs the published `@axisvela/praxo-core@0.13.2`
package and does not change the TypeScript Core API. The agent can create only a
review-only draft order; payment, checkout and refund remain under host control
and are denied.

## Verify

```bash
cd language/typescript/application/storefront
npm ci
npm run typecheck
npm test
npm run build
```

See
[`../../../../docs/project/planning/ai-native-reference-applications.md`](../../../../docs/project/planning/ai-native-reference-applications.md)
for the AI-native acceptance criteria and candidate scenario map.
