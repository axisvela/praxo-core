# Nim Maintenance Triage Review

A native Nim reference application that reads fixed telemetry, marks an elevated indicator, and drafts a review-only work order. It can be embedded in a Jester or standard-library HTTP host without a device SDK.

## Ecosystem Fit

Primary host ecosystem: asynchttpserver/Jester. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
nim check --path:language/nim/src language/nim/application/maintenance-triage-review/maintenance.nim
```

## Limits

Source check only; no sensor feed, prediction, work-order write, device integration, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
