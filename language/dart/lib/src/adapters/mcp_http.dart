import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../errors.dart';
import 'mcp.dart';

const int _maxResponseBytes = 8 << 20;

/// The McpStreamableHttpTransport API.
class McpStreamableHttpTransport implements McpTransport {
  /// The endpoint value.
  final String endpoint;
  /// The String value.
  final Map<String, String> headers;
  /// The protocolVersion value.
  final String protocolVersion;
  final HttpClient _client;

  String _sessionId = '';
  int _nextId = 0;
  bool _closed = false;

  /// Creates a McpStreamableHttpTransport instance.
  McpStreamableHttpTransport({
    required this.endpoint,
    this.headers = const {},
    this.protocolVersion = '2025-03-26',
    HttpClient? client,
  }) : _client = client ?? HttpClient() {
    final uri = Uri.parse(endpoint);
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const PraxoError('MCP_TRANSPORT', 'mcp: invalid HTTP endpoint');
    }
    if (uri.scheme == 'http' && !_isLoopback(uri.host)) {
      throw const PraxoError(
          'MCP_TRANSPORT', 'mcp: HTTP endpoint must use HTTPS');
    }
  }

  @override
  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params,
    Duration timeout,
  ) async {
    if (_closed) {
      throw const PraxoError('MCP_CLOSED', 'mcp: client is closed');
    }
    final id = ++_nextId;
    final response = await _post(
      {
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      },
      timeout,
    );
    final error = response['error'];
    if (error is Map) {
      throw PraxoError(
          'MCP_RPC', 'mcp: $method failed: ${error['message'] ?? 'JSON-RPC error'}');
    }
    final result = response['result'];
    return result is Map<String, dynamic> ? result : <String, dynamic>{};
  }

  @override
  void notify(String method, Map<String, dynamic> params) {
    if (_closed) return;
    unawaited(_post(
      {
        'jsonrpc': '2.0',
        'method': method,
        'params': params,
      },
      const Duration(seconds: 30),
    ).catchError((Object _) => <String, dynamic>{}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_sessionId.isNotEmpty) {
      try {
        final request = await _client
            .deleteUrl(Uri.parse(endpoint))
            .timeout(const Duration(seconds: 5));
        _applyHeaders(request);
        final response =
            await request.close().timeout(const Duration(seconds: 5));
        await response.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {
        // Session termination is best-effort.
      }
    }
    _client.close(force: true);
  }

  Future<Map<String, dynamic>> _post(
    Map<String, dynamic> message,
    Duration timeout,
  ) async {
    final deadline = DateTime.now().add(timeout);
    final httpRequest = await _client.postUrl(Uri.parse(endpoint)).timeout(
          _remaining(deadline),
          onTimeout: () => throw const PraxoError(
              'MCP_TIMEOUT', 'mcp: HTTP request timed out'),
        );
    _applyHeaders(httpRequest);
    final payload = utf8.encode(jsonEncode(message));
    httpRequest.contentLength = payload.length;
    httpRequest.add(payload);
    final response = await httpRequest.close().timeout(
      _remaining(deadline),
      onTimeout: () => throw const PraxoError(
          'MCP_TIMEOUT', 'mcp: HTTP request timed out'),
    );
    final session = response.headers.value('mcp-session-id');
    if (session != null && session.isNotEmpty) {
      _sessionId = session;
    }
    final body = await _readBody(response, deadline);
    final status = response.statusCode;
    if (status == 202 || status == 204) {
      return <String, dynamic>{};
    }
    if (status < 200 || status >= 300) {
      throw PraxoError(
          'MCP_TRANSPORT', 'mcp: HTTP $status: ${body.substring(0, body.length > 512 ? 512 : body.length)}');
    }
    if (body.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final contentType = response.headers.contentType?.mimeType ?? '';
    final decoded = contentType.contains('text/event-stream')
        ? _parseSse(body, message['id'] as int?)
        : _parseJson(body);
    final result = decoded['result'];
    if (result is Map && result['protocolVersion'] is String) {
      // The negotiated version is tracked by the client.
    }
    return decoded;
  }

  Future<String> _readBody(HttpClientResponse response, DateTime deadline) {
    final completer = Completer<String>();
    final bytes = BytesBuilder(copy: false);
    late final StreamSubscription<List<int>> subscription;
    Timer? timer;
    void _fail(Object error) {
      timer?.cancel();
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
      unawaited(subscription.cancel());
    }

    timer = Timer(_remaining(deadline), () {
      _fail(const PraxoError('MCP_TIMEOUT', 'mcp: HTTP response timed out'));
    });
    subscription = response.listen(
      (chunk) {
        if (completer.isCompleted) return;
        bytes.add(chunk);
        if (bytes.length > _maxResponseBytes) {
          _fail(const PraxoError(
              'MCP_TRANSPORT', 'mcp: HTTP response too large'));
        }
      },
      onError: (Object error) {
        _fail(PraxoError(
            'MCP_TRANSPORT', 'mcp: HTTP response failed: $error'));
      },
      onDone: () {
        timer?.cancel();
        if (completer.isCompleted) return;
        try {
          completer.complete(utf8.decode(bytes.takeBytes()));
        } on FormatException {
          completer.completeError(const PraxoError(
              'MCP_TRANSPORT', 'mcp: invalid UTF-8 response'));
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  Duration _remaining(DateTime deadline) {
    final remaining = deadline.difference(DateTime.now());
    return remaining > Duration.zero ? remaining : Duration.zero;
  }

  void _applyHeaders(HttpClientRequest request) {
    request.followRedirects = false;
    request.headers.set('content-type', 'application/json');
    request.headers.set('accept', 'application/json, text/event-stream');
    request.headers.set('mcp-protocol-version', protocolVersion);
    if (_sessionId.isNotEmpty) {
      request.headers.set('mcp-session-id', _sessionId);
    }
    headers.forEach(request.headers.set);
  }

  Map<String, dynamic> _parseJson(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Fall through.
    }
    throw const PraxoError('MCP_PROTOCOL', 'mcp: server sent invalid JSON');
  }

  Map<String, dynamic> _parseSse(String body, int? id) {
    final messages = <Map<String, dynamic>>[];
    final data = <String>[];
    for (final raw in body.split(RegExp(r'\r\n|\n|\r'))) {
      final line = raw;
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          messages.add(_decode(data.join('\n')));
          data.clear();
        }
        continue;
      }
      if (line.startsWith(':')) continue;
      if (line.startsWith('data:')) {
        data.add(line.substring(5).replaceFirst(RegExp(r'^ '), ''));
      }
    }
    if (data.isNotEmpty) {
      messages.add(_decode(data.join('\n')));
    }
    for (final message in messages) {
      if (id != null && message['id'] == id) return message;
    }
    if (messages.isEmpty) {
      throw const PraxoError(
          'MCP_PROTOCOL', 'mcp: response contained no message');
    }
    return messages.first;
  }

  Map<String, dynamic> _decode(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Fall through.
    }
    throw const PraxoError(
        'MCP_PROTOCOL', 'mcp: server sent invalid SSE JSON');
  }

  static bool _isLoopback(String host) {
    final value = host.toLowerCase();
    return value == 'localhost' ||
        value == '127.0.0.1' ||
        value == '::1' ||
        value.startsWith('127.');
  }
}
