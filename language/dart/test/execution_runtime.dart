import 'dart:io';

import '../lib/candidate.dart';
import '../lib/praxo_core.dart';

void executionRuntimeTests() {
  _deadlinePropagatesAndRecordsSuccess();
  _deadlineNestedPropagation();
  _expiredDeadlineMapsAndRecordsFailure();
  _deadlineWinsOverCancellation();
  _cancellationRecordsLedger();
  _ledgerFailurePreservesPrimaryError();
  _afterRunFailurePreservedAsSecondary();
  _secondaryErrorAttachment();
  _outcomeValidationAndEffectCertainty();
  stdout.writeln('dart execution runtime tests passed');
}

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Decision _allow(_) => const Decision(allowed: true);

class _ClosureModel implements Model {
  final Response Function(Request request) handler;

  _ClosureModel(this.handler);

  @override
  Response generate(Request request) => handler(request);
}

class _ThrowingModel implements Model {
  final Object error;

  _ThrowingModel(this.error);

  @override
  Response generate(Request request) => throw error;
}

class _ThrowingLedger implements OutcomeLedger {
  final Object error;
  int calls = 0;

  _ThrowingLedger(this.error);

  @override
  void recordOutcome(OutcomeRecord record) {
    calls++;
    throw error;
  }
}

Response _done(String content) => Response(message: Message.assistant(content));

void _deadlinePropagatesAndRecordsSuccess() {
  final remaining = <Duration?>[];
  final owned = <bool>[];
  final current = <DateTime?>[];
  final ledger = MemoryOutcomeLedger();
  final model = _ClosureModel((request) {
    remaining.add(remainingTime());
    owned.add(deadlineOwned());
    current.add(currentDeadline());
    return _done('done');
  });
  final result = Agent(AgentOptions(
    model,
    deadline: const Duration(seconds: 1),
    outcomeLedger: ledger,
  )).run(const Session(id: 's1'), 'go');
  _check(result.output == 'done', 'legacy deadline output');
  _check(remaining.single != null && remaining.single! > Duration.zero,
      'legacy deadline remaining propagated');
  _check(owned.single, 'legacy deadline owned propagated');
  _check(current.single != null, 'legacy current deadline propagated');
  _check(currentDeadline() == null &&
      remainingTime() == null &&
      !deadlineExpired() &&
      !deadlineOwned(), 'legacy deadline context restored');
  final records = ledger.allRecords();
  _check(records.length == 1, 'legacy success ledger count');
  _check(
      records[0].state == 'succeeded' &&
          records[0].reason == 'OK' &&
          records[0].effectCertainty == 'unknown' &&
          !records[0].retryAuthorized,
      'legacy success ledger record');

  final candidateLedger = MemoryOutcomeLedger();
  Duration? candidateRemaining;
  var candidateOwned = false;
  final options = CandidateOptions(
    _ClosureModel((request) {
      candidateRemaining = remainingTime();
      candidateOwned = deadlineOwned();
      return _done('candidate');
    }),
    scope: const <String>[],
    deadline: const Duration(seconds: 1),
    outcomeLedger: candidateLedger,
  );
  options.policy = _allow;
  final candidateResult =
      CandidateRunner(options).run(const Session(id: 's2'), 'go');
  _check(candidateResult.output == 'candidate', 'candidate deadline output');
  _check(candidateRemaining != null && candidateRemaining! > Duration.zero,
      'candidate deadline remaining propagated');
  _check(candidateOwned, 'candidate deadline owned propagated');
  final candidateRecords = candidateLedger.allRecords();
  _check(
      candidateRecords.length == 1 &&
          candidateRecords[0].state == 'succeeded' &&
          candidateRecords[0].reason == 'OK',
      'candidate success ledger record');
}

void _deadlineNestedPropagation() {
  Duration? nestedRemaining;
  var nestedOwned = false;
  final ledger = MemoryOutcomeLedger();
  final parent = _ClosureModel((request) {
    final child = Agent(AgentOptions(
      _ClosureModel((childRequest) {
        nestedRemaining = remainingTime();
        nestedOwned = deadlineOwned();
        return _done('child');
      }),
      outcomeLedger: ledger,
    ));
    final childResult = child.run(const Session(id: 'child'), 'child');
    _check(childResult.output == 'child', 'nested output');
    final parentRemaining = remainingTime();
    _check(parentRemaining != null && parentRemaining > Duration.zero,
        'parent deadline restored after child');
    return _done('parent');
  });
  final result = Agent(AgentOptions(
    parent,
    deadline: const Duration(seconds: 1),
  )).run(const Session(id: 'parent'), 'parent');
  _check(result.output == 'parent', 'nested parent output');
  _check(nestedRemaining != null && nestedRemaining! > Duration.zero,
      'nested child inherited remaining deadline');
  _check(nestedOwned, 'nested child inherited deadline ownership');
  _check(deadlineOwned() == false && remainingTime() == null,
      'nested deadline cleared after outer run');
}

void _expiredDeadlineMapsAndRecordsFailure() {
  final ledger = MemoryOutcomeLedger();
  final model = _ClosureModel((request) {
    sleep(const Duration(milliseconds: 80));
    return _done('late');
  });
  Object? failure;
  try {
    Agent(AgentOptions(
      model,
      deadline: const Duration(milliseconds: 15),
      outcomeLedger: ledger,
    )).run(const Session(id: 's1'), 'go');
  } catch (error) {
    failure = error;
  }
  _check(failure is DeadlineExceededError, 'legacy deadline typed error');
  _check((failure as PraxoError).code == 'AGENT_DEADLINE_EXCEEDED',
      'legacy deadline code');
  _check(!deadlineExpired(), 'legacy deadline context cleared after failure');
  final records = ledger.allRecords();
  _check(
      records.length == 1 &&
          records[0].state == 'failed' &&
          records[0].reason == 'AGENT_DEADLINE_EXCEEDED' &&
          records[0].effectCertainty == 'unknown' &&
          !records[0].retryAuthorized,
      'legacy deadline ledger record');

  final candidateLedger = MemoryOutcomeLedger();
  final options = CandidateOptions(
    model,
    scope: const <String>[],
    deadline: const Duration(milliseconds: 15),
    outcomeLedger: candidateLedger,
  );
  options.policy = _allow;
  Object? candidateFailure;
  try {
    CandidateRunner(options).run(const Session(id: 's2'), 'go');
  } catch (error) {
    candidateFailure = error;
  }
  _check(candidateFailure is CandidateError &&
      candidateFailure.code == 'AGENT_DEADLINE_EXCEEDED',
      'candidate deadline code');
  _check(!deadlineExpired(), 'candidate deadline context cleared after failure');
  final candidateRecords = candidateLedger.allRecords();
  _check(
      candidateRecords.length == 1 &&
          candidateRecords[0].state == 'failed' &&
          candidateRecords[0].reason == 'AGENT_DEADLINE_EXCEEDED',
      'candidate deadline ledger record');

  for (final deadline in const [Duration.zero, Duration(milliseconds: -1)]) {
    Object? rejected;
    try {
      Agent(AgentOptions(StaticModel('ok'), deadline: deadline))
          .run(const Session(id: 's3'), 'go');
    } catch (error) {
      rejected = error;
    }
    _check(rejected is PraxoError &&
        rejected.code == 'AGENT_DEADLINE_EXCEEDED',
        'legacy non-positive deadline rejected');
    final candidateOptions =
        CandidateOptions(StaticModel('ok'), scope: const <String>[], deadline: deadline);
    candidateOptions.policy = _allow;
    Object? candidateRejected;
    try {
      CandidateRunner(candidateOptions).run(const Session(id: 's4'), 'go');
    } catch (error) {
      candidateRejected = error;
    }
    _check(candidateRejected is PraxoError &&
        candidateRejected.code == 'AGENT_DEADLINE_EXCEEDED',
        'candidate non-positive deadline rejected');
  }
}

void _deadlineWinsOverCancellation() {
  var cancelled = false;
  final ledger = MemoryOutcomeLedger();
  final options = CandidateOptions(
    _ClosureModel((request) {
      sleep(const Duration(milliseconds: 60));
      cancelled = true;
      return _done('late');
    }),
    scope: const <String>[],
    cancellation: () => cancelled,
    deadline: const Duration(milliseconds: 15),
    outcomeLedger: ledger,
  );
  options.policy = _allow;
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 's1'), 'go');
  } catch (error) {
    failure = error;
  }
  _check(failure is CandidateError &&
      failure.code == 'AGENT_DEADLINE_EXCEEDED',
      'expired deadline wins over caller cancellation');
  final record = ledger.allRecords().single;
  _check(record.state == 'failed' && record.reason == 'AGENT_DEADLINE_EXCEEDED',
      'deadline cancellation precedence ledger');
}

void _cancellationRecordsLedger() {
  var cancelled = false;
  final ledger = MemoryOutcomeLedger();
  final options = CandidateOptions(
    _ClosureModel((request) {
      cancelled = true;
      return _done('cancelled');
    }),
    scope: const <String>[],
    cancellation: () => cancelled,
    outcomeLedger: ledger,
  );
  options.policy = _allow;
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 's1'), 'go');
  } catch (error) {
    failure = error;
  }
  _check(failure is CandidateError && failure.code == 'AGENT_CANCELLED',
      'cancellation code preserved');
  final record = ledger.allRecords().single;
  _check(
      record.state == 'cancelled' &&
          record.reason == 'AGENT_CANCELLED' &&
          record.effectCertainty == 'unknown' &&
          !record.retryAuthorized,
      'cancellation ledger record');
}

void _ledgerFailurePreservesPrimaryError() {
  final primary = const PraxoError('PRIMARY_FAILED', 'model failed');
  final ledgerError = StateError('ledger failed');
  final ledger = _ThrowingLedger(ledgerError);
  Object? failure;
  try {
    Agent(AgentOptions(
      _ThrowingModel(primary),
      outcomeLedger: ledger,
    )).run(const Session(id: 's1'), 'go');
  } catch (error) {
    failure = error;
  }
  _check(identical(failure, primary), 'legacy primary error preserved');
  _check(failure is PraxoError && failure.code == 'PRIMARY_FAILED',
      'legacy primary code preserved');
  _check(ledger.calls == 1, 'legacy ledger attempted once');
  final secondary = secondaryErrors(failure);
  _check(secondary.length == 1 && identical(secondary.single, ledgerError),
      'legacy ledger failure retained as secondary');
  _check(identical(secondaryErrors(primary).single, ledgerError),
      'PraxoError secondaryErrors list retained');

  final native = StateError('candidate primary');
  final candidateLedgerError = StateError('candidate ledger failed');
  final candidateLedger = _ThrowingLedger(candidateLedgerError);
  final options = CandidateOptions(
    _ThrowingModel(native),
    scope: const <String>[],
    outcomeLedger: candidateLedger,
  );
  options.policy = _allow;
  Object? candidateFailure;
  try {
    CandidateRunner(options).run(const Session(id: 's2'), 'go');
  } catch (error) {
    candidateFailure = error;
  }
  _check(candidateFailure is CandidateError &&
      candidateFailure.code == 'AGENT_MODEL_FAILED',
      'candidate primary code preserved');
  _check(identical((candidateFailure as CandidateError).cause, native),
      'candidate primary cause preserved');
  final candidateSecondary = secondaryErrors(candidateFailure);
  _check(
      candidateSecondary.length == 1 &&
          identical(candidateSecondary.single, candidateLedgerError),
      'candidate ledger failure retained as secondary');
}

void _afterRunFailurePreservedAsSecondary() {
  final primary = StateError('model failed');
  final cleanup = StateError('cleanup failed');
  final options = CandidateOptions(
    _ThrowingModel(primary),
    scope: const <String>[],
  );
  options.policy = _allow;
  options.middleware = [
    CandidateMiddleware(afterRun: (result, error) {
      throw cleanup;
    }),
    CandidateMiddleware(afterRun: (result, error) {
      throw cleanup;
    }),
  ];
  Object? failure;
  try {
    CandidateRunner(options).run(const Session(id: 's1'), 'go');
  } catch (error) {
    failure = error;
  }
  _check(failure is CandidateError && failure.code == 'AGENT_MODEL_FAILED',
      'after-run primary code preserved');
  _check(identical((failure as CandidateError).cause, primary),
      'after-run primary cause preserved');
  final secondary = secondaryErrors(failure);
  _check(secondary.length == 1 && identical(secondary.single, cleanup),
      'after-run failure retained and deduped as secondary');
}

void _secondaryErrorAttachment() {
  final primary = const PraxoError('ATTACH_PRIMARY', 'primary');
  final secondary = StateError('secondary');
  final returned = attachSecondary(primary, secondary);
  _check(identical(returned, primary), 'attachSecondary returns primary');
  attachSecondary(primary, secondary);
  attachSecondary(primary, primary);
  _check(primary.secondaryErrors.length == 1 &&
      identical(primary.secondaryErrors.single, secondary),
      'secondary errors deduped by identity');
  _check(
      secondaryErrors(primary).length == 1 &&
          identical(secondaryErrors(primary).single, secondary),
      'secondaryErrors helper returns retained errors');

  final plain = StateError('plain primary');
  final plainSecondary = ArgumentError('plain secondary');
  attachSecondary(plain, plainSecondary);
  _check(identical(secondaryErrors(plain).single, plainSecondary),
      'arbitrary errors retain local secondary errors');
}

void _outcomeValidationAndEffectCertainty() {
  final ledger = MemoryOutcomeLedger();
  final first = const OutcomeRecord(
    runId: 'r1',
    sessionId: 's1',
    state: 'succeeded',
    reason: 'OK',
  );
  _check(first.effectCertainty == 'unknown' && !first.retryAuthorized,
      'outcome default effect certainty');
  ledger.recordOutcome(first);
  final second = const OutcomeRecord(
    runId: 'r2',
    sessionId: 's1',
    state: 'failed',
    reason: 'AGENT_MAX_STEPS',
    effectCertainty: 'committed',
    retryAuthorized: true,
  );
  ledger.recordOutcome(second);
  _check(ledger.loadOutcome('r1') != null && ledger.loadOutcome('r2') != null,
      'ledger loadOutcome');
  _check(ledger.loadOutcome('missing') == null, 'ledger missing outcome');
  _check(ledger.allRecords().map((record) => record.runId).join(',') == 'r1,r2',
      'ledger preserves insertion order');
  ledger.recordOutcome(const OutcomeRecord(
    runId: 'r1',
    sessionId: 's1',
    state: 'cancelled',
    reason: 'AGENT_CANCELLED',
    effectCertainty: 'no-effect',
    retryAuthorized: true,
  ));
  final records = ledger.allRecords();
  _check(records.length == 2 &&
      records[0].runId == 'r1' &&
      records[0].state == 'cancelled' &&
      records[1].runId == 'r2',
      'ledger updates existing run in place');

  final invalid = <OutcomeRecord>[
    const OutcomeRecord(runId: '', sessionId: 's', state: 'failed', reason: 'X'),
    const OutcomeRecord(
        runId: 'r', sessionId: 's', state: 'completed', reason: 'X'),
    const OutcomeRecord(runId: 'r', sessionId: 's', state: 'failed', reason: ''),
    const OutcomeRecord(
        runId: 'r',
        sessionId: 's',
        state: 'failed',
        reason: 'X',
        effectCertainty: 'maybe'),
    const OutcomeRecord(
        runId: 'r',
        sessionId: 's',
        state: 'failed',
        reason: 'X',
        effectCertainty: 'unknown',
        retryAuthorized: true),
  ];
  for (final record in invalid) {
    Object? rejected;
    try {
      ledger.recordOutcome(record);
    } catch (error) {
      rejected = error;
    }
    _check(rejected is PraxoError && rejected.code == 'AGENT_INVALID_OPTIONS',
        'invalid outcome rejected: ${record.state}/${record.reason}');
  }
  validateOutcomeRecord(second);
  MemoryOutcomeLedger.validate(second);
}
