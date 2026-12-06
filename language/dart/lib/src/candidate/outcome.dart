import 'errors.dart';

const List<String> effectCertaintyValues = ['committed', 'no-effect', 'unknown'];
const List<String> executionStateValues = ['completed', 'failed', 'cancelled'];

class EffectAssessment {
  final String effectCertainty;
  final bool retryAuthorized;

  const EffectAssessment(this.effectCertainty, this.retryAuthorized);
}

class ExecutionOutcome {
  final String executionState;
  final String reasonCode;
  final String effectCertainty;
  final bool retryAuthorized;

  const ExecutionOutcome(
    this.executionState,
    this.reasonCode,
    this.effectCertainty,
    this.retryAuthorized,
  );
}

EffectAssessment effects({
  String? code,
  bool effectVerified = false,
  bool preEffectVerified = false,
  bool retrySafe = false,
}) {
  if (effectVerified && preEffectVerified) {
    throw StateError('contradictory effect evidence');
  }
  final certainty = effectVerified
      ? 'committed'
      : preEffectVerified
          ? 'no-effect'
          : 'unknown';
  return EffectAssessment(certainty, retrySafe && certainty != 'unknown');
}

ExecutionOutcome outcome({
  required String executionState,
  String? reasonCode,
  bool effectVerified = false,
  bool preEffectVerified = false,
  bool retrySafe = false,
}) {
  if (!executionStateValues.contains(executionState)) {
    throw StateError('invalid execution state: $executionState');
  }
  if (reasonCode == null || reasonCode.isEmpty) {
    throw StateError('reason code required');
  }
  final assessment = effects(
    effectVerified: effectVerified,
    preEffectVerified: preEffectVerified,
    retrySafe: retrySafe,
  );
  return ExecutionOutcome(
    executionState,
    reasonCode,
    assessment.effectCertainty,
    assessment.retryAuthorized,
  );
}

Map<String, String> metricLabels(Map<String, dynamic> labels) {
  const allowed = {'code', 'category', 'operation'};
  for (final key in labels.keys) {
    if (!allowed.contains(key)) {
      throw StateError('unbounded metric label: $key');
    }
  }
  final code = labels['code'];
  final category = labels['category'];
  final operation = labels['operation'];
  if (code is! String || category is! String || operation is! String) {
    throw StateError('missing metric label');
  }
  final known = Boundary.known[code];
  if (known == null) {
    throw StateError('unknown metric code: $code');
  }
  if (known[0] != category) {
    throw StateError('metric category mismatch');
  }
  final owners = Boundary.multi[code];
  final valid = owners != null ? owners.contains(operation) : known[1] == operation;
  if (!valid) {
    throw StateError('metric operation mismatch');
  }
  return {'code': code, 'category': category, 'operation': operation};
}
