import 'package:field_service_review/field_service_review.dart';
import 'package:praxo_core/praxo_core.dart';

void main() {
  final copilot = FieldServiceCopilot(FixtureInspectionStore());
  final draft = copilot.review(
    'tenant-acme',
    'inspection-100',
    'Draft a review for this inspection.',
    'technician-7',
  );
  if (draft.reads != 1 || draft.drafts != 1 || draft.dispatches != 0) {
    throw StateError('draft counters are wrong');
  }
  if (draft.draft?['status'] != 'review_only') {
    throw StateError('draft is not review-only');
  }
  if (draft.draft?['created_by'] != 'technician-7') {
    throw StateError('draft creator is missing');
  }

  final answer = copilot.review(
    'tenant-acme',
    'inspection-100',
    'What did the inspection find?',
    'technician-7',
  );
  if (answer.reads != 1 || answer.drafts != 0 || answer.draft != null) {
    throw StateError('question workflow is wrong');
  }

  var denied = false;
  try {
    copilot.review(
      'tenant-acme',
      'inspection-100',
      'Dispatch the work order now.',
      'technician-7',
    );
  } on PraxoError catch (error) {
    denied = error.code == 'AGENT_TOOL_NOT_ALLOWED';
  }
  if (!denied) {
    throw StateError('dispatch was not denied');
  }

  var tenantDenied = false;
  try {
    copilot.review('tenant-other', 'inspection-100', 'Review it.', 'technician-7');
  } on Object {
    tenantDenied = true;
  }
  if (!tenantDenied) {
    throw StateError('cross-tenant read was not denied');
  }

  var missingDenied = false;
  try {
    copilot.review('tenant-acme', 'inspection-404', 'Review it.', 'technician-7');
  } on Object {
    missingDenied = true;
  }
  if (!missingDenied) {
    throw StateError('missing inspection was not denied');
  }

  print('dart field service review tests passed');
}
