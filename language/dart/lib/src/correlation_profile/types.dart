part of '../correlation_profile.dart';

class CorrelationRef {
  final String source;
  final String type;
  final String id;
  final String? version;
  final bool verified;

  const CorrelationRef({
    required this.source,
    required this.type,
    required this.id,
    this.version,
    this.verified = false,
  });

  Map<String, dynamic> toJson({bool includeVerified = true}) {
    final result = <String, dynamic>{
      'source': source,
      'type': type,
      'id': id,
    };
    if (version != null) result['version'] = version;
    if (includeVerified) result['verified'] = verified;
    return result;
  }
}

class CorrelationCausalLink {
  final String type;
  final CorrelationRef target;

  const CorrelationCausalLink({required this.type, required this.target});

  Map<String, dynamic> toJson({bool includeVerified = true}) => {
        'type': type,
        'target': target.toJson(includeVerified: includeVerified),
      };
}

class CorrelationSnapshot {
  String? runId;
  String? rootRunId;
  String? parentRunId;
  String? actionId;
  String? attemptId;
  String? sessionId;
  CorrelationRef? scopeRef;
  CorrelationRef? correlationRef;
  CorrelationRef? sessionRef;
  CorrelationRef? processRef;
  CorrelationRef? checkpointRef;
  List<CorrelationRef> domainRefs;
  List<CorrelationCausalLink> causalLinks;

  CorrelationSnapshot({
    this.runId,
    this.rootRunId,
    this.parentRunId,
    this.actionId,
    this.attemptId,
    this.sessionId,
    this.scopeRef,
    this.correlationRef,
    this.sessionRef,
    this.processRef,
    this.checkpointRef,
    List<CorrelationRef>? domainRefs,
    List<CorrelationCausalLink>? causalLinks,
  })  : domainRefs = domainRefs ?? <CorrelationRef>[],
        causalLinks = causalLinks ?? <CorrelationCausalLink>[];

  factory CorrelationSnapshot.fromJson(dynamic value,
      {bool untrusted = false}) {
    return CorrelationProfile.snapshotFromValidated(
        CorrelationProfile.validateJson(value, untrusted: untrusted));
  }

  CorrelationSnapshot clone() => CorrelationSnapshot(
        runId: runId,
        rootRunId: rootRunId,
        parentRunId: parentRunId,
        actionId: actionId,
        attemptId: attemptId,
        sessionId: sessionId,
        scopeRef: scopeRef,
        correlationRef: correlationRef,
        sessionRef: sessionRef,
        processRef: processRef,
        checkpointRef: checkpointRef,
        domainRefs: List<CorrelationRef>.of(domainRefs),
        causalLinks: List<CorrelationCausalLink>.of(causalLinks),
      );

  Map<String, dynamic> toJson() {
    final result = <String, dynamic>{};
    if (runId != null) result['runId'] = runId;
    if (rootRunId != null) result['rootRunId'] = rootRunId;
    if (parentRunId != null) result['parentRunId'] = parentRunId;
    if (actionId != null) result['actionId'] = actionId;
    if (attemptId != null) result['attemptId'] = attemptId;
    if (sessionId != null) result['sessionId'] = sessionId;
    if (scopeRef != null) result['scopeRef'] = scopeRef!.toJson();
    if (correlationRef != null) result['correlationRef'] = correlationRef!.toJson();
    if (sessionRef != null) result['sessionRef'] = sessionRef!.toJson();
    if (processRef != null) result['processRef'] = processRef!.toJson();
    if (checkpointRef != null) result['checkpointRef'] = checkpointRef!.toJson();
    if (domainRefs.isNotEmpty) {
      result['domainRefs'] = domainRefs.map((item) => item.toJson()).toList();
    }
    if (causalLinks.isNotEmpty) {
      result['causalLinks'] =
          causalLinks.map((item) => item.toJson()).toList();
    }
    return result;
  }
}

class CorrelationHostContext {
  final CorrelationRef? scopeRef;
  final CorrelationRef? correlationRef;
  final CorrelationRef? sessionRef;
  final CorrelationRef? processRef;

  const CorrelationHostContext({
    this.scopeRef,
    this.correlationRef,
    this.sessionRef,
    this.processRef,
  });

  factory CorrelationHostContext.fromJson(dynamic value) {
    if (value == null) return const CorrelationHostContext();
    final object = _asObject(value);
    if (object == null) {
      throw CorrelationProfile.invalid('host context must be an object');
    }
    const allowed = {'scopeRef', 'correlationRef', 'sessionRef', 'processRef'};
    for (final key in object.keys) {
      if (!allowed.contains(key)) {
        throw CorrelationProfile.invalid(
            'host context contains non-host keys');
      }
    }
    CorrelationRef? field(String key, String type) {
      if (!object.containsKey(key)) return null;
      return CorrelationProfile.validateRef(object[key],
          allowedTypes: [type], untrusted: false);
    }

    return CorrelationHostContext(
      scopeRef: field('scopeRef', 'scope'),
      correlationRef: field('correlationRef', 'correlation'),
      sessionRef: field('sessionRef', 'session'),
      processRef: field('processRef', 'process'),
    );
  }
}

class CorrelationRetryInput {
  final String effectCertainty;
  final bool idempotent;
  final bool hasIdempotencyKey;
  final bool reconciled;
  final bool effectConfirmedAbsent;

  const CorrelationRetryInput({
    required this.effectCertainty,
    this.idempotent = false,
    this.hasIdempotencyKey = false,
    this.reconciled = false,
    this.effectConfirmedAbsent = false,
  });

  factory CorrelationRetryInput.fromJson(dynamic value) {
    final object = _asObject(value);
    if (object == null) {
      throw CorrelationProfile.invalid('retry input must be an object');
    }
    final certainty = object['effectCertainty'];
    if (certainty is! String) {
      throw CorrelationProfile.invalid('unknown effectCertainty');
    }
    bool boolean(String key) {
      if (!object.containsKey(key)) return false;
      final raw = object[key];
      if (raw is! bool) {
        throw CorrelationProfile.invalid('$key must be boolean');
      }
      return raw;
    }

    return CorrelationRetryInput(
      effectCertainty: certainty,
      idempotent: boolean('idempotent'),
      hasIdempotencyKey: boolean('hasIdempotencyKey'),
      reconciled: boolean('reconciled'),
      effectConfirmedAbsent: boolean('effectConfirmedAbsent'),
    );
  }
}

class CorrelationRetryDecision {
  final bool allowRetry;
  final String reason;

  const CorrelationRetryDecision({required this.allowRetry, required this.reason});

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'allowRetry': allowRetry, 'reason': reason};
}

class CorrelationEnvelope {
  final String kind;
  final String version;
  final String runId;
  final String rootRunId;
  final String? sessionId;
  final CorrelationRef? correlationRef;
  final CorrelationRef? sessionRef;
  final CorrelationRef? processRef;
  final CorrelationRef? checkpointRef;
  final List<CorrelationRef> domainRefs;
  final List<CorrelationCausalLink> causalLinks;

  const CorrelationEnvelope({
    required this.kind,
    required this.version,
    required this.runId,
    required this.rootRunId,
    this.sessionId,
    this.correlationRef,
    this.sessionRef,
    this.processRef,
    this.checkpointRef,
    this.domainRefs = const <CorrelationRef>[],
    this.causalLinks = const <CorrelationCausalLink>[],
  });

  Map<String, dynamic> toJson() {
    final result = <String, dynamic>{
      'kind': kind,
      'version': version,
      'runId': runId,
      'rootRunId': rootRunId,
    };
    if (sessionId != null) result['sessionId'] = sessionId;
    if (correlationRef != null) {
      result['correlationRef'] = correlationRef!.toJson(includeVerified: false);
    }
    if (sessionRef != null) {
      result['sessionRef'] = sessionRef!.toJson(includeVerified: false);
    }
    if (processRef != null) {
      result['processRef'] = processRef!.toJson(includeVerified: false);
    }
    if (checkpointRef != null) {
      result['checkpointRef'] = checkpointRef!.toJson(includeVerified: false);
    }
    if (domainRefs.isNotEmpty) {
      result['domainRefs'] = domainRefs
          .map((item) => item.toJson(includeVerified: false))
          .toList();
    }
    if (causalLinks.isNotEmpty) {
      result['causalLinks'] = causalLinks
          .map((item) => item.toJson(includeVerified: false))
          .toList();
    }
    return result;
  }
}

class CorrelationTraceParent {
  final String version;
  final String traceId;
  final String spanId;
  final String flags;
  final bool sampled;

  const CorrelationTraceParent({
    required this.version,
    required this.traceId,
    required this.spanId,
    required this.flags,
    required this.sampled,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': version,
        'traceId': traceId,
        'spanId': spanId,
        'flags': flags,
        'sampled': sampled,
      };
}

class CorrelationTraceStateMember {
  final String key;
  final String value;

  const CorrelationTraceStateMember({required this.key, required this.value});

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'key': key, 'value': value};
}

class CorrelationObservation {
  final String traceId;
  final String spanId;
  final String flags;
  final bool sampled;
  final String? tracestate;

  const CorrelationObservation({
    required this.traceId,
    required this.spanId,
    required this.flags,
    required this.sampled,
    this.tracestate,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'traceId': traceId,
        'spanId': spanId,
        'flags': flags,
        'sampled': sampled,
        'tracestate': tracestate,
      };
}
