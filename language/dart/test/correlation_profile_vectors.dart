import 'dart:convert';
import 'dart:io';

import '../lib/praxo_core.dart';

void correlationCheck(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Directory correlationSpecRoot() {
  final configured = Platform.environment['PRAXO_SPEC_ROOT'];
  if (configured != null) {
    final root = Directory(configured);
    correlationCheck(
        File('${root.path}/contract-0.5.0/profile.json').existsSync(),
        'configured spec root missing');
    return root;
  }
  var directory = Directory.current;
  while (true) {
    final root = Directory('${directory.path}/spec');
    if (File('${root.path}/contract-0.5.0/profile.json').existsSync()) {
      return root;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('contract-0.5.0 fixtures missing');
    }
    directory = parent;
  }
}

Map<String, dynamic> correlationFixture(String name) {
  final file = File('${correlationSpecRoot().path}/contract-0.5.0/$name');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Map<String, dynamic> vectorObject(dynamic value, String label) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  throw PraxoError(
      CorrelationProfile.errorCodeInvalid, '$label must be an object');
}

String? vectorOptionalString(dynamic value) {
  if (value == null) return null;
  if (value is String) return value;
  throw PraxoError(CorrelationProfile.errorCodeInvalid, 'expected string');
}

String vectorRequiredString(dynamic value) {
  final text = vectorOptionalString(value);
  if (text == null) {
    throw PraxoError(CorrelationProfile.errorCodeInvalid, 'missing string');
  }
  return text;
}

bool vectorFlag(Map<String, dynamic> input, String key,
    [bool fallback = false]) {
  if (!input.containsKey(key)) return fallback;
  final value = input[key];
  if (value is! bool) {
    throw PraxoError(
        CorrelationProfile.errorCodeInvalid, '$key must be boolean');
  }
  return value;
}

CorrelationRef? vectorOptionalRef(dynamic value, String type) {
  if (value == null) return null;
  return CorrelationProfile.validateRef(value,
      allowedTypes: [type], untrusted: false);
}

CorrelationSnapshot vectorSnapshot(dynamic value) =>
    CorrelationSnapshot.fromJson(value);

dynamic executeCorrelationVector(String op, dynamic input) {
  switch (op) {
    case 'validate':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.validateJson(data['snapshot'],
          untrusted: vectorFlag(data, 'untrusted'));
    case 'start_run':
      final data = vectorObject(input, 'input');
      final parent = data['parent'] == null
          ? null
          : vectorSnapshot(data['parent']);
      final host = CorrelationHostContext.fromJson(data['host']);
      return CorrelationProfile.startRun(
        parent: parent,
        runId: vectorRequiredString(data['run_id']),
        sessionId: vectorOptionalString(data['session_id']),
        host: host,
      ).toJson();
    case 'start_action':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.startAction(vectorSnapshot(data['snapshot']),
          vectorRequiredString(data['action_id'])).toJson();
    case 'start_attempt':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.startAttempt(vectorSnapshot(data['snapshot']),
          vectorRequiredString(data['attempt_id'])).toJson();
    case 'authorize_retry':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.authorizeRetry(
          CorrelationRetryInput.fromJson(data)).toJson();
    case 'resume_run':
      final data = vectorObject(input, 'input');
      final previous = vectorSnapshot(data['previous']);
      final relationValue =
          data.containsKey('relation') ? data['relation'] : 'resume-of';
      return CorrelationProfile.resumeRun(
        previous,
        vectorRequiredString(data['new_run_id']),
        checkpointRef: vectorOptionalRef(data['checkpoint_ref'], 'checkpoint'),
        relation: vectorRequiredString(relationValue),
        hostScopeRef: vectorOptionalRef(data['host_scope_ref'], 'scope'),
      ).toJson();
    case 'add_causal_link':
      final data = vectorObject(input, 'input');
      final untrusted = vectorFlag(data, 'untrusted');
      final link =
          CorrelationProfile.validateLink(data['link'], untrusted: untrusted);
      return CorrelationProfile.addCausalLink(
              vectorSnapshot(data['snapshot']), link,
              untrusted: untrusted)
          .toJson();
    case 'add_domain_ref':
      final data = vectorObject(input, 'input');
      final untrusted = vectorFlag(data, 'untrusted');
      final ref = CorrelationProfile.validateRef(data['ref'],
          untrusted: untrusted);
      return CorrelationProfile.addDomainRef(
              vectorSnapshot(data['snapshot']), ref,
              untrusted: untrusted)
          .toJson();
    case 'resolve_context':
      final data = vectorObject(input, 'input');
      final explicit = data['explicit'] == null
          ? null
          : vectorSnapshot(data['explicit']);
      final ambient = data['ambient'] == null
          ? null
          : vectorSnapshot(data['ambient']);
      return CorrelationProfile.resolveContext(
        explicitContext: explicit,
        ambientContext: ambient,
        untrustedExplicit: vectorFlag(data, 'untrusted_explicit'),
      ).toJson();
    case 'project':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.project(
        vectorSnapshot(data['snapshot']),
        includeScopeRef: vectorFlag(data, 'include_scope_ref'),
        includeDomainRefs: vectorFlag(data, 'include_domain_refs'),
      );
    default:
      return executePropagationVector(op, input);
  }
}

dynamic executePropagationVector(String op, dynamic input) {
  switch (op) {
    case 'validate_traceparent':
      return CorrelationProfile.parseTraceParent(input).toJson();
    case 'format_traceparent':
      final data = vectorObject(input, 'input');
      final flags = data.containsKey('flags') ? data['flags'] : '01';
      return CorrelationProfile.formatTraceParent(
          data['trace_id'], data['span_id'], flags);
    case 'validate_tracestate':
      return CorrelationProfile.parseTraceState(input)
          .map((item) => item.toJson())
          .toList();
    case 'encode_observation':
      final data = vectorObject(input, 'input');
      final flags = data.containsKey('flags') ? data['flags'] : '01';
      return CorrelationProfile.encodeObservation(
        traceId: data['trace_id'],
        spanId: data['span_id'],
        flags: flags,
        tracestate: data['tracestate'],
        traceparent: data['traceparent'],
      );
    case 'decode_observation':
      return CorrelationProfile.decodeObservation(input).toJson();
    case 'decode_envelope':
      return CorrelationProfile.decodeEnvelope(input).toJson();
    case 'encode_envelope':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.encodeEnvelope(
          vectorSnapshot(data['snapshot'])).toJson();
    case 'encode_worker':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.encodeWorker(vectorSnapshot(data['snapshot']));
    case 'decode_worker':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.decodeWorker(data['payload']).toJson();
    case 'encode_mcp_meta':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.encodeMcpMeta(
          vectorSnapshot(data['snapshot']));
    case 'decode_mcp_meta':
      return CorrelationProfile.decodeMcpMeta(input).toJson();
    case 'adopt_worker_context':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.adoptWorkerContext(
        data['payload'],
        vectorRequiredString(data['local_run_id']),
        sessionId: vectorOptionalString(data['session_id']),
        hostScopeRef: vectorOptionalRef(data['host_scope_ref'], 'scope'),
      ).toJson();
    case 'adopt_mcp_context':
      final data = vectorObject(input, 'input');
      return CorrelationProfile.adoptMcpContext(
        data['meta'],
        vectorRequiredString(data['local_run_id']),
        sessionId: vectorOptionalString(data['session_id']),
        hostScopeRef: vectorOptionalRef(data['host_scope_ref'], 'scope'),
      ).toJson();
    default:
      return executeMappingVector(op, input);
  }
}

dynamic executeMappingVector(String op, dynamic input) {
  final data = vectorObject(input, 'input');
  switch (op) {
    case 'map_ref':
      final product = data['product'];
      final kind = data['kind'];
      if (product is! String) {
        throw PraxoError(
            CorrelationProfile.errorCodeInvalid, 'unknown product');
      }
      if (kind is! String) {
        throw PraxoError(
            CorrelationProfile.errorCodeInvalid, 'unknown mapping kind');
      }
      return CorrelationProfile.mapRef(product, kind, data['record'],
          trusted: vectorFlag(data, 'trusted')).toJson();
    case 'map_nomivela_evidence':
      return CorrelationProfile.mapNomivelaEvidence(data['record']).toJson();
    case 'map_eidovela_context':
      return CorrelationProfile.mapEidovelaContext(
          data['record'], data['profile']);
    case 'map_symbivela_record':
      return CorrelationProfile.mapSymbivelaRecord(data['record']).toJson();
    case 'map_rheovela_record':
      return CorrelationProfile.mapRheovelaRecord(data['record']);
    case 'map_aegivela_record':
      return CorrelationProfile.mapAegivelaRecord(data['record']);
    case 'map_harmovela_envelope':
      return CorrelationProfile.mapHarmovelaEnvelope(data['record']);
    case 'map_ontovela_assertion':
      return CorrelationProfile.mapOntovelaAssertion(data['record']);
    case 'map_ontovela_effect':
      return CorrelationProfile.mapOntovelaEffect(data['record']);
    case 'map_kelivela_record':
      return CorrelationProfile.mapKelivelaRecord(data['record']);
    default:
      throw StateError('unknown vector op: $op');
  }
}

dynamic executeVector(String op, dynamic input) {
  const propagation = {
    'validate_traceparent', 'format_traceparent', 'validate_tracestate',
    'encode_observation', 'decode_observation', 'encode_envelope',
    'decode_envelope', 'encode_worker', 'decode_worker', 'encode_mcp_meta',
    'decode_mcp_meta', 'adopt_worker_context', 'adopt_mcp_context',
  };
  const mapping = {
    'map_ref', 'map_nomivela_evidence', 'map_eidovela_context',
    'map_symbivela_record', 'map_rheovela_record', 'map_aegivela_record',
    'map_harmovela_envelope', 'map_ontovela_assertion',
    'map_ontovela_effect', 'map_kelivela_record',
  };
  if (mapping.contains(op)) return executeMappingVector(op, input);
  if (propagation.contains(op)) return executePropagationVector(op, input);
  return executeCorrelationVector(op, input);
}

dynamic executeVectorCase(Map<String, dynamic> item) {
  final op = vectorRequiredString(item['op']);
  try {
    final result = executeVector(op, item['input']);
    return <String, dynamic>{'ok': true, 'result': result};
  } on PraxoError catch (error) {
    return <String, dynamic>{'ok': false, 'code': error.code};
  }
}

int runCorrelationVectorFixtures() {
  var total = 0;
  for (final name in const [
    'correlation.json', 'propagation.json', 'mapping.json',
  ]) {
    final fixture = correlationFixture(name);
    correlationCheck(fixture['specVersion'] == '0.5.0',
        '$name: specVersion mismatch');
    final cases = fixture['cases'];
    if (cases is! List || cases.isEmpty) {
      throw StateError('$name: empty cases');
    }
    for (final raw in cases) {
      final item = vectorObject(raw, 'case');
      final caseId = vectorRequiredString(item['id']);
      final actual = executeVectorCase(item);
      correlationCheck(
        CorrelationProfile.canonicalJson(actual) ==
            CorrelationProfile.canonicalJson(item['expect']),
        '$name: $caseId expected ${item['expect']} got $actual',
      );
      total += 1;
    }
  }
  return total;
}
