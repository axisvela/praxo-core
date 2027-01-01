part of '../correlation_profile.dart';

CorrelationSnapshot _validateSnapshot(CorrelationSnapshot snapshot,
        {bool untrusted = false}) =>
    _snapshotFromValidated(
        _validateJson(snapshot.toJson(), untrusted: untrusted));

CorrelationRef? _hostRef(CorrelationRef? ref, String type) {
  if (ref == null) return null;
  return _validateRef(ref.toJson(), allowedTypes: [type], untrusted: false);
}

CorrelationSnapshot _startRun({
  CorrelationSnapshot? parent,
  required String runId,
  String? sessionId,
  CorrelationHostContext host = const CorrelationHostContext(),
}) {
  final validatedRunId = _validId(runId);
  final scopeRef = _hostRef(host.scopeRef, 'scope');
  final correlationRef = _hostRef(host.correlationRef, 'correlation');
  final sessionRef = _hostRef(host.sessionRef, 'session');
  final processRef = _hostRef(host.processRef, 'process');
  var result = CorrelationSnapshot(
      runId: validatedRunId, rootRunId: validatedRunId);
  if (sessionId != null) result.sessionId = sessionId;
  if (parent != null) {
    final validatedParent = _validateSnapshot(parent);
    final parentRunId = validatedParent.runId;
    if (parentRunId == null) {
      throw CorrelationProfile.invalid('parent run has no runId');
    }
    if (parentRunId == validatedRunId) {
      throw CorrelationProfile.invalid(
          'spawn runId must differ from parent runId');
    }
    final root = (validatedParent.rootRunId != null &&
            validatedParent.rootRunId!.isNotEmpty)
        ? validatedParent.rootRunId!
        : parentRunId;
    result = CorrelationSnapshot(
      runId: validatedRunId,
      rootRunId: root,
      parentRunId: parentRunId,
      sessionId: sessionId ?? validatedParent.sessionId,
      scopeRef: validatedParent.scopeRef,
      correlationRef: validatedParent.correlationRef,
      sessionRef: validatedParent.sessionRef,
      processRef: validatedParent.processRef,
    );
  }
  if (scopeRef != null) result.scopeRef = scopeRef;
  if (correlationRef != null) result.correlationRef = correlationRef;
  if (sessionRef != null) result.sessionRef = sessionRef;
  if (processRef != null) result.processRef = processRef;
  return _validateSnapshot(result);
}

CorrelationSnapshot _startAction(
    CorrelationSnapshot snapshot, String actionId) {
  final result = _validateSnapshot(snapshot);
  result.actionId = _validId(actionId);
  result.attemptId = null;
  return _validateSnapshot(result);
}

CorrelationSnapshot _startAttempt(
    CorrelationSnapshot snapshot, String attemptId) {
  final result = _validateSnapshot(snapshot);
  final actionId = result.actionId;
  if (actionId == null || actionId.isEmpty) {
    throw CorrelationProfile.invalid('attempt requires actionId');
  }
  final validatedAttempt = _validId(attemptId);
  if (validatedAttempt == result.attemptId) {
    throw CorrelationProfile.invalid(
        'attemptId must be fresh per dispatch');
  }
  result.attemptId = validatedAttempt;
  return _validateSnapshot(result);
}

CorrelationRetryDecision _authorizeRetry(CorrelationRetryInput input) {
  if (!CorrelationProfile.effectCertainties.contains(input.effectCertainty)) {
    throw CorrelationProfile.invalid('unknown effectCertainty');
  }
  if (input.effectCertainty == 'committed') {
    return const CorrelationRetryDecision(
        allowRetry: false, reason: 'committed-effect');
  }
  if (input.effectCertainty == 'not-started' ||
      input.effectCertainty == 'proven-no-effect') {
    return const CorrelationRetryDecision(
        allowRetry: true, reason: 'no-effect-evidence');
  }
  if (input.reconciled && input.effectConfirmedAbsent) {
    return const CorrelationRetryDecision(
        allowRetry: true, reason: 'reconciled-absent');
  }
  if (input.idempotent && input.hasIdempotencyKey) {
    return const CorrelationRetryDecision(
        allowRetry: true, reason: 'idempotency-key');
  }
  return const CorrelationRetryDecision(
      allowRetry: false, reason: 'unknown-effect-no-idempotency');
}

CorrelationSnapshot _resumeRun(
  CorrelationSnapshot previous,
  String newRunId, {
  CorrelationRef? checkpointRef,
  String relation = 'resume-of',
  CorrelationRef? hostScopeRef,
}) {
  final prior = _validateSnapshot(previous);
  final priorRunId = prior.runId;
  if (priorRunId == null) {
    throw CorrelationProfile.invalid('previous run has no runId');
  }
  final validatedRunId = _validId(newRunId);
  if (validatedRunId == priorRunId) {
    throw CorrelationProfile.invalid('resume must mint a new runId');
  }
  if (relation != 'resume-of' && relation != 'retry-of') {
    throw CorrelationProfile.invalid(
        'resume relation must be resume-of or retry-of');
  }
  final links = <CorrelationCausalLink>[
    CorrelationCausalLink(
      type: relation,
      target: CorrelationRef(
        source: 'praxo-core',
        type: 'run',
        id: priorRunId,
        verified: true,
      ),
    ),
  ];
  final result = CorrelationSnapshot(
    runId: validatedRunId,
    rootRunId: validatedRunId,
    sessionId: prior.sessionId,
    correlationRef: prior.correlationRef,
    processRef: prior.processRef,
    causalLinks: links,
  );
  if (checkpointRef != null) {
    final cref = _validateRef(checkpointRef.toJson(),
        allowedTypes: ['checkpoint'], untrusted: false);
    result.checkpointRef = cref;
    result.causalLinks
        .add(CorrelationCausalLink(type: relation, target: cref));
  }
  if (hostScopeRef != null) {
    result.scopeRef = _validateRef(hostScopeRef.toJson(),
        allowedTypes: ['scope'], untrusted: false);
  }
  return _validateSnapshot(result);
}

CorrelationSnapshot _addCausalLink(
    CorrelationSnapshot snapshot, CorrelationCausalLink link,
    {bool untrusted = false}) {
  final result = _validateSnapshot(snapshot);
  final item = _validateLink(link.toJson(), untrusted: untrusted);
  final key = _linkKey(item);
  if (result.causalLinks.any((existing) => _linkKey(existing) == key)) {
    return _validateSnapshot(result);
  }
  if (result.causalLinks.length >= CorrelationProfile.maxCausalLinks) {
    throw CorrelationProfile.invalid('causalLinks limit reached');
  }
  result.causalLinks.add(item);
  return _validateSnapshot(result);
}

CorrelationSnapshot _addDomainRef(
    CorrelationSnapshot snapshot, CorrelationRef ref,
    {bool untrusted = false}) {
  final result = _validateSnapshot(snapshot);
  final item = _validateRef(ref.toJson(), untrusted: untrusted);
  final key = _refKey(item);
  final index =
      result.domainRefs.indexWhere((existing) => _refKey(existing) == key);
  if (index >= 0) {
    final existing = result.domainRefs[index];
    result.domainRefs[index] = CorrelationRef(
      source: existing.source,
      type: existing.type,
      id: existing.id,
      version: existing.version,
      verified: existing.verified && item.verified,
    );
    return _validateSnapshot(result);
  }
  if (result.domainRefs.length >= CorrelationProfile.maxDomainRefs) {
    throw CorrelationProfile.invalid('domainRefs limit reached');
  }
  result.domainRefs.add(item);
  return _validateSnapshot(result);
}

CorrelationSnapshot _resolveContext(
    CorrelationSnapshot? explicitContext, CorrelationSnapshot? ambientContext,
    {bool untrustedExplicit = false}) {
  if (explicitContext == null && ambientContext == null) {
    throw CorrelationProfile.invalid('no context provided');
  }
  final a =
      ambientContext == null ? null : _validateSnapshot(ambientContext);
  final e = explicitContext == null
      ? null
      : _validateSnapshot(explicitContext, untrusted: untrustedExplicit);
  if (e == null) return a!.clone();
  if (a == null) return e.clone();
  final stringFields = <String, List<String?>>{
    'runId': [a.runId, e.runId],
    'rootRunId': [a.rootRunId, e.rootRunId],
    'sessionId': [a.sessionId, e.sessionId],
    'parentRunId': [a.parentRunId, e.parentRunId],
  };
  for (final entry in stringFields.entries) {
    final left = entry.value[0];
    final right = entry.value[1];
    if (left != null &&
        right != null &&
        left.isNotEmpty &&
        right.isNotEmpty &&
        left != right) {
      throw CorrelationProfile.conflict(
          'explicit and ambient disagree on ${entry.key}');
    }
  }
  final refFields = <String, List<CorrelationRef?>>{
    'scopeRef': [a.scopeRef, e.scopeRef],
    'correlationRef': [a.correlationRef, e.correlationRef],
    'sessionRef': [a.sessionRef, e.sessionRef],
    'processRef': [a.processRef, e.processRef],
    'checkpointRef': [a.checkpointRef, e.checkpointRef],
  };
  for (final entry in refFields.entries) {
    final left = entry.value[0];
    final right = entry.value[1];
    if (left != null &&
        right != null &&
        _refKey(left) != _refKey(right)) {
      throw CorrelationProfile.conflict(
          'explicit and ambient disagree on ${entry.key}');
    }
  }
  final merged = a.clone();
  merged.runId = a.runId ?? e.runId;
  merged.rootRunId = a.rootRunId ?? e.rootRunId;
  merged.sessionId = a.sessionId ?? e.sessionId;
  merged.parentRunId = a.parentRunId ?? e.parentRunId;
  if (e.actionId != null) merged.actionId = e.actionId;
  if (e.attemptId != null) merged.attemptId = e.attemptId;
  CorrelationRef? mergePair(CorrelationRef? left, CorrelationRef? right) {
    if (left != null && right != null) {
      return CorrelationRef(
        source: right.source,
        type: right.type,
        id: right.id,
        version: right.version,
        verified: left.verified && right.verified,
      );
    }
    return right ?? left;
  }

  merged.scopeRef = mergePair(a.scopeRef, e.scopeRef);
  merged.correlationRef = mergePair(a.correlationRef, e.correlationRef);
  merged.sessionRef = mergePair(a.sessionRef, e.sessionRef);
  merged.processRef = mergePair(a.processRef, e.processRef);
  merged.checkpointRef = mergePair(a.checkpointRef, e.checkpointRef);
  final domainOrder = <_RefKey>[];
  final domainMap = <_RefKey, CorrelationRef>{};
  for (final ref in a.domainRefs) {
    final key = _refKey(ref);
    if (!domainMap.containsKey(key)) domainOrder.add(key);
    domainMap[key] = ref;
  }
  for (final ref in e.domainRefs) {
    final key = _refKey(ref);
    final existing = domainMap[key];
    if (existing != null) {
      domainMap[key] = CorrelationRef(
        source: existing.source,
        type: existing.type,
        id: existing.id,
        version: existing.version,
        verified: existing.verified || ref.verified,
      );
    } else {
      domainOrder.add(key);
      domainMap[key] = ref;
    }
  }
  merged.domainRefs = domainOrder.map((key) => domainMap[key]!).toList();
  final linkOrder = <_LinkKey>[];
  final linkMap = <_LinkKey, CorrelationCausalLink>{};
  for (final link in [...a.causalLinks, ...e.causalLinks]) {
    final key = _linkKey(link);
    if (!linkMap.containsKey(key)) linkOrder.add(key);
    linkMap[key] = link;
  }
  merged.causalLinks = linkOrder.map((key) => linkMap[key]!).toList();
  return _validateSnapshot(merged);
}

Map<String, dynamic> _project(CorrelationSnapshot snapshot,
    {bool includeScopeRef = false, bool includeDomainRefs = false}) {
  final snap = _validateSnapshot(snapshot);
  final result = <String, dynamic>{
    'specVersion': CorrelationProfile.specVersion,
  };
  if (snap.runId != null) result['runId'] = snap.runId;
  if (snap.rootRunId != null) result['rootRunId'] = snap.rootRunId;
  if (snap.parentRunId != null) result['parentRunId'] = snap.parentRunId;
  if (snap.actionId != null) result['actionId'] = snap.actionId;
  if (snap.attemptId != null) result['attemptId'] = snap.attemptId;
  if (snap.sessionId != null) result['sessionId'] = snap.sessionId;
  if (snap.correlationRef != null) {
    result['correlationRef'] = snap.correlationRef!.toJson(includeVerified: false);
  }
  if (snap.sessionRef != null) {
    result['sessionRef'] = snap.sessionRef!.toJson(includeVerified: false);
  }
  if (snap.processRef != null) {
    result['processRef'] = snap.processRef!.toJson(includeVerified: false);
  }
  if (snap.checkpointRef != null) {
    result['checkpointRef'] = snap.checkpointRef!.toJson(includeVerified: false);
  }
  if (includeScopeRef && snap.scopeRef != null) {
    result['scopeRef'] = snap.scopeRef!.toJson(includeVerified: false);
  }
  if (includeDomainRefs && snap.domainRefs.isNotEmpty) {
    result['domainRefs'] = snap.domainRefs
        .map((ref) => ref.toJson(includeVerified: false))
        .toList();
  }
  if (snap.causalLinks.isNotEmpty) {
    result['causalLinks'] = snap.causalLinks
        .map((link) => link.toJson(includeVerified: false))
        .toList();
  }
  return result;
}
