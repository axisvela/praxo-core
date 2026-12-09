# Swift iOS Field Service Review

An iOS/macOS host example where the agent reads an application-owned inspection,
answers a technician question, and drafts a review-only field action. The app does
not dispatch a work order or execute a maintenance action.

## Workflow

1. The technician opens the SwiftUI review screen for an inspection.
2. The agent calls `read_inspection` for the app-owned fixture.
3. A question returns a cited review answer.
4. A draft request calls `draft_review` and returns a `review_only` action with
   the creator recorded.
5. `dispatch_work_order` is registered as a denial target but is outside the
   allowed tool scope.

## Files

- `Sources/PraxoFieldServiceReview/` — host domain and governed agent.
- `Sources/praxo-field-service-review/` — deterministic CLI demo.
- `iOS/FieldServiceReviewApp.swift` — SwiftUI host sketch; not built on Windows.
- `Tests/` — XCTest allow/deny and host-boundary checks.

## Build and test

From `language/swift`:

```bash
swift test --filter PraxoFieldServiceReviewTests
swift run praxo-field-service-review
```

The iOS target is a host sketch. It is not an Xcode project, App Store package,
real inspection database, location/camera integration, or production identity
claim.

## Limits

- Fixture inspection and deterministic model; no live model or production data.
- No dispatch, work-order write, device control, durable review store, SSO, or
  app-store deployment.
- Reference application source only; not portfolio acceptance.
