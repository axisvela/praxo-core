import 'dart:convert';
import 'dart:io';
import 'dart:math';

const terminal = {'succeeded', 'failed', 'canceled', 'outcome_unknown'};

class RemoteException implements Exception {
  RemoteException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'remote workspace: $code: $message';
}

class Config {
  Config(this.endpoint);

  final String endpoint;
  String sessionMode = 'create';
  String sessionId = '';
  double ttl = 60;
  String cleanup = 'destroy';
  String files = 'read-write';
  bool execute = true;
  String network = 'deny';
  double commandTimeout = 30;
  int maxOutputBytes = 1 << 20;

  void validate() {
    final uri = Uri.tryParse(endpoint);
    if (uri == null) {
      throw RemoteException('INVALID_ARGUMENT', 'endpoint is not a valid URL');
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw RemoteException('INVALID_ARGUMENT', 'unsupported endpoint scheme');
    }
    if (uri.host.isEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'endpoint host is required');
    }
    if (uri.userInfo.isNotEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'endpoint must not embed credentials');
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw RemoteException('INVALID_ARGUMENT', 'endpoint must not include query or fragment');
    }
    if (uri.scheme == 'http' && !_loopback(uri.host)) {
      throw RemoteException('INVALID_ARGUMENT', 'plain http is limited to loopback');
    }
    if (sessionMode != 'create' && sessionMode != 'attach') {
      throw RemoteException('INVALID_ARGUMENT', 'unsupported session mode');
    }
    if (sessionMode == 'create' && sessionId.isNotEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'create mode must not set a session id');
    }
    if (sessionMode == 'attach' && sessionId.isEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'attach mode requires a session id');
    }
    if (!(ttl > 0 && ttl <= 86400)) {
      throw RemoteException('INVALID_ARGUMENT', 'ttl is out of range');
    }
    if (cleanup != 'destroy' && cleanup != 'detach') {
      throw RemoteException('INVALID_ARGUMENT', 'unsupported cleanup');
    }
    if (sessionMode == 'create' && cleanup != 'destroy') {
      throw RemoteException('INVALID_ARGUMENT', 'created sessions must be destroyed');
    }
    if (files != 'read' && files != 'read-write') {
      throw RemoteException('INVALID_ARGUMENT', 'unsupported files mode');
    }
    if (network != 'deny') {
      throw RemoteException('INVALID_ARGUMENT', 'only network deny is supported');
    }
    if (!(commandTimeout > 0 && commandTimeout <= 3600)) {
      throw RemoteException('INVALID_ARGUMENT', 'command timeout is out of range');
    }
    if (!(maxOutputBytes > 0 && maxOutputBytes <= (16 << 20))) {
      throw RemoteException('INVALID_ARGUMENT', 'max output bytes is out of range');
    }
  }

  static bool _loopback(String host) =>
      host == 'localhost' || host == '::1' || host.startsWith('127.');
}

class Client {
  Client(this.base, this.token) : _http = HttpClient() {
    _http.connectionTimeout = const Duration(seconds: 10);
    _http.idleTimeout = const Duration(seconds: 10);
  }

  final String base;
  final String token;
  final HttpClient _http;

  Future<String> open(Config config, String idempotencyKey) async {
    config.validate();
    if (config.sessionMode == 'attach') {
      final attached = await request(
        'POST',
        '/sessions/${Uri.encodeComponent(config.sessionId)}/attach',
      );
      return attached['id'] as String? ?? '';
    }
    final capabilities = ['files.read'];
    if (config.files == 'read-write') capabilities.add('files.write');
    if (config.execute) capabilities.add('commands.execute');
    final created = await createSession({
      'idempotencyKey': idempotencyKey,
      'ttlMs': (config.ttl * 1000).round(),
      'capabilities': capabilities,
    });
    return created['id'] as String? ?? '';
  }

  Future<Map<String, dynamic>> createSession(Map<String, dynamic> body) {
    final key = body['idempotencyKey'] as String? ?? '';
    if (key.isEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'idempotency key is required');
    }
    return request('POST', '/sessions', body: body, key: key);
  }

  Future<Map<String, dynamic>> submitCommand(
    String sessionId,
    Map<String, dynamic> body,
  ) {
    final key = body['idempotencyKey'] as String? ?? '';
    if (key.isEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'idempotency key is required');
    }
    return request(
      'POST',
      '/sessions/${Uri.encodeComponent(sessionId)}/operations',
      body: body,
      key: key,
    );
  }

  Future<Map<String, dynamic>> getOperation(String id) =>
      request('GET', '/operations/${Uri.encodeComponent(id)}');

  Future<Map<String, dynamic>> cancel(String id, String key) =>
      request('POST', '/operations/${Uri.encodeComponent(id)}/cancel', key: key);

  Future<Map<String, dynamic>> closeSession(String id, String key) =>
      request('POST', '/sessions/${Uri.encodeComponent(id)}/close', key: key);

  Future<(List<int>, Map<String, dynamic>)> readFile(
    String sessionId,
    String path,
  ) async {
    final payload = await request(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/files',
      query: {'path': path},
    );
    final data = base64Decode(payload['contentBase64'] as String? ?? '');
    return (data, payload);
  }

  Future<Map<String, dynamic>> writeFile(
    String sessionId,
    String path,
    List<int> data,
  ) =>
      request(
        'PUT',
        '/sessions/${Uri.encodeComponent(sessionId)}/files',
        query: {'path': path},
        body: {'contentBase64': base64Encode(data)},
      );

  Future<Map<String, dynamic>> deleteFile(String sessionId, String path) =>
      request(
        'DELETE',
        '/sessions/${Uri.encodeComponent(sessionId)}/files',
        query: {'path': path},
      );

  Future<List<Map<String, dynamic>>> listEntries(
    String sessionId,
    String path,
  ) async {
    final payload = await request(
      'GET',
      '/sessions/${Uri.encodeComponent(sessionId)}/entries',
      query: {'path': path},
    );
    final entries = payload['entries'] as List<dynamic>? ?? [];
    return entries.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> run(
    String sessionId,
    List<String> argv,
  ) async {
    if (argv.isEmpty) {
      throw RemoteException('INVALID_ARGUMENT', 'argv is required');
    }
    var operation = await submitCommand(sessionId, {
      'idempotencyKey': operationKey('run'),
      'argv': argv,
      'timeoutMs': 30000,
      'maxOutputBytes': 1 << 20,
    });
    final deadline = DateTime.now().add(const Duration(seconds: 35));
    while (!terminal.contains(operation['state'])) {
      if (DateTime.now().isAfter(deadline)) {
        try {
          await cancel(operation['id'] as String, operationKey('cancel'));
        } on RemoteException {
          // The operation id remains the evidence.
        }
        throw RemoteException('OUTCOME_UNKNOWN', 'command did not finish');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      operation = await getOperation(operation['id'] as String);
    }
    if (operation['state'] != 'succeeded') {
      final error = operation['error'];
      final code = error is Map<String, dynamic> ? error['code'] as String? : null;
      throw RemoteException(code ?? 'UNAVAILABLE', 'operation ended ${operation['state']}');
    }
    return operation;
  }

  void close() => _http.close(force: true);

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? key,
  }) async {
    var uri = Uri.parse('$base/workspace/v1$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    final request = await _http.openUrl(method, uri);
    request.followRedirects = false;
    request.headers.set('Authorization', 'Bearer $token');
    if (key != null) request.headers.set('Idempotency-Key', key);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode >= 300) {
      throw httpError(response.statusCode, text);
    }
    return text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
  }

  RemoteException httpError(int status, String body) {
    try {
      final payload = jsonDecode(body);
      if (payload is Map<String, dynamic> && payload['error'] is Map<String, dynamic>) {
        final error = payload['error'] as Map<String, dynamic>;
        return RemoteException(
          error['code'] as String? ?? 'UNAVAILABLE',
          error['message'] as String? ?? '',
        );
      }
    } catch (_) {
      // Fall through to the status mapping.
    }
    const codes = {
      400: 'INVALID_ARGUMENT',
      401: 'UNAUTHENTICATED',
      403: 'PERMISSION_DENIED',
      404: 'NOT_FOUND',
      409: 'CONFLICT',
      422: 'CAPABILITY_UNSUPPORTED',
      429: 'RESOURCE_EXHAUSTED',
      503: 'UNAVAILABLE',
      504: 'DEADLINE_EXCEEDED',
    };
    return RemoteException(codes[status] ?? 'UNAVAILABLE', 'unexpected status $status');
  }
}

String text(Map<String, dynamic> value, String key) =>
    value[key] is String ? value[key] as String : '';

String? optionalText(Map<String, dynamic> value, String key) =>
    value[key] is String ? value[key] as String : null;

int integer(Map<String, dynamic> value, String key) =>
    value[key] is num ? (value[key] as num).toInt() : -1;

List<String> strings(Map<String, dynamic> value, String key) {
  final list = value[key];
  return list is List ? list.whereType<String>().toList() : <String>[];
}

String operationKey(String prefix) {
  final random = Random();
  return '$prefix-${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 30)}';
}

Future<void> expectError(String code, Future<void> Function() action) async {
  try {
    await action();
  } on RemoteException catch (error) {
    if (error.code != code) {
      throw RemoteException('UNAVAILABLE', 'error ${error.code} != $code');
    }
    return;
  }
  throw RemoteException('UNAVAILABLE', 'expected error $code');
}

Future<void> runStep(
  String scenarioId,
  Map<String, dynamic> step,
  Client client,
  String session,
) async {
  final operation = text(step, 'op');
  final expectedError = optionalText(step, 'errorCode');
  switch (operation) {
    case 'write':
      final data = base64Decode(text(step, 'contentBase64'));
      if (expectedError != null) {
        await expectError(
          expectedError,
          () => client.writeFile(session, text(step, 'path'), data),
        );
      } else {
        await client.writeFile(session, text(step, 'path'), data);
      }
    case 'read':
      if (expectedError != null) {
        await expectError(
          expectedError,
          () => client.readFile(session, text(step, 'path')),
        );
      } else {
        final (actual, _) = await client.readFile(session, text(step, 'path'));
        final expected = base64Decode(text(step, 'contentBase64'));
        if (!_sameBytes(actual, expected)) {
          throw RemoteException('UNAVAILABLE', 'file content differs');
        }
      }
    case 'list':
      final entries = await client.listEntries(session, text(step, 'path'));
      final paths = entries.map((entry) => text(entry, 'path')).toList();
      if (!_sameStrings(paths, strings(step, 'paths'))) {
        throw RemoteException('UNAVAILABLE', 'paths differ');
      }
    case 'delete':
      await client.deleteFile(session, text(step, 'path'));
    case 'run':
      final result = await client.run(session, strings(step, 'argv'));
      final state = optionalText(step, 'state') ?? 'succeeded';
      if (text(result, 'state') != state) {
        throw RemoteException('UNAVAILABLE', 'state differs');
      }
      if (step.containsKey('exitCode') && integer(result, 'exitCode') != integer(step, 'exitCode')) {
        throw RemoteException('UNAVAILABLE', 'exit code differs');
      }
      if (step.containsKey('stdout') && text(result, 'stdout') != text(step, 'stdout')) {
        throw RemoteException('UNAVAILABLE', 'stdout differs');
      }
    case 'idempotent':
      final body = {
        'idempotencyKey': '$scenarioId-key',
        'argv': strings(step, 'argv'),
      };
      final first = await client.submitCommand(session, body);
      final second = await client.submitCommand(session, body);
      if (text(first, 'id') != text(second, 'id')) {
        throw RemoteException('UNAVAILABLE', 'idempotent operation id changed');
      }
    default:
      throw RemoteException('UNAVAILABLE', 'unknown scenario operation $operation');
  }
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameStrings(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln('usage: remote_workspace_scenarios.dart <baseUrl> <token> <scenarios.json>');
    exit(2);
  }
  final fixture = jsonDecode(await File(args[2]).readAsString()) as Map<String, dynamic>;
  final client = Client(args[0], args[1]);
  final config = Config(args[0]);
  config.validate();
  final session = await client.open(config, 'scenario-session');
  var failures = 0;
  final scenarios = fixture['scenarios'] as List<dynamic>? ?? [];
  for (final item in scenarios) {
    final scenario = item as Map<String, dynamic>;
    final id = text(scenario, 'id');
    try {
      for (final step in (scenario['steps'] as List<dynamic>? ?? [])) {
        await runStep(id, step as Map<String, dynamic>, client, session);
      }
      stdout.writeln('PASS $id');
    } on RemoteException catch (error) {
      failures++;
      stdout.writeln('FAIL $id: ${error.message}');
    } catch (error) {
      failures++;
      stdout.writeln('FAIL $id: $error');
    }
  }
  try {
    await client.closeSession(session, 'scenario-close');
  } on RemoteException {
    // Keep the scenario failure as the primary result.
  }
  client.close();
  exit(failures == 0 ? 0 : 1);
}
