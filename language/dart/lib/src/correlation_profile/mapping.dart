part of '../correlation_profile.dart';

const Map<String, Map<String, String>> _productTypes = {
  'nomivela': {
    'registryAgent': 'registryAgent',
    'namespace': 'namespace',
    'instance': 'instance',
    'evidence': 'external',
  },
  'eidovela': {'verifiedContext': 'principal'},
  'symbivela': {'approval': 'approval', 'humanDecision': 'humanDecision'},
  'rheovela': {'process': 'process', 'event': 'event'},
  'aegivela': {
    'policyEvaluation': 'policyEvaluation',
    'policyDecision': 'policyDecision',
    'approval': 'approval',
    'grant': 'grant',
    'evidence': 'external',
  },
  'harmovela': {'envelope': 'correlation', 'event': 'event'},
  'kelivela': {'sandbox': 'sandbox', 'operation': 'operation'},
  'ontovela': {
    'twin': 'twin',
    'assertion': 'assertion',
    'snapshot': 'snapshot',
    'effect': 'effect',
    'receipt': 'receipt',
  },
};

bool _jsonTruthy(dynamic value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value.isNotEmpty;
  if (value is List) return value.isNotEmpty;
  if (value is Map) return value.isNotEmpty;
  return true;
}

Map<String, dynamic> _mappingRecord(dynamic value, String label) {
  final object = _asObject(value);
  if (object == null) {
    throw CorrelationProfile.invalid('$label must be an object');
  }
  return object;
}

String _mappingText(Map<String, dynamic> record, String key,
    [String? label]) {
  final name = label ?? key;
  final value = record[key];
  if (value is! String ||
      value.isEmpty ||
      value != _trimmed(value) ||
      _hasControl(value)) {
    throw CorrelationProfile.invalid(
        '$name must be a non-empty trimmed string');
  }
  return value;
}

CorrelationRef _mapRef(String product, String kind, dynamic record,
    {bool trusted = false}) {
  final mapping = _productTypes[product];
  if (mapping == null) {
    throw CorrelationProfile.invalid('unknown product: $product');
  }
  final coreType = mapping[kind];
  if (coreType == null) {
    throw CorrelationProfile.invalid(
        'unknown $product mapping kind: $kind');
  }
  final object = _mappingRecord(record, 'product record');
  final id = _mappingText(object, 'id');
  final ref = <String, dynamic>{
    'source': product,
    'type': coreType,
    'id': id,
  };
  if (object.containsKey('version')) {
    ref['version'] = _mappingText(object, 'version');
  }
  var verified = false;
  if (object.containsKey('verified')) {
    final raw = object['verified'];
    if (raw is! bool) {
      throw CorrelationProfile.invalid('verified must be boolean');
    }
    verified = raw;
  }
  ref['verified'] = trusted ? verified : false;
  return _validateRef(ref, allowedTypes: [coreType], untrusted: !trusted);
}

CorrelationRef _mapNomivelaEvidence(dynamic record) {
  final object = _mappingRecord(record, 'NOMIVELA evidence');
  final source = _mappingText(object, 'source', 'evidence source');
  final correlationId =
      _mappingText(object, 'correlationId', 'evidence correlationId');
  String evidenceId;
  final rawId = object['id'];
  if (rawId != null && _jsonTruthy(rawId)) {
    if (rawId is! String) {
      throw CorrelationProfile.invalid(
          'NOMIVELA evidence id must be a string');
    }
    evidenceId = rawId;
  } else {
    evidenceId = '$source:$correlationId';
  }
  final mapped = <String, dynamic>{'id': evidenceId};
  if (object.containsKey('version')) mapped['version'] = object['version'];
  return _mapRef('nomivela', 'evidence', mapped, trusted: false);
}

Map<String, dynamic> _mapEidovelaContext(dynamic record, dynamic profile) {
  final object = _mappingRecord(record, 'EIDOVELA verified context');
  if (profile is! String || (profile != 'v2' && profile != 'v3')) {
    throw CorrelationProfile.invalid('EIDOVELA profile must be v2 or v3');
  }
  final issuer = _mappingText(object, 'issuer', 'EIDOVELA issuer');
  final subject = object['subjectRef'];
  String subjectId;
  if (subject is Map) {
    final subjectObject = _asObject(subject);
    if (subjectObject == null) {
      throw CorrelationProfile.invalid(
          'EIDOVELA verified context requires subjectRef');
    }
    subjectId =
        _mappingText(subjectObject, 'id', 'EIDOVELA subjectRef.id');
  } else if (subject is String) {
    subjectId = _mappingText(object, 'subjectRef', 'EIDOVELA subjectRef');
  } else {
    throw CorrelationProfile.invalid(
        'EIDOVELA verified context requires subjectRef');
  }
  String? namespace;
  if (profile == 'v3') {
    if (object.containsKey('tenant_id')) {
      throw CorrelationProfile.invalid(
          'EIDOVELA v3 uses namespace, not legacy tenant_id');
    }
    namespace =
        _mappingText(object, 'namespace', 'EIDOVELA v3 namespace');
  }
  final composite = '$issuer:${namespace ?? '-'}:$subjectId';
  final verifiedRaw =
      object.containsKey('verified') ? object['verified'] : false;
  final principal = _mapRef(
    'eidovela',
    'verifiedContext',
    <String, dynamic>{
      'id': composite,
      'version': profile,
      'verified': verifiedRaw,
    },
    trusted: false,
  );
  final result = <String, dynamic>{
    'profile': profile,
    'issuer': issuer,
    'principalRef': principal.toJson(),
    'namespace': namespace,
  };
  if (profile == 'v2' && object.containsKey('tenant_id')) {
    final raw = object['tenant_id'];
    if (raw is! String || raw.trim().isEmpty) {
      throw CorrelationProfile.invalid('EIDOVELA raw tenant_id invalid');
    }
    result['rawTenantClaim'] = raw;
  }
  return result;
}

CorrelationRef _mapSymbivelaRecord(dynamic record) {
  final object = _mappingRecord(record, 'SYMBIVELA record');
  final kind = object['kind'];
  String coreKind;
  dynamic identifier;
  if (kind == 'approval') {
    coreKind = 'approval';
    final approvalId = object['approval_id'];
    identifier = _jsonTruthy(approvalId) ? approvalId : object['id'];
  } else if (kind == 'humanDecision') {
    coreKind = 'humanDecision';
    final decisionId = object['decision_id'];
    identifier = _jsonTruthy(decisionId) ? decisionId : object['id'];
  } else {
    throw CorrelationProfile.invalid('unknown SYMBIVELA mapping kind');
  }
  final mapped = <String, dynamic>{'id': identifier};
  if (object.containsKey('version')) mapped['version'] = object['version'];
  return _mapRef('symbivela', coreKind, mapped, trusted: false);
}

Map<String, dynamic> _mapRheovelaRecord(dynamic record) {
  final object = _mappingRecord(record, 'RHEOVELA record');
  final kind = object['kind'];
  CorrelationRef ref;
  if (kind == 'process') {
    final streamId = object['stream_id'];
    final identifier = _jsonTruthy(streamId) ? streamId : object['id'];
    ref = _mapRef('rheovela', 'process', <String, dynamic>{'id': identifier},
        trusted: false);
  } else if (kind == 'event') {
    ref = _mapRef('rheovela', 'event',
        <String, dynamic>{'id': _mappingText(object, 'id')},
        trusted: false);
  } else {
    throw CorrelationProfile.invalid('unknown RHEOVELA mapping kind');
  }
  return <String, dynamic>{
    'ref': ref.toJson(),
    'orderingAuthority': 'rheovela',
  };
}

Map<String, dynamic> _mapAegivelaRecord(dynamic record) {
  final object = _mappingRecord(record, 'AEGIVELA record');
  final kind = _mappingText(object, 'kind');
  if (!const {'policyEvaluation', 'policyDecision', 'approval', 'grant', 'evidence'}
      .contains(kind)) {
    throw CorrelationProfile.invalid('unknown AEGIVELA mapping kind');
  }
  final mapped = <String, dynamic>{'id': object['id']};
  if (object.containsKey('version')) mapped['version'] = object['version'];
  final ref = _mapRef('aegivela', kind, mapped, trusted: false);
  return <String, dynamic>{'ref': ref.toJson()};
}

Map<String, dynamic> _mapHarmovelaEnvelope(dynamic record) {
  final object = _mappingRecord(record, 'Harmovela envelope');
  final envelopeId = _mappingText(object, 'id');
  _mappingText(object, 'source');
  final eventRef =
      _mapRef('harmovela', 'event', <String, dynamic>{'id': envelopeId},
          trusted: false);
  final result = <String, dynamic>{
    'eventRef': eventRef.toJson(),
    'causalLinks': <dynamic>[],
  };
  if (object.containsKey('correlation_id')) {
    final correlationId = _mappingText(object, 'correlation_id');
    final mapped = _mapRef(
        'harmovela', 'envelope', <String, dynamic>{'id': correlationId},
        trusted: false);
    result['correlationRef'] = CorrelationRef(
      source: 'harmovela',
      type: 'correlation',
      id: mapped.id,
      verified: false,
    ).toJson();
  }
  if (object.containsKey('causation_id')) {
    final causationId = _mappingText(object, 'causation_id');
    result['causalLinks'] = <dynamic>[
      CorrelationCausalLink(
        type: 'triggered-by',
        target: CorrelationRef(
          source: 'harmovela',
          type: 'event',
          id: causationId,
          verified: false,
        ),
      ).toJson(),
    ];
  }
  return result;
}

void _validateObserved(Map<String, dynamic> record, String label) {
  final sourceVerified = record['sourceVerified'];
  if (sourceVerified is! bool || !sourceVerified) {
    throw CorrelationProfile.invalid(
        '$label: observed state requires sourceVerified');
  }
  if (record['sourceClass'] != 'independent-observer') {
    throw CorrelationProfile.invalid(
        '$label: observed state requires independent-observer');
  }
  final evidence = _asObject(record['evidenceRef']);
  if (evidence == null || evidence.isEmpty) {
    throw CorrelationProfile.invalid(
        '$label: observed state requires evidenceRef');
  }
  _validateRef(evidence);
}

Map<String, dynamic> _mapOntovelaAssertion(dynamic record) {
  final object = _mappingRecord(record, 'ONTOVELA StateAssertion');
  final assertionId = _mappingText(object, 'id');
  _mappingText(object, 'source');
  final stateKind = _mappingText(object, 'stateKind');
  if (!CorrelationProfile.worldStateKinds.contains(stateKind)) {
    throw CorrelationProfile.invalid(
        'ONTOVELA stateKind not in frozen enum');
  }
  final String basis;
  if (object.containsKey('basisStatus')) {
    final raw = object['basisStatus'];
    if (raw is! String) {
      throw CorrelationProfile.invalid(
          'ONTOVELA basisStatus not in frozen enum');
    }
    basis = raw;
  } else {
    basis = 'ready';
  }
  if (!CorrelationProfile.worldBasisStatuses.contains(basis)) {
    throw CorrelationProfile.invalid(
        'ONTOVELA basisStatus not in frozen enum');
  }
  if (basis == 'ready' &&
      !CorrelationProfile.realBasisAllowedKinds.contains(stateKind)) {
    throw CorrelationProfile.invalid(
        'ONTOVELA ready basis requires observed, reported or derived state');
  }
  if (stateKind == 'observed') {
    _validateObserved(object, 'ONTOVELA assertion');
  }
  final ref = _mapRef('ontovela', 'assertion',
      <String, dynamic>{'id': assertionId},
      trusted: false);
  final result = <String, dynamic>{
    'assertionRef': ref.toJson(),
    'stateKind': stateKind,
    'basisStatus': basis,
  };
  if (object.containsKey('evidenceRef')) {
    result['evidenceRef'] =
        _validateRef(object['evidenceRef'], untrusted: true).toJson();
  }
  return result;
}

Map<String, dynamic> _mapOntovelaEffect(dynamic record) {
  final object = _mappingRecord(record, 'ONTOVELA effect');
  final effectId = _mappingText(object, 'effectId');
  final stateKind = _mappingText(object, 'stateKind');
  if (!CorrelationProfile.worldStateKinds.contains(stateKind)) {
    throw CorrelationProfile.invalid(
        'ONTOVELA effect stateKind is required and must be in frozen enum');
  }
  if (stateKind == 'observed') {
    _validateObserved(object, 'ONTOVELA effect');
  }
  if (_asObject(object['evidenceRef']) == null) {
    throw CorrelationProfile.invalid('ONTOVELA effect requires evidenceRef');
  }
  final effectRef = _mapRef('ontovela', 'effect',
      <String, dynamic>{'id': effectId},
      trusted: false);
  String assertionId;
  final rawAssertion = object['assertionId'];
  if (rawAssertion != null && _jsonTruthy(rawAssertion)) {
    if (rawAssertion is! String) {
      throw CorrelationProfile.invalid(
          'ONTOVELA assertionId must be a string');
    }
    assertionId = rawAssertion;
  } else {
    assertionId = 'effect:$effectId';
  }
  final assertionRef = _mapRef('ontovela', 'assertion',
      <String, dynamic>{'id': assertionId},
      trusted: false);
  final evidence = _validateRef(object['evidenceRef'], untrusted: true);
  return <String, dynamic>{
    'effectRef': effectRef.toJson(),
    'assertionRef': assertionRef.toJson(),
    'stateKind': stateKind,
    'evidenceRef': evidence.toJson(),
  };
}

Map<String, dynamic> _mapKelivelaRecord(dynamic record) {
  final object = _mappingRecord(record, 'Kelivela record');
  final kind = object['kind'];
  if (kind != 'sandbox' && kind != 'operation') {
    throw CorrelationProfile.invalid('unknown Kelivela mapping kind');
  }
  final id = _mappingText(object, 'id');
  final ref = _mapRef('kelivela', kind as String,
      <String, dynamic>{'id': id},
      trusted: false);
  return <String, dynamic>{'ref': ref.toJson()};
}
