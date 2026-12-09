import 'package:field_service_review/field_service_review.dart';

void main() {
  final copilot = FieldServiceCopilot(FixtureInspectionStore());
  final result = copilot.review(
    'tenant-acme',
    'inspection-100',
    'Draft a review for this inspection.',
    'technician-7',
  );
  print(result.output);
  print('reads=${result.reads} drafts=${result.drafts} dispatches=${result.dispatches}');
  if (result.drafts != 1 || result.dispatches != 0) {
    throw StateError('unexpected review counters');
  }
}
