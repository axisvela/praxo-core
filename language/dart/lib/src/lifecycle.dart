import 'dart:async';
import 'dart:math';

import 'candidate/errors.dart';
import 'correlation.dart';
import 'errors.dart';
import 'execution.dart';

const lifecycleSpanNames = <String, String>{
  'run': 'agent.run',
  'policy': 'policy.evaluate',
  'modelAction': 'model.generate',
  'modelAttempt': 'model.attempt',
  'toolAction': 'tool.invoke',
  'toolAttempt': 'tool.attempt',
};

abstract class LifecycleObserver {
  void observe(LifecycleRecord record);
}

abstract class LifecycleAttemptModel {}

class LifecycleRecord {
  final String kind;
  final String phase;
  final String id;
  final String? parentId;
  final String runId;
  final String sessionId;
  final int timeUnixNano;
  final int durationNano;
  final String outcome;
  final String code;
  final String category;
  final String operation;

  const LifecycleRecord({
    required this.kind,
    required this.phase,
    required this.id,
    this.parentId,
    required this.runId,
    required this.sessionId,
    required this.timeUnixNano,
    this.durationNano = 0,
    this.outcome = 'unknown',
    this.code = 'OK',
    this.category = 'none',
    required this.operation,
  });
}

final Object _lifecycleKey = Object();
final Random _lifecycleRandom = Random.secure();
final Stopwatch _lifecycleClock = Stopwatch()..start();
final int _lifecycleEpochMicros =
    DateTime.now().toUtc().microsecondsSinceEpoch;

int _lifecycleNowNanos() =>
    (_lifecycleEpochMicros + _lifecycleClock.elapsedMicroseconds) * 1000;

class _LifecycleContext {
  final LifecycleObserver? observer;
  final String? id;
  const _LifecycleContext(this.observer, this.id);
}

String lifecycleId() => List.generate(16,
        (_) => _lifecycleRandom.nextInt(256).toRadixString(16).padLeft(2, '0'))
    .join();

T withLifecycleObserver<T>(LifecycleObserver? observer, T Function() body) {
  final parent = Zone.current[_lifecycleKey] as _LifecycleContext?;
  return runZoned(body, zoneValues: {
    _lifecycleKey: _LifecycleContext(observer ?? parent?.observer, parent?.id),
  });
}

void _notify(LifecycleObserver observer, LifecycleRecord record) {
  try {
    observer.observe(record);
  } catch (_) {}
}

T lifecycleScope<T>(String kind, String operation, T Function() body) {
  final span = LifecycleSpan(kind, operation);
  try {
    final value = span.run(body);
    span.end();
    return value;
  } catch (error) {
    span.end(error);
    rethrow;
  }
}

class LifecycleSpan {
  final String kind;
  final String operation;
  late final _LifecycleContext? _context;
  late final LifecycleObserver? _observer;
  late final ExecutionCorrelation? _correlation;
  late final String id;
  late final int _start;
  bool _ended = false;

  LifecycleSpan(this.kind, this.operation) {
    _start = _lifecycleNowNanos();
    _context = Zone.current[_lifecycleKey] as _LifecycleContext?;
    _observer = _context?.observer;
    _correlation = currentCorrelation();
    id = _observer == null ? '' : lifecycleId();
    if (_observer != null) {
      _notify(_observer!, _record('start', 'unknown', 'OK', 'none', operation));
    }
  }

  LifecycleRecord _record(String phase, String outcome, String code,
      String category, String owner) {
    final now = phase == 'end' ? _lifecycleNowNanos() : _start;
    return LifecycleRecord(
      kind: kind,
      phase: phase,
      id: id,
      parentId: _context?.id,
      runId: _correlation?.runId ?? '',
      sessionId: _correlation?.sessionId ?? '',
      timeUnixNano: now,
      durationNano: phase == 'end' ? (now - _start < 0 ? 0 : now - _start) : 0,
      outcome: outcome,
      code: code,
      category: category,
      operation: owner,
    );
  }
  T run<T>(T Function() body) {
    if (_observer == null) return body();
    return runZoned(body, zoneValues: {
      _lifecycleKey: _LifecycleContext(_observer, id),
    });
  }

  void end([Object? error]) {
    if (_ended) return;
    _ended = true;
    final observer = _observer;
    if (observer == null) return;
    if (error == null) {
      _notify(observer, _record('end', 'completed', 'OK', 'none', operation));
      return;
    }
    final classified = Boundary.classify(error, operation);
    final code = error is PraxoError ? error.code : '';
    final outcome = code == 'AGENT_CANCELLED'
        ? 'cancelled'
        : code == 'AGENT_DEADLINE_EXCEEDED'
            ? 'timeout'
            : const {
                'AGENT_POLICY_DENIED',
                'AGENT_TOOL_NOT_ALLOWED',
                'AGENT_APPROVAL_DENIED',
              }.contains(code)
                ? 'policy-denied'
                : 'failed';
    final known = Boundary.known[classified.code];
    final safeCode = known == null ? 'EXECUTION_INTERNAL' : classified.code;
    final owners = Boundary.multi[safeCode];
    final owner = known == null
        ? 'run.execute'
        : owners != null
            ? (owners.contains(operation) ? operation : owners.first)
            : known[1] ?? 'run.execute';
    _notify(observer,
        _record('end', outcome, safeCode, known?[0] ?? 'internal', owner));
  }
}

T modelAttempt<T>(T Function() body, {bool streaming = false}) =>
    lifecycleScope(
        'modelAttempt', streaming ? 'model.stream' : 'model.generate', () {
      final value = body();
      if (deadlineExpired()) throw const DeadlineExceededError();
      return value;
    });
