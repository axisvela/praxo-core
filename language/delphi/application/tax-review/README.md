# Delphi Tax Review

A native Delphi/Free Pascal reference application that reads a fixed ledger, computes taxable income and tax due, and drafts a review-only filing. The host can expose it through fpWeb or DelphiMVCFramework while retaining filing and audit ownership.

## Ecosystem Fit

Primary host ecosystem: fpWeb. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
cd language/delphi && fpc -Mobjfpc -Scghi -Cn -Fu. -FEbuild application/tax-review/tax.pas
```

## Limits

Source/object compile only; no tax code engine, filing, payment, audit trail, jurisdiction rules, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
