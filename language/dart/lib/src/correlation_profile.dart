// ignore_for_file: public_member_api_docs

import 'dart:convert';

import 'errors.dart';

part 'correlation_profile/types.dart';
part 'correlation_profile/validation.dart';
part 'correlation_profile/transitions.dart';
part 'correlation_profile/propagation.dart';
part 'correlation_profile/mapping.dart';

class CorrelationProfile {
  static const String specVersion = '0.5.0';
  static const String profileName = 'execution-correlation';
  static const String propagationVersion = '0.5.0';
  static const String propagationKind = 'praxo/correlation';
  static const String mcpMetaKey = 'praxo.correlation/0.5.0';
  static const String errorCodeInvalid = 'AGENT_CORRELATION_INVALID';
  static const String errorCodeConflict = 'AGENT_CORRELATION_CONFLICT';
  static const int maxSnapshotBytes = 4096;
  static const int maxEnvelopeBytes = 4096;
  static const int maxDomainRefs = 32;
  static const int maxCausalLinks = 16;
  static const int maxPropagationCausalLinks = 8;
  static const int maxWorkerEnvelopeDomainRefs = 8;
  static const int maxRefIdLength = 256;
  static const int maxRefVersionLength = 64;
  static const int maxIdLength = 128;
  static const int maxTraceStateBytes = 512;
  static const int maxTraceStateMembers = 32;
  static const List<String> refTypes = <String>[
    'scope', 'correlation', 'session', 'process', 'checkpoint', 'run',
    'event', 'namespace', 'registryAgent', 'principal', 'instance',
    'policyEvaluation', 'policyDecision', 'approval', 'grant',
    'humanDecision', 'effect', 'receipt', 'operation', 'twin',
    'assertion', 'snapshot', 'sandbox', 'external',
  ];
  static const Map<String, List<String>> causalEdges = <String, List<String>>{
    'triggered-by': <String>['event', 'operation', 'process'],
    'retry-of': <String>['run', 'operation'],
    'resume-of': <String>['run', 'checkpoint'],
    'compensates': <String>['effect', 'operation'],
    'authorized-by': <String>['policyDecision'],
    'approved-by': <String>['approval'],
    'human-decided-by': <String>['humanDecision'],
    'evaluated-by': <String>['policyEvaluation'],
    'observes': <String>['effect', 'receipt', 'assertion'],
    'links-run': <String>['run'],
  };
  static const List<String> effectCertainties = <String>[
    'not-started', 'proven-no-effect', 'committed', 'unknown',
  ];
  static const List<String> worldStateKinds = <String>[
    'observed', 'reported', 'derived', 'inferred', 'predicted', 'simulated',
  ];
  static const List<String> worldBasisStatuses = <String>[
    'ready', 'stale', 'unknown', 'conflicted',
  ];
  static const List<String> realBasisAllowedKinds = <String>[
    'observed', 'reported', 'derived',
  ];

  static PraxoError invalid(String detail) =>
      PraxoError(errorCodeInvalid, detail);
  static PraxoError conflict(String detail) =>
      PraxoError(errorCodeConflict, detail);

  static dynamic validateJson(dynamic value, {bool untrusted = false}) =>
      _validateJson(value, untrusted: untrusted);

  static CorrelationRef validateRef(dynamic value,
          {List<String>? allowedTypes, bool untrusted = false}) =>
      _validateRef(value, allowedTypes: allowedTypes, untrusted: untrusted);

  static CorrelationCausalLink validateLink(dynamic value,
          {bool untrusted = false}) =>
      _validateLink(value, untrusted: untrusted);

  static CorrelationSnapshot snapshotFromValidated(Map<String, dynamic> value) =>
      _snapshotFromValidated(value);

  static String canonicalJson(dynamic value) => _canonicalJson(value);

  static String validId(dynamic value) => _validId(value);

  static CorrelationSnapshot validateSnapshot(CorrelationSnapshot snapshot,
          {bool untrusted = false}) =>
      _validateSnapshot(snapshot, untrusted: untrusted);

  static CorrelationSnapshot startRun({
    CorrelationSnapshot? parent,
    required String runId,
    String? sessionId,
    CorrelationHostContext host = const CorrelationHostContext(),
  }) =>
      _startRun(parent: parent, runId: runId, sessionId: sessionId, host: host);

  static CorrelationSnapshot startAction(
          CorrelationSnapshot snapshot, String actionId) =>
      _startAction(snapshot, actionId);

  static CorrelationSnapshot startAttempt(
          CorrelationSnapshot snapshot, String attemptId) =>
      _startAttempt(snapshot, attemptId);

  static CorrelationRetryDecision authorizeRetry(CorrelationRetryInput input) =>
      _authorizeRetry(input);

  static CorrelationSnapshot resumeRun(
    CorrelationSnapshot previous,
    String newRunId, {
    CorrelationRef? checkpointRef,
    String relation = 'resume-of',
    CorrelationRef? hostScopeRef,
  }) =>
      _resumeRun(previous, newRunId,
          checkpointRef: checkpointRef,
          relation: relation,
          hostScopeRef: hostScopeRef);

  static CorrelationSnapshot addCausalLink(
          CorrelationSnapshot snapshot, CorrelationCausalLink link,
          {bool untrusted = false}) =>
      _addCausalLink(snapshot, link, untrusted: untrusted);

  static CorrelationSnapshot addDomainRef(CorrelationSnapshot snapshot,
          CorrelationRef ref, {bool untrusted = false}) =>
      _addDomainRef(snapshot, ref, untrusted: untrusted);

  static CorrelationSnapshot resolveContext({
    CorrelationSnapshot? explicitContext,
    CorrelationSnapshot? ambientContext,
    bool untrustedExplicit = false,
  }) =>
      _resolveContext(explicitContext, ambientContext,
          untrustedExplicit: untrustedExplicit);

  static Map<String, dynamic> project(CorrelationSnapshot snapshot,
          {bool includeScopeRef = false, bool includeDomainRefs = false}) =>
      _project(snapshot,
          includeScopeRef: includeScopeRef,
          includeDomainRefs: includeDomainRefs);

  static CorrelationTraceParent parseTraceParent(dynamic value) =>
      _parseTraceParent(value);

  static String formatTraceParent(dynamic traceId, dynamic spanId,
          [dynamic flags = '01']) =>
      _formatTraceParent(traceId, spanId, flags);

  static List<CorrelationTraceStateMember> parseTraceState(dynamic value) =>
      _parseTraceState(value);

  static Map<String, dynamic> encodeObservation({
    dynamic traceId,
    dynamic spanId,
    dynamic flags = '01',
    dynamic tracestate,
    dynamic traceparent,
  }) =>
      _encodeObservation(traceId, spanId, flags, tracestate, traceparent);

  static CorrelationObservation decodeObservation(dynamic headers) =>
      _decodeObservation(headers);

  static CorrelationEnvelope encodeEnvelope(CorrelationSnapshot snapshot) =>
      _encodeEnvelope(snapshot);

  static CorrelationSnapshot decodeEnvelope(dynamic value) =>
      _decodeEnvelope(value);

  static String encodeWorker(CorrelationSnapshot snapshot) =>
      _encodeWorker(snapshot);

  static CorrelationSnapshot decodeWorker(dynamic payload) =>
      _decodeWorker(payload);

  static Map<String, dynamic> encodeMcpMeta(CorrelationSnapshot snapshot) =>
      _encodeMcpMeta(snapshot);

  static CorrelationSnapshot decodeMcpMeta(dynamic meta) =>
      _decodeMcpMeta(meta);

  static CorrelationSnapshot adoptContext(
    CorrelationSnapshot incoming,
    String localRunId, {
    String? sessionId,
    CorrelationRef? hostScopeRef,
  }) =>
      _adoptContext(incoming, localRunId,
          sessionId: sessionId, hostScopeRef: hostScopeRef);

  static CorrelationSnapshot adoptWorkerContext(
    dynamic payload,
    String localRunId, {
    String? sessionId,
    CorrelationRef? hostScopeRef,
  }) =>
      _adoptWorkerContext(payload, localRunId,
          sessionId: sessionId, hostScopeRef: hostScopeRef);

  static CorrelationSnapshot adoptMcpContext(
    dynamic meta,
    String localRunId, {
    String? sessionId,
    CorrelationRef? hostScopeRef,
  }) =>
      _adoptMcpContext(meta, localRunId,
          sessionId: sessionId, hostScopeRef: hostScopeRef);

  static CorrelationRef mapRef(String product, String kind, dynamic record,
          {bool trusted = false}) =>
      _mapRef(product, kind, record, trusted: trusted);

  static CorrelationRef mapNomivelaEvidence(dynamic record) =>
      _mapNomivelaEvidence(record);

  static Map<String, dynamic> mapEidovelaContext(dynamic record, dynamic profile) =>
      _mapEidovelaContext(record, profile);

  static CorrelationRef mapSymbivelaRecord(dynamic record) =>
      _mapSymbivelaRecord(record);

  static Map<String, dynamic> mapRheovelaRecord(dynamic record) =>
      _mapRheovelaRecord(record);

  static Map<String, dynamic> mapAegivelaRecord(dynamic record) =>
      _mapAegivelaRecord(record);

  static Map<String, dynamic> mapHarmovelaEnvelope(dynamic record) =>
      _mapHarmovelaEnvelope(record);

  static Map<String, dynamic> mapOntovelaAssertion(dynamic record) =>
      _mapOntovelaAssertion(record);

  static Map<String, dynamic> mapOntovelaEffect(dynamic record) =>
      _mapOntovelaEffect(record);

  static Map<String, dynamic> mapKelivelaRecord(dynamic record) =>
      _mapKelivelaRecord(record);
}
