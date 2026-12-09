# V Release Preflight

A native V reference application that validates fixed release metadata and drafts a review-only release decision. It can be exposed through V's vweb framework while deployment stays host-owned.

## Ecosystem Fit

Primary host ecosystem: vweb. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
v -check -path "language/v|@vlib|@vmodules" language/v/application/release-preflight/preflight.v
```

## Limits

Source check only; no deployment, signing, registry upload, command execution, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
