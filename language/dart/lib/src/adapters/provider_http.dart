import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../errors.dart';
import '../json.dart';

const int responseByteLimit = 16 << 20;
const int errorByteLimit = 64 << 10;

Future<String> readBoundedUtf8(
  Stream<List<int>> stream,
  int limit,
  String provider,
) async {
  final bytes = await stream.fold<List<int>>(<int>[], (bytes, chunk) {
    if (chunk.length > limit - bytes.length) {
      throw PraxoError(
          'PROVIDER_HTTP', '$provider: response exceeds size limit');
    }
    bytes.addAll(chunk);
    return bytes;
  });
  return utf8.decode(bytes);
}

/// Handles postSync().
dynamic postSync({
  required Uri uri,
  required Map<String, dynamic> payload,
  required Map<String, String> headers,
  required Duration timeout,
}) {
  throw const PraxoError('PROVIDER_HTTP',
      'synchronous HTTP transport cannot enforce timeout; use generateAsync or inject a bounded transport');
}

/// Handles postTextSync().
String postTextSync({
  required Uri uri,
  required Map<String, dynamic> payload,
  required Map<String, String> headers,
  required Duration timeout,
}) {
  throw const PraxoError('PROVIDER_HTTP',
      'synchronous HTTP transport cannot enforce timeout; use generateAsync or inject a bounded transport');
}

/// Handles postAsync().
Future<dynamic> postAsync({
  required Uri uri,
  required Map<String, dynamic> payload,
  required Map<String, String> headers,
  required Duration timeout,
  String provider = 'provider',
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.postUrl(uri);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    request.write(Json.stringify(payload));
    final response = await request.close().timeout(timeout);
    final success = response.statusCode >= 200 && response.statusCode < 300;
    final body = await readBoundedUtf8(
      response,
      success ? responseByteLimit : errorByteLimit,
      provider,
    ).timeout(timeout);
    return decodeHttpResponse(response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

/// Handles decodeHttpResponse().
dynamic decodeHttpResponse(int status, String body) {
  if (status < 200 || status >= 300) {
    throw PraxoError(
        'PROVIDER_HTTP', 'provider returned HTTP $status: ${bounded(body)}');
  }
  try {
    return Json.parse(body);
  } on FormatException {
    throw const PraxoError(
        'PROVIDER_RESPONSE', 'provider returned invalid JSON');
  }
}

/// Handles bounded().
String bounded(String value) =>
    value.length <= 512 ? value : value.substring(0, 512);
