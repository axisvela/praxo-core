# PowerShell FinOps Review

A native PowerShell reference application that reads fixed cloud cost data and drafts a review-only termination decision. Pester-style host checks cover success, denial, and dependency failure.

## Ecosystem Fit

Primary host ecosystem: Pester. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File language/powershell/application/finops-review/finops.ps1 -SourceMode -Test
```

## Limits

Source/test execution; no cloud credentials, live billing data, resource termination, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
