import '../errors.dart';
import '../json.dart';
import '../models.dart';
import '../runtime.dart';

/// Signature for HarmovelaClock.
typedef HarmovelaClock = ({int seconds, int nanos}) Function();

/// Signature for HarmovelaTransport.
typedef HarmovelaTransport = HarmovelaResponse Function(
    String baseUrl, String path, String body, Map<String, String> headers);

/// The HarmovelaResponse API.
class HarmovelaResponse {
  /// The status value.
  final int status;
  /// The body value.
  final String body;

  /// Creates a HarmovelaResponse instance.
  const HarmovelaResponse(this.status, this.body);
}

({int seconds, int nanos}) _harmovelaDefaultClock() {
  final micros = DateTime.now().toUtc().microsecondsSinceEpoch;
  return (seconds: micros ~/ 1000000, nanos: (micros % 1000000) * 1000);
}

/// The HarmovelaSink API.
class HarmovelaSink implements EventSink {
  /// The maxBody value.
  static const int maxBody = 1024;

  /// The baseUrl value.
  final String baseUrl;
  /// The source value.
  final String source;
  /// The specVersion value.
  final String specVersion;
  /// The transport value.
  final HarmovelaTransport? transport;
  /// The clock value.
  final HarmovelaClock? clock;

  /// Creates a HarmovelaSink instance.
  HarmovelaSink({
    required String baseUrl,
    this.source = 'praxo-core',
    this.specVersion = '0.2',
    this.transport,
    this.clock,
  }) : baseUrl = baseUrl.replaceFirst(RegExp(r'/+$'), '');

  @override
  void emit(Event event) {
    if (baseUrl.isEmpty) {
      throw const PraxoError('HARMOVELA_URL', 'harmovela: base URL is required');
    }
    final at = (clock ?? _harmovelaDefaultClock)();
    final envelope = <String, dynamic>{
      'spec_version': specVersion.isEmpty ? '0.2' : specVersion,
      'id': _eventId(event, at),
      'type': event.type,
      'source': source.isEmpty ? 'praxo-core' : source,
      'created_at': _createdAt(at),
      'payload': _payload(event),
    };
    final body = Json.stringify(envelope);
    final headers = <String, String>{'content-type': 'application/json'};
    final response = transport != null
        ? transport!(baseUrl, '/events', body, headers)
        : throw const PraxoError('HARMOVELA_HTTP',
            'harmovela: synchronous default transport cannot enforce timeout; inject a bounded transport');
    if (response.status >= 200 && response.status < 300) return;
    final detail = response.body.length > maxBody
        ? response.body.substring(0, maxBody)
        : response.body;
    throw PraxoError(
        'HARMOVELA_HTTP', 'harmovela: HTTP ${response.status}: $detail');
  }

  Map<String, dynamic> _payload(Event event) {
    final payload = <String, dynamic>{};
    final data = event.data;
    if (data is Map) {
      data.forEach((key, value) => payload[key.toString()] = value);
    }
    if (event.sessionId.isNotEmpty) payload['session_id'] = event.sessionId;
    final runId = event.runId;
    if (runId != null && runId.isNotEmpty) payload['run_id'] = runId;
    return payload;
  }

  String _eventId(Event event, ({int seconds, int nanos}) at) {
    final runId = event.runId;
    final prefix = runId != null && runId.isNotEmpty
        ? runId
        : event.sessionId.isNotEmpty
            ? event.sessionId
            : 'event';
    final stamp = at.seconds * 1000000000 + at.nanos;
    return '$prefix-$stamp';
  }

  String _createdAt(({int seconds, int nanos}) at) {
    final utc =
        DateTime.fromMillisecondsSinceEpoch(at.seconds * 1000, isUtc: true);
    final date = '${_pad(utc.year, 4)}-${_pad(utc.month, 2)}-${_pad(utc.day, 2)}'
        'T${_pad(utc.hour, 2)}:${_pad(utc.minute, 2)}:${_pad(utc.second, 2)}';
    return '$date.${_pad(at.nanos, 9)}Z';
  }

  String _pad(int value, int width) => value.toString().padLeft(width, '0');
}
