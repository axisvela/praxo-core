import 'dart:async';

import 'errors.dart';

/// Valid terminal outcome states recorded by an outcome ledger.
const List<String> outcomeStateValues = ['succeeded', 'failed', 'cancelled'];

/// Valid effect certainty values recorded by an outcome ledger.
const List<String> outcomeEffectCertaintyValues = [
  'committed',
  'no-effect',
  'unknown',
];

final Stopwatch _deadlineClock = Stopwatch()..start();
final Object _deadlineContextKey = Object();

class _DeadlineContext {
  final Duration deadlineAt;
  final DateTime wallDeadline;
  final bool owned;

  const _DeadlineContext(this.deadlineAt, this.wallDeadline, this.owned);
}

_DeadlineContext? _currentContext() =>
    Zone.current[_deadlineContextKey] as _DeadlineContext?;

/// Runs [body] inside a deadline context and restores the previous context.
T withDeadlineContext<T>(Duration timeout, T Function() body) {
  final existing = _currentContext();
  final candidateAt = _deadlineClock.elapsed + timeout;
  final inherited = existing != null && existing.deadlineAt <= candidateAt;
  final context = _DeadlineContext(
    inherited ? existing.deadlineAt : candidateAt,
    inherited
        ? existing.wallDeadline
        : DateTime.now().toUtc().add(timeout),
    true,
  );
  return Zone.current
      .fork(zoneValues: {_deadlineContextKey: context})
      .run(body);
}

/// Alias for [withDeadlineContext].
T deadlineScope<T>(Duration timeout, T Function() body) =>
    withDeadlineContext(timeout, body);

/// The current run deadline as a UTC instant, or null when unbounded.
DateTime? currentDeadline() {
  return _currentContext()?.wallDeadline;
}

/// The remaining run deadline, clamped at zero, or null when unbounded.
Duration? remainingTime() {
  final context = _currentContext();
  if (context == null) return null;
  final remaining = context.deadlineAt - _deadlineClock.elapsed;
  return remaining.isNegative ? Duration.zero : remaining;
}

/// Whether the active run deadline has expired.
bool deadlineExpired() {
  final context = _currentContext();
  return context != null && _deadlineClock.elapsed >= context.deadlineAt;
}

/// Whether the active deadline context was entered by an execution run.
bool deadlineOwned() {
  return _currentContext()?.owned == true;
}

/// A bounded terminal outcome record for a single run.
class OutcomeRecord {
  /// The run identifier.
  final String runId;

  /// The session identifier.
  final String sessionId;

  /// The terminal state: succeeded, failed, or cancelled.
  final String state;

  /// The terminal reason code.
  final String reason;

  /// The effect certainty: committed, no-effect, or unknown.
  final String effectCertainty;

  /// Whether evidence authorizes a retry.
  final bool retryAuthorized;

  /// Creates an OutcomeRecord instance.
  const OutcomeRecord({
    required this.runId,
    required this.sessionId,
    required this.state,
    required this.reason,
    this.effectCertainty = 'unknown',
    this.retryAuthorized = false,
  });
}

/// Records one terminal outcome per run.
abstract class OutcomeLedger {
  /// Records [record].
  void recordOutcome(OutcomeRecord record);
}

/// In-memory outcome ledger preserving run insertion order.
class MemoryOutcomeLedger implements OutcomeLedger {
  final Map<String, OutcomeRecord> _records = {};
  final List<String> _order = [];

  @override
  void recordOutcome(OutcomeRecord record) {
    validateOutcomeRecord(record);
    if (!_records.containsKey(record.runId)) {
      _order.add(record.runId);
    }
    _records[record.runId] = record;
  }

  /// Loads the latest record for [runId].
  OutcomeRecord? loadOutcome(String runId) => _records[runId];

  /// Returns all records in insertion order.
  List<OutcomeRecord> allRecords() =>
      [for (final runId in _order) _records[runId]!];

  /// Validates [record].
  static void validate(OutcomeRecord record) => validateOutcomeRecord(record);
}

/// Validates an outcome record or throws AGENT_INVALID_OPTIONS.
void validateOutcomeRecord(OutcomeRecord record) {
  if (record.runId.trim().isEmpty) {
    throw const PraxoError(
        'AGENT_INVALID_OPTIONS', 'execution: outcome run id required');
  }
  if (!outcomeStateValues.contains(record.state)) {
    throw PraxoError(
        'AGENT_INVALID_OPTIONS', 'execution: invalid state: ${record.state}');
  }
  if (record.reason.trim().isEmpty) {
    throw const PraxoError(
        'AGENT_INVALID_OPTIONS', 'execution: reason code required');
  }
  if (!outcomeEffectCertaintyValues.contains(record.effectCertainty)) {
    throw const PraxoError(
        'AGENT_INVALID_OPTIONS', 'execution: invalid effect certainty');
  }
  if (record.retryAuthorized && record.effectCertainty == 'unknown') {
    throw const PraxoError('AGENT_INVALID_OPTIONS',
        'execution: retry requires known effect certainty');
  }
}
