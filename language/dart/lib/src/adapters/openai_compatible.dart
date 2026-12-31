import 'dart:async';
import 'dart:io';

import '../agent.dart';
import '../errors.dart';
import '../json.dart';
import '../lifecycle.dart';
import '../models.dart';
import '../sse.dart';
import 'provider_http.dart';

/// Signature for OpenAISyncTransport.
typedef OpenAISyncTransport = dynamic Function(
    String path, Map<String, dynamic> payload);

/// Signature for OpenAIAsyncTransport.
typedef OpenAIAsyncTransport = Future<dynamic> Function(
    String path, Map<String, dynamic> payload);

/// Signature for OpenAIStreamTransport.
typedef OpenAIStreamTransport = dynamic Function(
    String path, Map<String, dynamic> payload);

/// The OpenAICompatibleModel API.
class OpenAICompatibleModel implements StreamingModel, LifecycleAttemptModel {
  /// The baseUrl value.
  final String baseUrl;

  /// The model value.
  final String model;

  /// The apiKey value.
  final String? apiKey;

  /// The transport value.
  final OpenAISyncTransport? transport;

  /// The asyncTransport value.
  final OpenAIAsyncTransport? asyncTransport;

  /// The streamTransport value.
  final OpenAIStreamTransport? streamTransport;

  /// The timeout value.
  final Duration timeout;

  /// Creates a OpenAICompatibleModel instance.
  OpenAICompatibleModel({
    required this.baseUrl,
    required this.model,
    this.apiKey,
    this.transport,
    this.asyncTransport,
    this.streamTransport,
    this.timeout = const Duration(seconds: 60),
  });

  @override
  Response generate(Request request) {
    _requireBaseUrl();
    final payload = buildPayload(request);
    return modelAttempt(() {
      final data = transport != null
          ? transport!('/chat/completions', payload)
          : _postSync('/chat/completions', payload);
      return parseResponse(data);
    });
  }

  @override
  Response generateStream(Request request, void Function(String) onDelta) {
    _requireBaseUrl();
    final payload = buildPayload(request)..['stream'] = true;
    return modelAttempt(() {
      final text = streamTransport != null
          ? streamTransport!('/chat/completions', payload)
          : _postStreamSync('/chat/completions', payload);
      if (text is! String) {
        throw const PraxoError(
            'PROVIDER_HTTP', 'stream transport must return SSE text');
      }
      return parseSseResponse(text, onDelta);
    }, streaming: true);
  }

  /// Handles generateAsync().
  Future<Response> generateAsync(Request request) async {
    _requireBaseUrl();
    final payload = buildPayload(request);
    final data = asyncTransport != null
        ? await asyncTransport!('/chat/completions', payload)
        : await _postAsync('/chat/completions', payload);
    return parseResponse(data);
  }

  /// Handles buildPayload().
  Map<String, dynamic> buildPayload(Request request) {
    final messages =
        request.messages.map((message) => _messagePayload(message)).toList();
    final payload = <String, dynamic>{
      'model': model,
      'messages': messages,
    };
    if (request.tools.isNotEmpty) {
      payload['tools'] = request.tools
          .map((tool) => <String, dynamic>{
                'type': 'function',
                'function': <String, dynamic>{
                  'name': tool.name,
                  'description': tool.description,
                  'parameters':
                      tool.parameters ?? <String, dynamic>{'type': 'object'},
                },
              })
          .toList();
    }
    if (request.toolChoice != null) {
      payload['tool_choice'] = request.toolChoice;
    }
    if (request.responseFormat != null) {
      payload['response_format'] = request.responseFormat;
    }
    if (request.temperature != 0) {
      payload['temperature'] = request.temperature;
    }
    return payload;
  }

  /// Handles parseResponse().
  Response parseResponse(dynamic data) {
    final choices = Json.array(data, 'choices');
    if (choices.isEmpty) {
      throw const PraxoError(
          'PROVIDER_RESPONSE', 'provider response has no choices');
    }
    final choice = choices.first;
    final message = Json.get(choice, 'message') ?? const <String, dynamic>{};
    final calls = <ToolCall>[];
    for (final item in Json.array(message, 'tool_calls')) {
      final function = Json.get(item, 'function') ?? const <String, dynamic>{};
      calls.add(ToolCall(
        id: Json.string(item, 'id') ?? '',
        name: Json.string(function, 'name') ?? '',
        arguments: _arguments(Json.get(function, 'arguments')),
      ));
    }
    final usage = Json.get(data, 'usage') ?? const <String, dynamic>{};
    return Response(
      message: Message(
        role: roleAssistant,
        content: Json.string(message, 'content'),
        toolCalls: calls,
      ),
      usage: Usage(
        inputTokens: Json.integer(usage, 'prompt_tokens'),
        outputTokens: Json.integer(usage, 'completion_tokens'),
      ),
      finishReason: Json.string(choice, 'finish_reason'),
    );
  }

  /// Handles decodeHttpResponse().
  static dynamic decodeHttpResponse(int status, String body) {
    if (status < 200 || status >= 300) {
      throw PraxoError(
          'PROVIDER_HTTP', 'provider returned HTTP $status: ${_bounded(body)}');
    }
    try {
      return Json.parse(body);
    } on FormatException {
      throw const PraxoError(
          'PROVIDER_RESPONSE', 'provider returned invalid JSON');
    }
  }

  Map<String, dynamic> _messagePayload(Message message) {
    var content = message.content;
    if ((content == null || content.isEmpty) &&
        message.contentBlocks.isNotEmpty) {
      content = message.contentBlocks
          .where((block) => block.type == 'text' && block.text != null)
          .map((block) => block.text!)
          .join();
    }
    final out = <String, dynamic>{'role': message.role};
    if (content != null) {
      out['content'] = content;
    }
    if (message.role == roleAssistant && message.toolCalls.isNotEmpty) {
      out['tool_calls'] = message.toolCalls
          .map((call) => <String, dynamic>{
                'id': call.id,
                'type': 'function',
                'function': <String, dynamic>{
                  'name': call.name,
                  'arguments': Json.stringify(call.arguments),
                },
              })
          .toList();
    }
    if (message.role == roleTool && message.toolId != null) {
      out['tool_call_id'] = message.toolId;
    }
    return out;
  }

  Map<String, dynamic> _arguments(dynamic raw) {
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = Json.parse(raw);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } on FormatException {
        throw const PraxoError(
            'PROVIDER_RESPONSE', 'tool arguments are not valid JSON');
      }
      throw const PraxoError(
          'PROVIDER_RESPONSE', 'tool arguments must be an object');
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return <String, dynamic>{};
  }

  void _requireBaseUrl() {
    if (baseUrl.trim().isEmpty) {
      throw const PraxoError('PROVIDER_HTTP', 'provider base URL is required');
    }
  }

  String _endpoint(String path) {
    final trimmed = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    return '$trimmed$path';
  }

  dynamic _postSync(String path, Map<String, dynamic> payload) {
    throw const PraxoError('PROVIDER_HTTP',
        'synchronous HTTP transport cannot enforce timeout; use generateAsync or inject a bounded transport');
  }

  String _postStreamSync(String path, Map<String, dynamic> payload) {
    throw const PraxoError('PROVIDER_HTTP',
        'synchronous HTTP transport cannot enforce timeout; use generateAsync or inject a bounded streamTransport');
  }

  Future<dynamic> _postAsync(String path, Map<String, dynamic> payload) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(Uri.parse(_endpoint(path)));
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');
      if (apiKey != null) {
        request.headers.set('Authorization', 'Bearer $apiKey');
      }
      request.write(Json.stringify(payload));
      final response = await request.close().timeout(timeout);
      final success = response.statusCode >= 200 && response.statusCode < 300;
      final body = await readBoundedUtf8(
        response,
        success ? responseByteLimit : errorByteLimit,
        'openaicompat',
      ).timeout(timeout);
      return decodeHttpResponse(response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  static String _bounded(String body) =>
      body.length > 512 ? body.substring(0, 512) : body;
}
