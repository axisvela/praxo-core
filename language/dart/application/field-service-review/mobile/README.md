# Flutter host sketch

The tested layer is the pure Dart domain in `lib/field_service_review.dart`.
A Flutter host should own the inspection UI, identity, local persistence,
camera/location access, and the final dispatch action.

Suggested boundary:

- Flutter screen -> `FieldServiceCopilot.review(...)`
- Display `FieldReviewResult.output` and `draft`
- Route `draft` to a technician review screen
- Keep dispatch outside the agent path

This directory intentionally does not vendor Flutter or assert Android/iOS
runtime acceptance. The shared Dart domain is platform-neutral and can be wrapped
by one iOS/Android Flutter application.
