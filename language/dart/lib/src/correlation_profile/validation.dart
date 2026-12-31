part of '../correlation_profile.dart';

class _RefKey {
  final String source;
  final String type;
  final String id;
  final String? version;

  const _RefKey(this.source, this.type, this.id, this.version);

  @override
  bool operator ==(Object other) =>
      other is _RefKey &&
      other.source == source &&
      other.type == type &&
      other.id == id &&
      other.version == version;

  @override
  int get hashCode => Object.hash(source, type, id, version);
}

class _LinkKey {
  final String type;
  final _RefKey target;

  const _LinkKey(this.type, this.target);

  @override
  bool operator ==(Object other) =>
      other is _LinkKey && other.type == type && other.target == target;

  @override
  int get hashCode => Object.hash(type, target);
}

Map<String, dynamic>? _asObject(dynamic value) {
  if (value == null) return null;
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    final result = <String, dynamic>{};
    for (final entry in value.entries) {
      if (entry.key is! String) return null;
      result[entry.key as String] = entry.value;
    }
    return result;
  }
  return null;
}

List<dynamic>? _asList(dynamic value) {
  if (value is List) return value;
  return null;
}

bool _hasControl(String text) =>
    text.runes.any((rune) => rune < 32 || rune == 127);

bool _matches(String pattern, String value) =>
    RegExp(pattern).firstMatch(value)?.group(0) == value;

String _trimmed(String value) => value.trim();

String _validId(dynamic value) {
  if (value is! String || value.isEmpty || value != _trimmed(value)) {
    throw CorrelationProfile.invalid(
        'id must be a non-empty trimmed string');
  }
  if (value.runes.length > CorrelationProfile.maxIdLength ||
      _hasControl(value)) {
    throw CorrelationProfile.invalid(
        'id exceeds length or contains control characters');
  }
  if (!_matches(r'^[A-Za-z0-9._:-]{1,128}$', value)) {
    throw CorrelationProfile.invalid('id format rejected');
  }
  return value;
}

String _validSessionId(dynamic value) {
  if (value is! String ||
      value.isEmpty ||
      value.runes.length > CorrelationProfile.maxIdLength ||
      value != _trimmed(value) ||
      _hasControl(value)) {
    throw CorrelationProfile.invalid('sessionId invalid');
  }
  return value;
}

CorrelationRef _validateRef(dynamic value,
    {List<String>? allowedTypes, bool untrusted = false}) {
  final object = _asObject(value);
  if (object == null) {
    throw CorrelationProfile.invalid('ref must be an object');
  }
  const allowedKeys = {'source', 'type', 'id', 'version', 'verified'};
  if (object.keys.any((key) => !allowedKeys.contains(key))) {
    throw CorrelationProfile.invalid('ref contains unknown fields');
  }
  final source = object['source'];
  if (source is! String ||
      !_matches(r'^[a-z0-9][a-z0-9._-]{0,63}$', source)) {
    throw CorrelationProfile.invalid('ref source invalid');
  }
  final type = object['type'];
  if (type is! String ||
      !CorrelationProfile.refTypes.contains(type) ||
      !_matches(r'^[a-z][a-zA-Z0-9]{0,63}$', type)) {
    throw CorrelationProfile.invalid('ref type not in frozen enum');
  }
  if (allowedTypes != null && !allowedTypes.contains(type)) {
    throw CorrelationProfile.invalid(
        'ref type not allowed for this field or edge');
  }
  final id = object['id'];
  if (id is! String ||
      id.isEmpty ||
      id != _trimmed(id) ||
      id.runes.length > CorrelationProfile.maxRefIdLength ||
      _hasControl(id)) {
    throw CorrelationProfile.invalid('ref id invalid');
  }
  String? version;
  if (object.containsKey('version')) {
    final rawVersion = object['version'];
    if (rawVersion is! String ||
        rawVersion.isEmpty ||
        rawVersion.runes.length > CorrelationProfile.maxRefVersionLength ||
        _hasControl(rawVersion)) {
      throw CorrelationProfile.invalid('ref version invalid');
    }
    version = rawVersion;
  }
  var verified = false;
  if (object.containsKey('verified')) {
    final raw = object['verified'];
    if (raw is! bool) {
      throw CorrelationProfile.invalid('ref verified must be a boolean');
    }
    verified = raw;
  }
  return CorrelationRef(
    source: source,
    type: type,
    id: id,
    version: version,
    verified: untrusted ? false : verified,
  );
}

_RefKey _refKey(CorrelationRef ref) =>
    _RefKey(ref.source, ref.type, ref.id, ref.version);

_LinkKey _linkKey(CorrelationCausalLink link) =>
    _LinkKey(link.type, _refKey(link.target));

CorrelationCausalLink _validateLink(dynamic value,
    {bool untrusted = false}) {
  final object = _asObject(value);
  if (object == null ||
      object.length != 2 ||
      !object.containsKey('type') ||
      !object.containsKey('target')) {
    throw CorrelationProfile.invalid(
        'causal link must have exactly type and target');
  }
  final type = object['type'];
  if (type is! String || !CorrelationProfile.causalEdges.containsKey(type)) {
    throw CorrelationProfile.invalid('causal edge type not in frozen enum');
  }
  final target = _validateRef(object['target'],
      allowedTypes: CorrelationProfile.causalEdges[type], untrusted: untrusted);
  return CorrelationCausalLink(type: type, target: target);
}

Map<String, dynamic> _validateJson(dynamic value,
    {bool untrusted = false}) {
  final object = _asObject(value);
  if (object == null) {
    throw CorrelationProfile.invalid('snapshot must be an object');
  }
  const fields = {
    'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId', 'sessionId',
    'scopeRef', 'correlationRef', 'sessionRef', 'processRef', 'checkpointRef',
    'domainRefs', 'causalLinks',
  };
  if (object.keys.any((key) => !fields.contains(key))) {
    throw CorrelationProfile.invalid('snapshot contains unknown fields');
  }
  final result = <String, dynamic>{};
  for (final key in const [
    'runId', 'rootRunId', 'parentRunId', 'actionId', 'attemptId',
  ]) {
    if (object.containsKey(key)) result[key] = _validId(object[key]);
  }
  if (object.containsKey('sessionId')) {
    result['sessionId'] = _validSessionId(object['sessionId']);
  }
  if (result['runId'] != null &&
      result['parentRunId'] != null &&
      result['runId'] == result['parentRunId']) {
    throw CorrelationProfile.invalid('run cannot be its own parent');
  }
  const refFields = <String, String>{
    'scopeRef': 'scope',
    'correlationRef': 'correlation',
    'sessionRef': 'session',
    'processRef': 'process',
    'checkpointRef': 'checkpoint',
  };
  for (final entry in refFields.entries) {
    if (!object.containsKey(entry.key)) continue;
    if (object[entry.key] == null) {
      throw CorrelationProfile.invalid(
          '${entry.key} must be omitted when absent, not null');
    }
    result[entry.key] = _validateRef(object[entry.key],
            allowedTypes: [entry.value], untrusted: untrusted)
        .toJson();
  }
  if (object.containsKey('domainRefs')) {
    final raw = _asList(object['domainRefs']);
    if (raw == null || raw.length > CorrelationProfile.maxDomainRefs) {
      throw CorrelationProfile.invalid('domainRefs exceeds limit');
    }
    final merged = <_RefKey, CorrelationRef>{};
    for (final item in raw) {
      final ref = _validateRef(item, untrusted: untrusted);
      final key = _refKey(ref);
      merged.putIfAbsent(key, () => ref);
    }
    if (merged.isNotEmpty) {
      result['domainRefs'] = merged.values.map((ref) => ref.toJson()).toList();
    }
  }
  if (object.containsKey('causalLinks')) {
    final raw = _asList(object['causalLinks']);
    if (raw == null || raw.length > CorrelationProfile.maxCausalLinks) {
      throw CorrelationProfile.invalid('causalLinks exceeds limit');
    }
    final merged = <_LinkKey, CorrelationCausalLink>{};
    for (final item in raw) {
      final link = _validateLink(item, untrusted: untrusted);
      final key = _linkKey(link);
      merged.putIfAbsent(key, () => link);
    }
    if (merged.isNotEmpty) {
      result['causalLinks'] =
          merged.values.map((link) => link.toJson()).toList();
    }
  }
  if (utf8.encode(_canonicalJson(result)).length >
      CorrelationProfile.maxSnapshotBytes) {
    throw CorrelationProfile.invalid('snapshot exceeds byte budget');
  }
  return result;
}

CorrelationSnapshot _snapshotFromValidated(Map<String, dynamic> result) {
  String? stringField(String key) =>
      result[key] is String ? result[key] as String : null;
  CorrelationRef? refField(String key) {
    final raw = result[key];
    if (raw == null) return null;
    return _validateRef(raw);
  }

  final domain = <CorrelationRef>[];
  final rawDomain = _asList(result['domainRefs']);
  if (rawDomain != null) {
    for (final item in rawDomain) {
      domain.add(_validateRef(item));
    }
  }
  final links = <CorrelationCausalLink>[];
  final rawLinks = _asList(result['causalLinks']);
  if (rawLinks != null) {
    for (final item in rawLinks) {
      links.add(_validateLink(item));
    }
  }
  return CorrelationSnapshot(
    runId: stringField('runId'),
    rootRunId: stringField('rootRunId'),
    parentRunId: stringField('parentRunId'),
    actionId: stringField('actionId'),
    attemptId: stringField('attemptId'),
    sessionId: stringField('sessionId'),
    scopeRef: refField('scopeRef'),
    correlationRef: refField('correlationRef'),
    sessionRef: refField('sessionRef'),
    processRef: refField('processRef'),
    checkpointRef: refField('checkpointRef'),
    domainRefs: domain,
    causalLinks: links,
  );
}

String _canonicalJson(dynamic value) {
  if (value == null) return 'null';
  if (value is bool) return value ? 'true' : 'false';
  if (value is num) {
    if (value is int) return value.toString();
    if (value.isFinite && value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }
  if (value is String) return _quoteJson(value);
  if (value is List) {
    return '[${value.map(_canonicalJson).join(',')}]';
  }
  if (value is Map) {
    final keys = value.keys.map((key) => key as String).toList()..sort();
    return '{${keys.map((key) => '${_quoteJson(key)}:${_canonicalJson(value[key])}').join(',')}}';
  }
  return 'null';
}

String _quoteJson(String text) {
  final buffer = StringBuffer('"');
  for (final code in text.runes) {
    switch (code) {
      case 0x22:
        buffer.write(r'\"');
        break;
      case 0x5c:
        buffer.write(r'\\');
        break;
      case 0x08:
        buffer.write(r'\b');
        break;
      case 0x0c:
        buffer.write(r'\f');
        break;
      case 0x0a:
        buffer.write(r'\n');
        break;
      case 0x0d:
        buffer.write(r'\r');
        break;
      case 0x09:
        buffer.write(r'\t');
        break;
      default:
        if (code < 0x20) {
          buffer.write(r'\u00');
          buffer.write(code.toRadixString(16).padLeft(2, '0'));
        } else {
          buffer.writeCharCode(code);
        }
    }
  }
  buffer.write('"');
  return buffer.toString();
}
