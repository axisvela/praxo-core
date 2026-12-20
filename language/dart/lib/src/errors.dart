final Expando<List<Object>> _secondaryErrors =
    Expando<List<Object>>('praxo.secondaryErrors');

List<Object> _readSecondaryErrors(Object? error) {
  if (error == null) return const <Object>[];
  try {
    final existing = _secondaryErrors[error];
    return existing == null ? const <Object>[] : List<Object>.of(existing);
  } catch (_) {
    return const <Object>[];
  }
}

/// Returns locally retained secondary errors for [error].
List<Object> secondaryErrors(Object? error) {
  return _readSecondaryErrors(error);
}

/// Attaches [secondary] to [primary] locally and returns [primary].
T attachSecondary<T extends Object>(T primary, Object? secondary) {
  if (secondary == null || identical(primary, secondary)) return primary;
  try {
    final existing = _secondaryErrors[primary];
    if (existing == null) {
      _secondaryErrors[primary] = <Object>[secondary];
    } else if (!existing.any((item) => identical(item, secondary))) {
      existing.add(secondary);
    }
  } catch (_) {
    // Non-expando values cannot retain local secondary errors.
  }
  return primary;
}

/// An error raised by the Core.
class PraxoError implements Exception {
  /// The code value.
  final String code;
  /// The message value.
  final String message;

  /// Creates a PraxoError instance.
  const PraxoError(this.code, this.message);

  /// Locally retained secondary errors that did not replace this error.
  List<Object> get secondaryErrors => _readSecondaryErrors(this);

  /// Attaches a secondary error locally.
  void addSecondary(Object error) {
    attachSecondary(this, error);
  }

  @override
  String toString() => message;
}

/// Raised when an execution-owned deadline expires.
class DeadlineExceededError extends PraxoError {
  /// Creates a DeadlineExceededError instance.
  const DeadlineExceededError(
      [String message = 'agent: execution deadline exceeded'])
      : super('AGENT_DEADLINE_EXCEEDED', message);
}
