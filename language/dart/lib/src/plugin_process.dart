import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

Stream<String> _boundedLines(Stream<List<int>> source, int maxBytes) async* {
  final iterator = StreamIterator(source);
  var buffer = <int>[];
  try {
    while (await iterator.moveNext()) {
      for (final byte in iterator.current) {
        if (byte == 0x0a) {
          var text = utf8.decode(buffer);
          buffer = <int>[];
          if (text.endsWith('\r')) {
            text = text.substring(0, text.length - 1);
          }
          yield text;
        } else {
          if (buffer.length >= maxBytes) {
            throw PluginCallException(
                'INTERNAL', 'plugin: response exceeds maximum frame size');
          }
          buffer.add(byte);
        }
      }
    }
  } finally {
    await iterator.cancel();
  }
  if (buffer.isNotEmpty) {
    yield utf8.decode(buffer);
  }
}

/// The pluginProtocolVersion value.
const pluginProtocolVersion = 1;
/// The pluginControlService value.
const pluginControlService = 'host.control';
/// The pluginHealthMethod value.
const pluginHealthMethod = 'health';
/// The pluginShutdownMethod value.
const pluginShutdownMethod = 'shutdown';
/// The pluginCancelMethod value.
const pluginCancelMethod = 'cancel';
/// The pluginDefaultTokenEnv value.
const pluginDefaultTokenEnv = 'PRAXOVELA_PLUGIN_TOKEN';

const _callCodes = {
  'CAPABILITY_DENIED',
  'NOT_ACTIVE',
  'NOT_FOUND',
  'INVALID_REQUEST',
  'TIMEOUT',
  'INTERNAL',
  'CANCELED',
};

/// The PluginCallException API.
class PluginCallException implements Exception {
  /// The code value.
  final String code;
  /// The message value.
  final String message;

  /// Creates a PluginCallException instance.
  PluginCallException(String code, [String message = ''])
      : code = _callCodes.contains(code) ? code : 'INTERNAL',
        message = message.isEmpty ? code : message;

  @override
  String toString() => '$code: $message';
}

/// The PluginProcessConfig API.
class PluginProcessConfig {
  /// The pluginId value.
  final String pluginId;
  /// The path value.
  final String path;
  /// The args value.
  final List<String> args;
  /// The dir value.
  final String? dir;
  /// The String value.
  final Map<String, String>? env;
  /// The token value.
  final String token;
  /// The tokenEnvVar value.
  final String tokenEnvVar;
  /// The startTimeout value.
  final Duration startTimeout;
  /// The invokeTimeout value.
  final Duration invokeTimeout;
  /// The gracePeriod value.
  final Duration gracePeriod;
  /// The maxFrameBytes value.
  final int maxFrameBytes;

  /// Creates a PluginProcessConfig instance.
  const PluginProcessConfig({
    required this.pluginId,
    required this.path,
    this.args = const [],
    this.dir,
    this.env,
    this.token = '',
    this.tokenEnvVar = pluginDefaultTokenEnv,
    this.startTimeout = const Duration(seconds: 10),
    this.invokeTimeout = const Duration(seconds: 30),
    this.gracePeriod = const Duration(seconds: 5),
    this.maxFrameBytes = 8 << 20,
  });
}

/// The PluginProcessHost API.
class PluginProcessHost {
  /// The config value.
  final PluginProcessConfig config;
  final String _token;
  Process? _process;
  StreamIterator<String>? _lines;
  Future<void> _exchangeQueue = Future<void>.value();
  int _pendingExchanges = 0;
  final StringBuffer _stderr = StringBuffer();
  int _sequence = 0;
  int _processId = 0;
  bool _processGroup = false;
  bool _active = false;

  /// Creates a PluginProcessHost instance.
  PluginProcessHost(this.config)
      : _token = config.token.isNotEmpty ? config.token : _randomToken() {
    if (config.pluginId.isEmpty) {
      throw StateError('plugin: PluginID is required');
    }
    if (config.path.isEmpty) {
      throw StateError('plugin: path is required');
    }
  }

  /// Returns the pluginId value.
  String get pluginId => config.pluginId;

  /// Returns the isActive value.
  bool get isActive => _active;

  /// Returns the stderrText value.
  String get stderrText => _stderr.toString();

  /// Handles start().
  Future<void> start() async {
    if (_process != null) {
      throw StateError('plugin: host already started');
    }
    final environment = <String, String>{
      ...(config.env ?? const <String, String>{}),
      config.tokenEnvVar: _token,
    };
    var executable = config.path;
    var arguments = config.args;
    if (Platform.isLinux && File('/usr/bin/setsid').existsSync()) {
      executable = '/usr/bin/setsid';
      arguments = [config.path, ...config.args];
      _processGroup = true;
    }
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: config.dir,
      environment: environment,
      includeParentEnvironment: false,
    );
    _process = process;
    _processId = process.pid;
    _lines = StreamIterator(
      _boundedLines(process.stdout, config.maxFrameBytes),
    );
    process.stderr
        .transform(utf8.decoder)
        .listen(_captureStderr, onError: (_) {});
    try {
      await _call(
        pluginControlService,
        pluginHealthMethod,
        <int>[],
        config.startTimeout,
      );
    } catch (_) {
      _terminate();
      rethrow;
    }
    _active = true;
  }

  /// Handles invoke().
  Future<List<int>> invoke(
    String service,
    String method, [
    List<int> payload = const [],
    Duration? timeout,
  ]) {
    if (!_active) {
      throw PluginCallException('NOT_ACTIVE', 'plugin: host is not active');
    }
    return _call(service, method, payload, timeout ?? config.invokeTimeout);
  }

  /// Handles stop().
  Future<void> stop() async {
    final process = _process;
    if (process == null) return;
    try {
      if (_active) {
        await _call(
          pluginControlService,
          pluginShutdownMethod,
          <int>[],
          config.gracePeriod,
        );
      }
    } catch (_) {
      // best effort
    }
    _active = false;
    try {
      await process.exitCode.timeout(config.gracePeriod);
    } on TimeoutException {
      _killTree(process, ProcessSignal.sigterm);
      try {
        await process.exitCode.timeout(config.gracePeriod);
      } on TimeoutException {
        _killTree(process, ProcessSignal.sigkill);
      }
    }
    if (_processGroup && _processId > 0) {
      try {
        Process.killPid(-_processId, ProcessSignal.sigkill);
      } catch (_) {
      }
    }
    await _lines?.cancel();
    _process = null;
    _processId = 0;
    _processGroup = false;
    _lines = null;
  }

  void _killTree(Process process, ProcessSignal signal) {
    if (_processGroup && _processId > 0) {
      try {
        Process.killPid(-_processId, signal);
      } catch (_) {
      }
    }
    process.kill(signal);
  }

  Future<T> _serialized<T>(Future<T> Function(Duration) action, Duration timeout) {
    if (_pendingExchanges >= 64) {
      return Future<T>.error(
          PluginCallException('INVALID_REQUEST', 'plugin: exchange queue is full'));
    }
    if (timeout <= Duration.zero) {
      return Future<T>.error(
          PluginCallException('TIMEOUT', 'plugin: invocation timed out'));
    }
    _pendingExchanges++;
    final elapsed = Stopwatch()..start();
    final completer = Completer<T>();
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
            PluginCallException('TIMEOUT', 'plugin: queue wait timed out'));
      }
    });
    final previous = _exchangeQueue;
    final gate = Completer<void>();
    _exchangeQueue = gate.future;
    previous.whenComplete(() async {
      timer.cancel();
      try {
        if (!completer.isCompleted) {
          final remaining = timeout - elapsed.elapsed;
          if (remaining <= Duration.zero) {
            throw PluginCallException('TIMEOUT', 'plugin: queue wait timed out');
          }
          completer.complete(await action(remaining));
        }
      } catch (error, stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      } finally {
        _pendingExchanges--;
        if (!gate.isCompleted) {
          gate.complete();
        }
      }
    });
    return completer.future;
  }

  Future<List<int>> _call(
    String service,
    String method,
    List<int> payload,
    Duration timeout,
  ) {
    if (payload.length > config.maxFrameBytes) {
      return Future<List<int>>.error(PluginCallException(
          'INVALID_REQUEST', 'plugin: request frame too large'));
    }
    return _serialized(
        (remaining) => _performCall(service, method, payload, remaining), timeout);
  }

  Future<List<int>> _performCall(
    String service,
    String method,
    List<int> payload,
    Duration timeout,
  ) async {
    final elapsed = Stopwatch()..start();
    final process = _process;
    final lines = _lines;
    if (process == null || lines == null) {
      throw PluginCallException('INTERNAL', 'plugin: process is closed');
    }
    final id = 'req-${++_sequence}';
    final frame = <String, dynamic>{
      'id': id,
      'version': pluginProtocolVersion,
      'plugin_id': config.pluginId,
      'service': service,
      'method': method,
      'token': _token,
      'payload': base64Encode(payload),
    };
    final encoded = '${jsonEncode(frame)}\n';
    if (utf8.encode(encoded).length > config.maxFrameBytes) {
      throw PluginCallException(
          'INVALID_REQUEST', 'plugin: request frame too large');
    }
    Future<T> bounded<T>(Future<T> operation) {
      final remaining = timeout - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        _sendCancel(id);
        _terminate();
        return Future<T>.error(PluginCallException(
            'TIMEOUT', 'plugin: invocation timed out'));
      }
      return operation.timeout(
        remaining,
        onTimeout: () {
          _sendCancel(id);
          _terminate();
          throw PluginCallException(
              'TIMEOUT', 'plugin: invocation timed out');
        },
      );
    }

    process.stdin.write(encoded);
    await bounded(process.stdin.flush());
    while (true) {
      final hasLine = await bounded(lines.moveNext());
      if (!hasLine) {
        final detail = stderrText;
        _terminate();
        throw PluginCallException(
            'INTERNAL', detail.isEmpty ? 'plugin: process exited' : detail);
      }
      final Map<String, dynamic> response;
      try {
        final decoded = jsonDecode(lines.current);
        if (decoded is! Map<String, dynamic>) continue;
        response = decoded;
      } on FormatException {
        continue;
      }
      if (response['id'] != id) continue;
      if (response['version'] != pluginProtocolVersion) {
        _terminate();
        throw PluginCallException('INTERNAL', 'plugin: invalid response version');
      }
      if (response['ok'] != true) {
        throw PluginCallException(
          response['code'] is String ? response['code'] as String : 'INTERNAL',
          response['message'] is String ? response['message'] as String : '',
        );
      }
      final payloadText =
          response['payload'] is String ? response['payload'] as String : '';
      try {
        return base64Decode(payloadText);
      } on FormatException {
        throw PluginCallException('INTERNAL', 'plugin: invalid payload');
      }
    }
  }

  void _sendCancel(String id) {
    final process = _process;
    if (process == null) return;
    final frame = <String, dynamic>{
      'id': id,
      'version': pluginProtocolVersion,
      'plugin_id': config.pluginId,
      'service': pluginControlService,
      'method': pluginCancelMethod,
      'token': _token,
    };
    try {
      process.stdin.write('${jsonEncode(frame)}\n');
    } catch (_) {
      // best effort
    }
  }

  void _captureStderr(String chunk) {
    if (_stderr.length >= 16 << 10) return;
    final remaining = (16 << 10) - _stderr.length;
    _stderr.write(chunk.length <= remaining ? chunk : chunk.substring(0, remaining));
  }

  void _terminate() {
    _active = false;
    _lines?.cancel();
    final process = _process;
    if (process != null) {
      _killTree(process, ProcessSignal.sigkill);
    }
    _process = null;
    _processId = 0;
    _processGroup = false;
    _lines = null;
  }

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
  }
}
