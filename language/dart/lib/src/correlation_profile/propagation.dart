part of '../correlation_profile.dart';

bool _zeroHex(String value) =>
    value.isNotEmpty && value.codeUnits.every((code) => code == 0x30);

CorrelationTraceParent _parseTraceParent(dynamic value) {
  if (value is! String || value.runes.length > 55) {
    throw CorrelationProfile.invalid(
        'traceparent must be a string of at most 55 characters');
  }
  final match =
      RegExp(r'^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$')
          .firstMatch(value);
  if (match == null) {
    throw CorrelationProfile.invalid(
        'traceparent must be strict lowercase version 00');
  }
  final traceId = match.group(1)!;
  final spanId = match.group(2)!;
  final flags = match.group(3)!;
  if (_zeroHex(traceId)) {
    throw CorrelationProfile.invalid(
        'traceparent trace-id must not be all zero');
  }
  if (_zeroHex(spanId)) {
    throw CorrelationProfile.invalid(
        'traceparent parent-id must not be all zero');
  }
  final flagValue = int.parse(flags, radix: 16);
  return CorrelationTraceParent(
    version: '00',
    traceId: traceId,
    spanId: spanId,
    flags: flags,
    sampled: (flagValue & 1) == 1,
  );
}

String _formatTraceParent(dynamic traceId, dynamic spanId, dynamic flags) {
  if (traceId is! String ||
      !_matches(r'^[0-9a-f]{32}$', traceId) ||
      _zeroHex(traceId)) {
    throw CorrelationProfile.invalid(
        'trace-id must be 32 lowercase hex characters');
  }
  if (spanId is! String ||
      !_matches(r'^[0-9a-f]{16}$', spanId) ||
      _zeroHex(spanId)) {
    throw CorrelationProfile.invalid(
        'span-id must be 16 lowercase hex characters');
  }
  if (flags is! String || !_matches(r'^[0-9a-f]{2}$', flags)) {
    throw CorrelationProfile.invalid(
        'trace flags must be 2 lowercase hex characters');
  }
  final value = '00-$traceId-$spanId-$flags';
  _parseTraceParent(value);
  return value;
}

bool _validTraceStateKey(String key) =>
    _matches(r'^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$', key);

bool _validTraceStateValue(String value) {
  if (value.isEmpty || value.startsWith(' ') || value.endsWith(' ')) {
    return false;
  }
  for (final code in value.runes) {
    final allowed = (code >= 0x20 && code <= 0x2b) ||
        (code >= 0x2d && code <= 0x3c) ||
        (code >= 0x3e && code <= 0x7e);
    if (!allowed) return false;
  }
  return true;
}

List<CorrelationTraceStateMember> _parseTraceState(dynamic value) {
  if (value == null) return const <CorrelationTraceStateMember>[];
  if (value is! String) {
    throw CorrelationProfile.invalid('tracestate must be a string');
  }
  if (_hasControl(value)) {
    throw CorrelationProfile.invalid(
        'tracestate contains control characters');
  }
  if (utf8.encode(value).length > CorrelationProfile.maxTraceStateBytes) {
    throw CorrelationProfile.invalid('tracestate exceeds byte limit');
  }
  if (value.trim().isEmpty) {
    throw CorrelationProfile.invalid(
        'tracestate must not be empty when present');
  }
  final members = value.split(',');
  if (members.length > CorrelationProfile.maxTraceStateMembers) {
    throw CorrelationProfile.invalid('tracestate exceeds member limit');
  }
  final seen = <String>{};
  final parsed = <CorrelationTraceStateMember>[];
  for (final member in members) {
    final text = member.trim();
    final separator = text.indexOf('=');
    if (separator < 0) {
      throw CorrelationProfile.invalid("tracestate member missing '='");
    }
    final key = text.substring(0, separator);
    final val = text.substring(separator + 1);
    if (!_validTraceStateKey(key)) {
      throw CorrelationProfile.invalid('tracestate key invalid');
    }
    if (!seen.add(key)) {
      throw CorrelationProfile.invalid('duplicate tracestate key');
    }
    if (!_validTraceStateValue(val)) {
      throw CorrelationProfile.invalid('tracestate value invalid');
    }
    parsed.add(CorrelationTraceStateMember(key: key, value: val));
  }
  return parsed;
}

String _formatTraceState(List<CorrelationTraceStateMember> members) {
  if (members.isEmpty) return '';
  final value = members.map((item) => '${item.key}=${item.value}').join(',');
  _parseTraceState(value);
  return value;
}

Map<String, dynamic> _encodeObservation(
  dynamic traceId,
  dynamic spanId,
  dynamic flags,
  dynamic tracestate,
  dynamic traceparent,
) {
  var effectiveTraceId = traceId;
  var effectiveSpanId = spanId;
  var effectiveFlags = flags;
  if (traceparent != null) {
    final parsed = _parseTraceParent(traceparent);
    if (traceId != null || spanId != null) {
      throw CorrelationProfile.invalid(
          'provide traceparent or trace_id/span_id, not both');
    }
    effectiveTraceId = parsed.traceId;
    effectiveSpanId = parsed.spanId;
    effectiveFlags = parsed.flags;
  }
  final header =
      _formatTraceParent(effectiveTraceId, effectiveSpanId, effectiveFlags);
  final headers = <String, dynamic>{'traceparent': header};
  if (tracestate != null) {
    final parsed = _parseTraceState(tracestate);
    if (parsed.isNotEmpty) {
      headers['tracestate'] = _formatTraceState(parsed);
    }
  }
  return headers;
}

CorrelationObservation _decodeObservation(dynamic headers) {
  final object = _asObject(headers);
  if (object == null) {
    throw CorrelationProfile.invalid('headers must be an object');
  }
  final lowered = <String, String>{};
  for (final entry in object.entries) {
    final raw = entry.value;
    if (raw is! String) {
      throw CorrelationProfile.invalid(
          'header names and values must be strings');
    }
    if (_hasControl(raw)) {
      throw CorrelationProfile.invalid(
          'header value contains control characters');
    }
    lowered[entry.key.toLowerCase()] = raw;
  }
  final rawTraceParent = lowered['traceparent'];
  if (rawTraceParent == null) {
    throw CorrelationProfile.invalid('traceparent header is required');
  }
  final parsed = _parseTraceParent(rawTraceParent);
  String? normalizedState;
  if (lowered.containsKey('tracestate')) {
    final state = _parseTraceState(lowered['tracestate']);
    final normalized = _formatTraceState(state);
    normalizedState = normalized.isEmpty ? null : normalized;
  }
  return CorrelationObservation(
    traceId: parsed.traceId,
    spanId: parsed.spanId,
    flags: parsed.flags,
    sampled: parsed.sampled,
    tracestate: normalizedState,
  );
}

CorrelationEnvelope _encodeEnvelope(CorrelationSnapshot snapshot) {
  final validated = _validateSnapshot(snapshot);
  final runId = validated.runId;
  final rootRunId = validated.rootRunId;
  if (runId == null || rootRunId == null) {
    throw CorrelationProfile.invalid(
        'propagated snapshot requires runId and rootRunId');
  }
  if (validated.domainRefs.length >
      CorrelationProfile.maxWorkerEnvelopeDomainRefs) {
    throw CorrelationProfile.invalid('domainRefs exceeds propagation limit');
  }
  if (validated.causalLinks.length >
      CorrelationProfile.maxPropagationCausalLinks) {
    throw CorrelationProfile.invalid('causalLinks exceeds propagation limit');
  }
  CorrelationRef? projected(CorrelationRef? ref) {
    if (ref == null) return null;
    return CorrelationRef(
      source: ref.source,
      type: ref.type,
      id: ref.id,
      version: ref.version,
      verified: false,
    );
  }

  final envelope = CorrelationEnvelope(
    kind: CorrelationProfile.propagationKind,
    version: CorrelationProfile.propagationVersion,
    runId: runId,
    rootRunId: rootRunId,
    sessionId: validated.sessionId,
    correlationRef: projected(validated.correlationRef),
    sessionRef: projected(validated.sessionRef),
    processRef: projected(validated.processRef),
    checkpointRef: projected(validated.checkpointRef),
    domainRefs: validated.domainRefs.map((ref) => projected(ref)!).toList(),
    causalLinks: validated.causalLinks
        .map((link) => CorrelationCausalLink(
              type: link.type,
              target: projected(link.target)!,
            ))
        .toList(),
  );
  if (utf8.encode(_canonicalJson(envelope.toJson())).length >
      CorrelationProfile.maxEnvelopeBytes) {
    throw CorrelationProfile.invalid('envelope exceeds byte budget');
  }
  return envelope;
}

CorrelationSnapshot _decodeEnvelope(dynamic value) {
  final object = _asObject(value);
  if (object == null) {
    throw CorrelationProfile.invalid('envelope must be an object');
  }
  const allowed = {
    'kind', 'version', 'runId', 'rootRunId', 'sessionId', 'correlationRef',
    'sessionRef', 'processRef', 'checkpointRef', 'domainRefs', 'causalLinks',
  };
  if (object.keys.any((key) => !allowed.contains(key))) {
    throw CorrelationProfile.invalid('envelope contains unknown fields');
  }
  if (object['kind'] != CorrelationProfile.propagationKind ||
      object['version'] != CorrelationProfile.propagationVersion) {
    throw CorrelationProfile.invalid('envelope kind or version mismatch');
  }
  if (utf8.encode(_canonicalJson(object)).length >
      CorrelationProfile.maxEnvelopeBytes) {
    throw CorrelationProfile.invalid('envelope exceeds byte budget');
  }
  if (!object.containsKey('runId') || !object.containsKey('rootRunId')) {
    throw CorrelationProfile.invalid(
        'envelope requires runId and rootRunId');
  }
  final snapshot = <String, dynamic>{};
  for (final key in const ['runId', 'rootRunId', 'sessionId']) {
    if (object.containsKey(key)) snapshot[key] = object[key];
  }
  for (final key in const [
    'correlationRef', 'sessionRef', 'processRef', 'checkpointRef',
  ]) {
    if (object.containsKey(key)) snapshot[key] = object[key];
  }
  if (object.containsKey('domainRefs')) {
    final raw = _asList(object['domainRefs']);
    if (raw == null ||
        raw.length > CorrelationProfile.maxWorkerEnvelopeDomainRefs) {
      throw CorrelationProfile.invalid(
          'envelope domainRefs exceeds propagation limit');
    }
    snapshot['domainRefs'] = raw;
  }
  if (object.containsKey('causalLinks')) {
    final raw = _asList(object['causalLinks']);
    if (raw == null ||
        raw.length > CorrelationProfile.maxPropagationCausalLinks) {
      throw CorrelationProfile.invalid(
          'envelope causalLinks exceeds propagation limit');
    }
    snapshot['causalLinks'] = raw;
  }
  return _snapshotFromValidated(
      _validateJson(snapshot, untrusted: true));
}

String _encodeWorker(CorrelationSnapshot snapshot) {
  final envelope = _encodeEnvelope(snapshot);
  final encoded = _canonicalJson(envelope.toJson());
  if (utf8.encode(encoded).length > CorrelationProfile.maxEnvelopeBytes) {
    throw CorrelationProfile.invalid('worker envelope exceeds byte budget');
  }
  return encoded;
}

CorrelationSnapshot _decodeWorker(dynamic payload) {
  final String text;
  if (payload is String) {
    text = payload;
  } else if (payload is List<int>) {
    try {
      text = utf8.decode(payload);
    } on FormatException {
      throw CorrelationProfile.invalid('worker payload is not valid JSON');
    }
  } else {
    throw CorrelationProfile.invalid('worker payload must be a JSON string');
  }
  if (utf8.encode(text).length > CorrelationProfile.maxEnvelopeBytes) {
    throw CorrelationProfile.invalid('worker envelope exceeds byte budget');
  }
  dynamic parsed;
  try {
    parsed = jsonDecode(text);
  } on FormatException {
    throw CorrelationProfile.invalid('worker payload is not valid JSON');
  }
  return _decodeEnvelope(parsed);
}

Map<String, dynamic> _encodeMcpMeta(CorrelationSnapshot snapshot) =>
    <String, dynamic>{
      CorrelationProfile.mcpMetaKey: _encodeEnvelope(snapshot).toJson(),
    };

CorrelationSnapshot _decodeMcpMeta(dynamic meta) {
  final object = _asObject(meta);
  if (object == null) {
    throw CorrelationProfile.invalid('MCP _meta must be an object');
  }
  if (!object.containsKey(CorrelationProfile.mcpMetaKey)) {
    throw CorrelationProfile.invalid(
        'MCP _meta missing correlation entry');
  }
  return _decodeEnvelope(object[CorrelationProfile.mcpMetaKey]);
}

CorrelationRef _projectUntrusted(CorrelationRef ref) => CorrelationRef(
      source: ref.source,
      type: ref.type,
      id: ref.id,
      version: ref.version,
      verified: false,
    );

CorrelationSnapshot _adoptContext(
  CorrelationSnapshot incoming,
  String localRunId, {
  String? sessionId,
  CorrelationRef? hostScopeRef,
}) {
  final validatedIncoming =
      _validateSnapshot(incoming, untrusted: true);
  final incomingRunId = validatedIncoming.runId;
  if (incomingRunId == null) {
    throw CorrelationProfile.invalid('propagated context has no runId');
  }
  final runId = _validId(localRunId);
  if (runId == incomingRunId) {
    throw CorrelationProfile.invalid(
        'adopted runId must differ from propagated runId');
  }
  final result = CorrelationSnapshot(
    runId: runId,
    rootRunId: runId,
    sessionId: sessionId ?? validatedIncoming.sessionId,
    correlationRef: validatedIncoming.correlationRef == null
        ? null
        : _projectUntrusted(validatedIncoming.correlationRef!),
    sessionRef: validatedIncoming.sessionRef == null
        ? null
        : _projectUntrusted(validatedIncoming.sessionRef!),
    processRef: validatedIncoming.processRef == null
        ? null
        : _projectUntrusted(validatedIncoming.processRef!),
    checkpointRef: validatedIncoming.checkpointRef == null
        ? null
        : _projectUntrusted(validatedIncoming.checkpointRef!),
    domainRefs: validatedIncoming.domainRefs
        .take(CorrelationProfile.maxWorkerEnvelopeDomainRefs)
        .map(_projectUntrusted)
        .toList(),
  );
  if (hostScopeRef != null) {
    result.scopeRef = _validateRef(hostScopeRef.toJson(),
        allowedTypes: ['scope'], untrusted: false);
  }
  final links = validatedIncoming.causalLinks
      .map((link) => CorrelationCausalLink(
            type: link.type,
            target: _projectUntrusted(link.target),
          ))
      .toList();
  final newLink = CorrelationCausalLink(
    type: 'links-run',
    target: CorrelationRef(
      source: 'praxo-core',
      type: 'run',
      id: incomingRunId,
      verified: false,
    ),
  );
  if (!links.any((item) => _linkKey(item) == _linkKey(newLink))) {
    links.add(newLink);
  }
  if (links.isNotEmpty) {
    if (links.length > CorrelationProfile.maxCausalLinks) {
      throw CorrelationProfile.invalid(
          'adopted causalLinks exceed snapshot limit');
    }
    result.causalLinks = links;
  }
  return _validateSnapshot(result);
}

CorrelationSnapshot _adoptWorkerContext(
  dynamic payload,
  String localRunId, {
  String? sessionId,
  CorrelationRef? hostScopeRef,
}) =>
    _adoptContext(_decodeWorker(payload), localRunId,
        sessionId: sessionId, hostScopeRef: hostScopeRef);

CorrelationSnapshot _adoptMcpContext(
  dynamic meta,
  String localRunId, {
  String? sessionId,
  CorrelationRef? hostScopeRef,
}) =>
    _adoptContext(_decodeMcpMeta(meta), localRunId,
        sessionId: sessionId, hostScopeRef: hostScopeRef);
