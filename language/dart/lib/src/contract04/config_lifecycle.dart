import 'dart:async';

import 'config_schema.dart';
import 'config_types.dart';

/// Non-wire cleanup diagnostic codes.
const String contract04CleanupFailed = 'CONFIG_CLEANUP_FAILED';

/// Bounded cleanup incomplete code.
const String contract04CleanupIncomplete = 'CONFIG_CLEANUP_INCOMPLETE';

const String _cleanupMessage =
    'candidate resource cleanup did not complete successfully';

class _LifetimeEntry {
  final List<Object> path;
  final Future<void> Function() closer;
  bool attempted = false;

  _LifetimeEntry(this.path, this.closer);
}

/// Tracks candidate-owned resources and closes them once in reverse order.
class Contract04ResourceLifetime {
  /// Bounded timeout applied to each individual close operation.
  final Duration cleanupTimeout;

  final List<_LifetimeEntry> _entries = <_LifetimeEntry>[];
  Future<List<Contract04Diagnostic>>? _releaseFuture;
  bool _releasing = false;

  /// Creates a Contract04ResourceLifetime instance.
  Contract04ResourceLifetime(
      {this.cleanupTimeout = const Duration(seconds: 1)}) {
    if (cleanupTimeout <= Duration.zero) {
      throw ArgumentError.value(
          cleanupTimeout, 'cleanupTimeout', 'must be positive');
    }
  }

  /// Registers an owned closer at [path]; never registers borrowed resources.
  void own(List<Object> path, Future<void> Function() closer) {
    if (_releasing) {
      throw StateError('candidate cleanup has already started');
    }
    _entries.add(_LifetimeEntry(List<Object>.unmodifiable(path), closer));
  }

  /// Opens and owns a resource with bounded preparation and late/partial cleanup.
  ///
  /// Preflight must complete before calling this method. Failures throw
  /// [Contract04ConfigException] with a single primary diagnostic; callers then
  /// call [release] to roll back already-owned entries without losing the primary
  /// failure code.
  Future<Object> openOwned({
    required List<Object> path,
    required Duration openTimeout,
    required FutureOr<Object?> Function() open,
    FutureOr<void> Function(Object resource)? close,
    String failureStage = 'binding',
    String failureCode = 'CONFIG_BINDING_UNRESOLVED',
  }) async {
    if (openTimeout <= Duration.zero) {
      throw Contract04ConfigException(<Contract04Diagnostic>[
        Contract04Diagnostic(failureStage, failureCode, List<Object>.of(path),
            'candidate preparation bounds are unavailable'),
      ]);
    }
    final lease = _OwnedLease(cleanupTimeout, close);
    own(path, () => lease.releaseBounded());
    _driveOpen(lease, open);

    try {
      await lease.openDone.future.timeout(openTimeout);
    } on TimeoutException {
      lease.releaseRequested = true;
      lease.tryStartClose();
      throw Contract04ConfigException(<Contract04Diagnostic>[
        Contract04Diagnostic(failureStage, failureCode, List<Object>.of(path),
            'candidate resource preparation timed out'),
      ]);
    }

    final resource = lease.resource;
    if (lease.openError != null || resource == null) {
      lease.releaseRequested = true;
      lease.tryStartClose();
      throw Contract04ConfigException(<Contract04Diagnostic>[
        Contract04Diagnostic(failureStage, failureCode, List<Object>.of(path),
            'candidate resource preparation failed'),
      ]);
    }
    return resource;
  }

  /// Releases owned resources once in reverse order; concurrent/repeated calls share it.
  Future<List<Contract04Diagnostic>> release() {
    final pending = _releaseFuture;
    if (pending != null) {
      return pending.then(_detachedDiagnostics);
    }
    _releasing = true;
    final future = _runRelease();
    _releaseFuture = future;
    return future.then(_detachedDiagnostics);
  }

  Future<List<Contract04Diagnostic>> _runRelease() async {
    final diagnostics = <Contract04Diagnostic>[];
    for (final entry in _entries.reversed) {
      if (entry.attempted) continue;
      entry.attempted = true;
      try {
        await entry.closer().timeout(cleanupTimeout);
      } on TimeoutException {
        diagnostics.add(Contract04Diagnostic(
            'binding',
            contract04CleanupIncomplete,
            List<Object>.of(entry.path),
            _cleanupMessage));
      } catch (error) {
        final code = error is TimeoutException
            ? contract04CleanupIncomplete
            : contract04CleanupFailed;
        diagnostics.add(Contract04Diagnostic(
            'binding', code, List<Object>.of(entry.path), _cleanupMessage));
      }
    }
    return List<Contract04Diagnostic>.unmodifiable(diagnostics);
  }

  static List<Contract04Diagnostic> _detachedDiagnostics(
          List<Contract04Diagnostic> diagnostics) =>
      List<Contract04Diagnostic>.unmodifiable(
          diagnostics.map((item) => item.copy()));

  static Future<void> _driveOpen(
      _OwnedLease lease, FutureOr<Object?> Function() open) async {
    try {
      final value = await Future.sync(open);
      lease.resource = value;
      if (value == null) {
        lease.openError = StateError('open returned no owned resource');
      }
    } catch (error) {
      if (error is Contract04PartialResourceException &&
          error.resource != null) {
        lease.resource = error.resource;
      }
      lease.openError = error;
    } finally {
      lease.openFinished = true;
      lease.openDone.complete();
      if (lease.openError != null) {
        lease.releaseRequested = true;
      }
      lease.tryStartClose();
    }
  }
}

class _OwnedLease {
  final Duration cleanupTimeout;
  final FutureOr<void> Function(Object resource)? customClose;
  final Completer<void> openDone = Completer<void>();
  final Completer<void> closeDone = Completer<void>();

  Object? resource;
  Object? openError;
  Object? closeError;
  bool openFinished = false;
  bool releaseRequested = false;
  bool closeStarted = false;

  _OwnedLease(this.cleanupTimeout, this.customClose);

  void tryStartClose() {
    if (!releaseRequested || !openFinished || closeStarted) return;
    closeStarted = true;
    _runClose();
  }

  Future<void> _runClose() async {
    final target = resource;
    if (target == null) {
      closeDone.complete();
      return;
    }
    try {
      await Future.sync(() => customClose != null
          ? customClose!(target)
          : (target as dynamic).close());
    } catch (error) {
      closeError = error;
    }
    closeDone.complete();
  }

  Future<void> releaseBounded() async {
    releaseRequested = true;
    tryStartClose();
    await closeDone.future.timeout(cleanupTimeout);
    final failure = closeError;
    if (failure != null) throw failure;
  }
}
