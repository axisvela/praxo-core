import 'dart:async';

final Object _correlationContextKey = Object();

/// Read-only correlation snapshot of the current run.
class ExecutionCorrelation {
  /// The run identifier.
  final String runId;

  /// The root run identifier.
  final String rootRunId;

  /// The parent run identifier, empty for a root run.
  final String parentRunId;

  /// The session identifier.
  final String sessionId;

  /// Creates an ExecutionCorrelation instance.
  const ExecutionCorrelation({
    required this.runId,
    required this.rootRunId,
    required this.parentRunId,
    required this.sessionId,
  });
}

/// Returns the correlation of the active run, or null outside a run.
ExecutionCorrelation? currentCorrelation() {
  return Zone.current[_correlationContextKey] as ExecutionCorrelation?;
}

/// Runs [body] inside a fresh run correlation and restores the previous one.
T withExecutionCorrelation<T>(
  String runId,
  String sessionId,
  T Function() body,
) {
  final parent = currentCorrelation();
  final correlation = ExecutionCorrelation(
    runId: runId,
    rootRunId: parent != null && parent.rootRunId.isNotEmpty
        ? parent.rootRunId
        : runId,
    parentRunId: parent?.runId ?? '',
    sessionId: sessionId,
  );
  return Zone.current
      .fork(zoneValues: {_correlationContextKey: correlation})
      .run(body);
}
