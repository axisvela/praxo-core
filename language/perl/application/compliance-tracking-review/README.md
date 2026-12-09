# Perl Compliance Tracking Review

A native Perl reference application that reads fixed compliance records and drafts a review-only action. It can be mounted in Mojolicious, Dancer2, or a Plack/PSGI host while the host owns records and evidence retention.

## Ecosystem Fit

Primary host ecosystem: Mojolicious/Plack. The application exposes review-only tools and leaves identity, durable state, approval, and effect ownership with the host.

## Verification

```bash
perl language/perl/application/compliance-tracking-review/app.pl --test
```

## Limits

Source/test compile; no regulatory certification, real records system, durable evidence store, production identity, or portfolio acceptance. Fixed fixtures and deterministic models only.
