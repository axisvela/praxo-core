import 'dart:convert';
import 'dart:io';

import '../agent.dart';
import '../errors.dart';
import '../json.dart';

/// Response returned by a [KelivelaTransport].
class KelivelaHttpResponse {
  /// HTTP status code.
  final int status;

  /// Response body.
  final String body;

  /// Creates a KelivelaHttpResponse instance.
  const KelivelaHttpResponse({required this.status, this.body = ''});
}

/// Synchronous transport for KELIVELA requests.
typedef KelivelaTransport = KelivelaHttpResponse Function(
    String method, Uri url, Map<String, String> headers, String? body);

/// Configuration for a KELIVELA sandbox session.
class KelivelaConfig {
  /// KELIVELA endpoint.
  final String endpoint;

  /// Bearer token.
  final String token;

  /// Sandbox template id.
  final String templateId;

  /// Sandbox template version.
  final String templateVersion;

  /// Sandbox TTL in seconds.
  final int ttlSeconds;

  /// Requested capabilities.
  final List<String> capabilities;

  /// Network requirement.
  final String network;

  /// Isolation requirement.
  final String isolation;

  /// Cleanup mode: `destroy` or `detach`.
  final String cleanup;

  /// Caller-supplied HTTP transport.
  final KelivelaTransport transport;

  /// Optional idempotency key generator.
  final String Function()? idempotencyKey;

  /// Creates a KelivelaConfig instance.
  KelivelaConfig({
    required this.endpoint,
    required this.token,
    required this.templateId,
    required this.templateVersion,
    this.ttlSeconds = 60,
    this.capabilities = const [
      'files.read',
      'files.write',
      'commands.execute',
    ],
    this.network = 'deny',
    this.isolation = 'none',
    this.cleanup = 'destroy',
    required this.transport,
    this.idempotencyKey,
  });
}

/// A live KELIVELA sandbox session.
class KelivelaSession {
  /// Session configuration.
  final KelivelaConfig config;

  /// Sandbox id.
  final String id;

  /// Last observed sandbox object.
  final Map<String, dynamic> sandbox;

  /// Creates a KelivelaSession instance.
  KelivelaSession(
      {required this.config, required this.id, required this.sandbox});

  /// Returns the cleanup mode.
  String get cleanup => config.cleanup;

  /// Reads a UTF-8 file.
  String read(String path) => kelivelaRead(this, path);

  /// Writes a UTF-8 file.
  Map<String, dynamic> write(String path, String content) =>
      kelivelaWrite(this, path, content);

  /// Lists a directory.
  List<dynamic> list([String path = '']) => kelivelaList(this, path);

  /// Deletes a file or directory.
  void delete(String path, {bool recursive = false}) =>
      kelivelaDelete(this, path, recursive: recursive);

  /// Executes a command.
  Map<String, dynamic> execute(List<String> argv,
          {String cwd = '', int timeoutMs = 30000}) =>
      kelivelaExecute(this, argv, cwd: cwd, timeoutMs: timeoutMs);

  /// Returns sandbox-backed tools.
  List<Tool> tools() => kelivelaTools(this);

  /// Closes the session.
  Map<String, dynamic> close() => kelivelaClose(this);
}

int _keySequence = 0;

String _nextKey(KelivelaConfig config) {
  final custom = config.idempotencyKey;
  if (custom != null) return custom();
  _keySequence += 1;
  return '${DateTime.now().microsecondsSinceEpoch}-$_keySequence';
}

void _validate(KelivelaConfig config) {
  final uri = Uri.tryParse(config.endpoint);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw const PraxoError(
        'KELIVELA_INVALID_CONFIG', 'kelivela: endpoint is invalid');
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const PraxoError('KELIVELA_INVALID_CONFIG',
        'kelivela: endpoint must not contain credentials, query, or fragment');
  }
  if (uri.scheme == 'http') {
    final host = uri.host;
    final loopback = host == 'localhost' ||
        host == '::1' ||
        (InternetAddress.tryParse(host)?.isLoopback ?? false);
    if (!loopback) {
      throw const PraxoError('KELIVELA_INVALID_CONFIG',
          'kelivela: plain http is limited to loopback');
    }
  } else if (uri.scheme != 'https') {
    throw const PraxoError('KELIVELA_INVALID_CONFIG',
        'kelivela: endpoint must use https or loopback http');
  }
  if (config.token.isEmpty ||
      config.templateId.isEmpty ||
      config.templateVersion.isEmpty) {
    throw const PraxoError('KELIVELA_INVALID_CONFIG',
        'kelivela: token, template id and version are required');
  }
  if (config.ttlSeconds <= 0 || config.ttlSeconds > 86400) {
    throw const PraxoError(
        'KELIVELA_INVALID_CONFIG', 'kelivela: ttl must be within (0, 86400]');
  }
  if (config.cleanup != 'destroy' && config.cleanup != 'detach') {
    throw const PraxoError('KELIVELA_INVALID_CONFIG',
        'kelivela: cleanup must be destroy or detach');
  }
  if (config.capabilities.isEmpty) {
    throw const PraxoError('KELIVELA_INVALID_CONFIG',
        'kelivela: at least one capability is required');
  }
}

String _baseUrl(KelivelaConfig config) =>
    '${config.endpoint.replaceFirst(RegExp(r'/+$'), '')}/sandbox/v1';

String _errorCode(String code) {
  switch (code) {
    case '':
      return 'KELIVELA_HTTP';
    case 'NOT_FOUND':
      return 'KELIVELA_NOT_FOUND';
    case 'PERMISSION_DENIED':
      return 'KELIVELA_PERMISSION_DENIED';
    case 'DEADLINE_EXCEEDED':
      return 'KELIVELA_DEADLINE_EXCEEDED';
    case 'CONFLICT':
      return 'KELIVELA_CONFLICT';
    case 'UNAUTHENTICATED':
      return 'KELIVELA_UNAUTHENTICATED';
    case 'INVALID_ARGUMENT':
      return 'KELIVELA_INVALID_ARGUMENT';
    default:
      return 'KELIVELA_ERROR';
  }
}

PraxoError _apiError(int status, String body) {
  var code = '';
  var message = '';
  try {
    final parsed = Json.parse(body);
    final error = Json.get(parsed, 'error');
    code = Json.string(error, 'code') ?? '';
    message = Json.string(error, 'message') ?? '';
  } on FormatException {
    code = '';
  }
  final detail = code.isEmpty
      ? 'kelivela: HTTP $status'
      : 'kelivela: $code: ${message.isEmpty ? 'request failed' : message}';
  return PraxoError(_errorCode(code), detail);
}

Map<String, dynamic> _object(dynamic value) =>
    value is Map<String, dynamic> ? value : <String, dynamic>{};

String _string(dynamic node, String key) => Json.string(node, key) ?? '';

dynamic _request(
  KelivelaConfig config,
  String method,
  String path, {
  String? key,
  Map<String, dynamic>? body,
}) {
  final headers = <String, String>{
    'Authorization': 'Bearer ${config.token}',
  };
  if (body != null) headers['Content-Type'] = 'application/json';
  if (key != null && key.isNotEmpty) headers['Idempotency-Key'] = key;
  final response = config.transport(
    method,
    Uri.parse('${_baseUrl(config)}$path'),
    headers,
    body == null ? null : Json.stringify(body),
  );
  if (response.status < 200 || response.status >= 300) {
    throw _apiError(response.status, response.body);
  }
  if (response.body.trim().isEmpty) return <String, dynamic>{};
  try {
    return Json.parse(response.body);
  } on FormatException {
    throw const PraxoError('KELIVELA_RESPONSE', 'kelivela: invalid response');
  }
}

dynamic _waitSandbox(KelivelaConfig config, String id,
    {required bool closed, Duration timeout = const Duration(seconds: 30)}) {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final sandbox =
        _request(config, 'GET', '/sandboxes/${Uri.encodeComponent(id)}');
    final state = _string(sandbox, 'state');
    final terminal = closed
        ? (state == 'closed' || state == 'failed' || state == 'cleanup_unknown')
        : (state == 'ready' ||
            state == 'closed' ||
            state == 'failed' ||
            state == 'cleanup_unknown');
    if (terminal) return sandbox;
    if (DateTime.now().isAfter(deadline)) {
      throw const PraxoError(
          'KELIVELA_TIMEOUT', 'kelivela: timed out waiting for sandbox');
    }
    sleep(const Duration(milliseconds: 50));
  }
}

dynamic _waitOperation(KelivelaConfig config, String id, Duration timeout) {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final operation =
        _request(config, 'GET', '/operations/${Uri.encodeComponent(id)}');
    final state = _string(operation, 'state');
    if (state == 'succeeded' ||
        state == 'failed' ||
        state == 'canceled' ||
        state == 'outcome_unknown') {
      return operation;
    }
    if (DateTime.now().isAfter(deadline)) {
      throw const PraxoError(
          'KELIVELA_TIMEOUT', 'kelivela: timed out waiting for operation');
    }
    sleep(const Duration(milliseconds: 50));
  }
}

/// Opens a new KELIVELA sandbox session.
KelivelaSession kelivelaOpen(KelivelaConfig config, String idempotencyKey) {
  _validate(config);
  if (idempotencyKey.isEmpty) {
    throw const PraxoError(
        'KELIVELA_INVALID_ARGUMENT', 'kelivela: idempotency key is required');
  }
  final created =
      _request(config, 'POST', '/sandboxes', key: idempotencyKey, body: {
    'templateId': config.templateId,
    'templateVersion': config.templateVersion,
    'ttlSeconds': config.ttlSeconds,
    'capabilities': config.capabilities,
    'requirements': {
      'network': config.network,
      'isolation': config.isolation,
    },
  });
  final id = _string(created, 'id');
  if (id.isEmpty) {
    throw const PraxoError(
        'KELIVELA_RESPONSE', 'kelivela: create response has no sandbox id');
  }
  final sandbox = _waitSandbox(config, id, closed: false);
  final state = _string(sandbox, 'state');
  if (state != 'ready') {
    throw PraxoError('KELIVELA_UNAVAILABLE', 'kelivela: sandbox is $state');
  }
  return KelivelaSession(config: config, id: id, sandbox: _object(sandbox));
}

/// Attaches to an existing KELIVELA sandbox.
KelivelaSession kelivelaAttach(KelivelaConfig config, String sandboxId) {
  _validate(config);
  if (sandboxId.isEmpty) {
    throw const PraxoError(
        'KELIVELA_INVALID_ARGUMENT', 'kelivela: sandbox id is required');
  }
  final sandbox = _request(
      config, 'POST', '/sandboxes/${Uri.encodeComponent(sandboxId)}/attach');
  final id = _string(sandbox, 'id');
  return KelivelaSession(
      config: config,
      id: id.isEmpty ? sandboxId : id,
      sandbox: _object(sandbox));
}

String _filesPath(KelivelaSession session, String path) =>
    '/sandboxes/${Uri.encodeComponent(session.id)}/files'
    '?path=${Uri.encodeQueryComponent(path)}';

/// Reads a UTF-8 file from the sandbox.
String kelivelaRead(KelivelaSession session, String path) {
  final body = _request(session.config, 'GET', _filesPath(session, path));
  final encoded = Json.string(body, 'contentBase64');
  if (encoded == null) {
    throw const PraxoError(
        'KELIVELA_RESPONSE', 'kelivela: read response has no content');
  }
  return utf8.decode(base64Decode(encoded), allowMalformed: true);
}

/// Writes a UTF-8 file in the sandbox.
Map<String, dynamic> kelivelaWrite(
    KelivelaSession session, String path, String content) {
  final body =
      _request(session.config, 'PUT', _filesPath(session, path), body: {
    'contentBase64': base64Encode(utf8.encode(content)),
  });
  return _object(body);
}

/// Lists sandbox entries.
List<dynamic> kelivelaList(KelivelaSession session, [String path = '']) {
  final body = _request(
      session.config,
      'GET',
      '/sandboxes/${Uri.encodeComponent(session.id)}/entries'
          '?path=${Uri.encodeQueryComponent(path)}');
  final entries = Json.get(body, 'entries');
  return entries is List ? entries : <dynamic>[];
}

/// Deletes a sandbox file or directory.
void kelivelaDelete(KelivelaSession session, String path,
    {bool recursive = false}) {
  final suffix = recursive ? '&recursive=true' : '';
  _request(session.config, 'DELETE', '${_filesPath(session, path)}$suffix');
}

/// Executes a command in the sandbox.
Map<String, dynamic> kelivelaExecute(KelivelaSession session, List<String> argv,
    {String cwd = '', int timeoutMs = 30000}) {
  if (argv.isEmpty) {
    throw const PraxoError(
        'KELIVELA_INVALID_ARGUMENT', 'kelivela: argv is required');
  }
  final body = <String, dynamic>{
    'kind': 'command',
    'argv': argv,
    'timeoutMs': timeoutMs,
  };
  if (cwd.isNotEmpty) body['dir'] = cwd;
  final operation = _request(session.config, 'POST',
      '/sandboxes/${Uri.encodeComponent(session.id)}/operations',
      key: _nextKey(session.config), body: body);
  final id = _string(operation, 'id');
  if (id.isEmpty) {
    throw const PraxoError(
        'KELIVELA_RESPONSE', 'kelivela: submit response has no operation id');
  }
  final finished = _waitOperation(
      session.config, id, Duration(milliseconds: timeoutMs + 5000));
  final state = _string(finished, 'state');
  if (state != 'succeeded') {
    final error = Json.get(finished, 'error');
    final code = Json.string(error, 'code') ?? '';
    throw PraxoError(
        'KELIVELA_OPERATION_FAILED',
        'kelivela: operation ended $state'
            '${code.isEmpty ? '' : ' ($code)'}');
  }
  return _object(finished);
}

/// Closes the sandbox session.
Map<String, dynamic> kelivelaClose(KelivelaSession session) {
  if (session.cleanup == 'detach') return session.sandbox;
  _request(session.config, 'POST',
      '/sandboxes/${Uri.encodeComponent(session.id)}/close',
      key: _nextKey(session.config));
  final sandbox = _waitSandbox(session.config, session.id, closed: true);
  return _object(sandbox);
}

String _argString(Map<String, dynamic> arguments, String name) {
  final value = arguments[name];
  if (value is String) return value;
  throw PraxoError('KELIVELA_INVALID_ARGUMENT', 'kelivela: $name is required');
}

List<String> _argStrings(Map<String, dynamic> arguments, String name) {
  final value = arguments[name];
  if (value is List) {
    return value.map((item) {
      if (item is String) return item;
      throw PraxoError(
          'KELIVELA_INVALID_ARGUMENT', 'kelivela: $name must contain strings');
    }).toList();
  }
  throw PraxoError('KELIVELA_INVALID_ARGUMENT', 'kelivela: $name is required');
}

/// Returns sandbox-backed tools.
List<Tool> kelivelaTools(KelivelaSession session) {
  return [
    FuncTool('fs.read', 'Read a UTF-8 file from the remote sandbox.',
        (arguments) {
      final path = _argString(arguments, 'path');
      final data = kelivelaRead(session, path);
      return <String, dynamic>{
        'path': path,
        'content': data,
        'bytes': utf8.encode(data).length,
      };
    }),
    FuncTool('fs.write', 'Write a UTF-8 file in the remote sandbox.',
        (arguments) {
      final path = _argString(arguments, 'path');
      final content = _argString(arguments, 'content');
      return kelivelaWrite(session, path, content);
    }),
    FuncTool('fs.list', 'List files in a remote sandbox directory.',
        (arguments) {
      final path =
          arguments['path'] is String ? arguments['path'] as String : '';
      return <String, dynamic>{'entries': kelivelaList(session, path)};
    }),
    FuncTool('fs.delete', 'Delete a file or directory in the remote sandbox.',
        (arguments) {
      final path = _argString(arguments, 'path');
      final recursive = arguments['recursive'] is bool
          ? arguments['recursive'] as bool
          : false;
      kelivelaDelete(session, path, recursive: recursive);
      return <String, dynamic>{'path': path, 'status': 'deleted'};
    }),
    FuncTool('fs.execute', 'Execute a command in the remote sandbox.',
        (arguments) {
      final argv = arguments['command'] is List
          ? _argStrings(arguments, 'command')
          : _argStrings(arguments, 'argv');
      final cwd = arguments['cwd'] is String ? arguments['cwd'] as String : '';
      final timeoutMs =
          arguments['timeoutMs'] is int ? arguments['timeoutMs'] as int : 30000;
      final operation =
          kelivelaExecute(session, argv, cwd: cwd, timeoutMs: timeoutMs);
      return <String, dynamic>{
        'exitCode': Json.integer(operation, 'exitCode', 0),
        'stdout': _string(operation, 'stdout'),
        'stderr': _string(operation, 'stderr'),
      };
    }),
  ];
}
