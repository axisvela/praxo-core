# Objective-C Privacy Review

A native Objective-C reference application that classifies a fixed message fixture for sensitive exposure and drafts a review-only deletion request. It is designed for Foundation-based macOS/iOS hosts.

## Ecosystem Fit

Primary host ecosystem: Foundation. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
clang -c -fobjc-arc -fblocks -I language/objc/src -I language/c/include language/objc/application/privacy-review/privacy.m -o build/privacy-review.o
```

## Limits

Source/object compile only; no mailbox or password access, real deletion, entitlement handling, App Store packaging, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
