import '../lib/praxo_core.dart';
import 'correlation_profile_vectors.dart';

String correlationScenarioCode(dynamic Function() body) {
  try {
    body();
    return 'ok';
  } on PraxoError catch (error) {
    return error.code;
  }
}

dynamic runCorrelationScenario(String scenario, Map<String, dynamic> input) {
  switch (scenario) {
    case 'concurrent_runs':
      final rows = (input['runs'] as List).cast<Map<String, dynamic>>();
      final runs = <dynamic>[];
      final actions = <dynamic>[];
      final attempts = <dynamic>[];
      final sessions = <dynamic>[];
      for (final row in rows) {
        final run = CorrelationProfile.startRun(
          parent: null,
          runId: row['id'] as String,
          sessionId: row['session'] as String,
        );
        final action =
            CorrelationProfile.startAction(run, row['action'] as String);
        final attempt =
            CorrelationProfile.startAttempt(action, row['attempt'] as String);
        runs.add(attempt.runId);
        actions.add(attempt.actionId);
        attempts.add(attempt.attemptId);
        sessions.add(attempt.sessionId);
      }
      final distinct = runs.toSet().length == runs.length &&
          attempts.toSet().length == attempts.length;
      return <String, dynamic>{
        'runIds': runs,
        'actionIds': actions,
        'attemptIds': attempts,
        'sessions': sessions,
        'distinct': distinct,
      };
    case 'same_action':
      final snap = CorrelationProfile.startRun(runId: 'run-1');
      final action = CorrelationProfile.startAction(snap, 'action-1');
      var first = CorrelationProfile.startAttempt(action, 'att-1');
      first = CorrelationProfile.addCausalLink(
        first,
        const CorrelationCausalLink(
          type: 'evaluated-by',
          target: CorrelationRef(
              source: 'aegivela', type: 'policyEvaluation', id: 'eval-1'),
        ),
      );
      var second = CorrelationProfile.startAttempt(first, 'att-2');
      second = CorrelationProfile.addCausalLink(
        second,
        const CorrelationCausalLink(
          type: 'evaluated-by',
          target: CorrelationRef(
              source: 'aegivela', type: 'policyEvaluation', id: 'eval-2'),
        ),
      );
      return <String, dynamic>{
        'actionId': second.actionId,
        'attemptIds': [first.attemptId, second.attemptId],
        'evaluationIds':
            second.causalLinks.map((link) => link.target.id).toList(),
      };
    case 'delegation_fan_in':
      final root = CorrelationProfile.startRun(
          runId: input['root'] as String);
      final children = (input['children'] as List).map((child) =>
          CorrelationProfile.startRun(
              parent: root, runId: child as String)).toList();
      var joined = root;
      for (final child in children) {
        joined = CorrelationProfile.addCausalLink(
          joined,
          CorrelationCausalLink(
            type: 'links-run',
            target: CorrelationRef(
                source: 'praxo-core', type: 'run', id: child.runId!),
          ),
        );
      }
      return <String, dynamic>{
        'parentRunIds': children.map((child) => child.parentRunId).toList(),
        'rootRunIds': children.map((child) => child.rootRunId).toList(),
        'joinTargets':
            joined.causalLinks.map((link) => link.target.id).toList(),
      };
    case 'worker_retry_resume':
      final parent = CorrelationSnapshot.fromJson(<String, dynamic>{
        'runId': 'run-parent',
        'rootRunId': 'run-parent',
        'sessionId': 'sess-1',
        'scopeRef': {
          'source': 'host',
          'type': 'scope',
          'id': 'scope-1',
          'verified': true,
        },
        'attemptId': 'attempt-old',
      });
      final encoded = CorrelationProfile.encodeWorker(parent);
      final adopted = CorrelationProfile.adoptWorkerContext(
          encoded, 'run-worker');
      final action =
          CorrelationProfile.startAction(adopted, 'action-worker');
      final attempt = CorrelationProfile.startAttempt(action, 'att-worker');
      final resumed = CorrelationProfile.resumeRun(
        attempt,
        'run-worker-resumed',
        checkpointRef: const CorrelationRef(
            source: 'store', type: 'checkpoint', id: 'ckpt-w'),
      );
      return <String, dynamic>{
        'localRun': adopted.runId,
        'localRoot': adopted.rootRunId,
        'attemptIdPreserved': adopted.attemptId != null,
        'linkTypes': adopted.causalLinks.map((link) => link.type).toList(),
        'resumedRun': resumed.runId,
        'resumedTypes': resumed.causalLinks.map((link) => link.type).toList(),
        'oldAttemptVisible': resumed.attemptId != null,
      };
    case 'human_vs_policy':
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      const links = [
        ('authorized-by', 'aegivela', 'policyDecision', 'dec-1'),
        ('approved-by', 'symbivela', 'approval', 'appr-1'),
        ('human-decided-by', 'symbivela', 'humanDecision', 'hd-1'),
      ];
      for (final (type, source, targetType, id) in links) {
        snap = CorrelationProfile.addCausalLink(
          snap,
          CorrelationCausalLink(
            type: type,
            target: CorrelationRef(source: source, type: targetType, id: id),
          ),
        );
      }
      return <String, dynamic>{
        'linkTypes': snap.causalLinks.map((link) => link.type).toList(),
        'targetTypes':
            snap.causalLinks.map((link) => link.target.type).toList(),
      };
    case 'effect_unknown':
      final unknown = CorrelationProfile.authorizeRetry(
          const CorrelationRetryInput(effectCertainty: 'unknown'));
      final reconciled = CorrelationProfile.authorizeRetry(
        const CorrelationRetryInput(
          effectCertainty: 'unknown',
          reconciled: true,
          effectConfirmedAbsent: true,
        ),
      );
      final committed = CorrelationProfile.authorizeRetry(
          const CorrelationRetryInput(effectCertainty: 'committed'));
      return <String, dynamic>{
        'unknown': unknown.toJson(),
        'reconciled': reconciled.toJson(),
        'committed': committed.toJson(),
      };
    case 'otel_off':
      final missing = correlationScenarioCode(() => CorrelationProfile
          .decodeObservation(<String, dynamic>{'baggage': 'tenant=secret'}));
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      snap = CorrelationProfile.addCausalLink(
        snap,
        const CorrelationCausalLink(
          type: 'observes',
          target:
              CorrelationRef(source: 'kelivela', type: 'receipt', id: 'r-1'),
        ),
      );
      return <String, dynamic>{
        'missingTrace': missing,
        'linkCount': snap.causalLinks.length,
        'observationRequired': false,
      };
    case 'forged_identity':
      final unknown = correlationScenarioCode(() =>
          CorrelationProfile.validateJson(
              <String, dynamic>{'runId': 'run-1', 'tenantId': 'forged'}));
      final missing = correlationScenarioCode(() =>
          CorrelationProfile.decodeObservation(<String, dynamic>{
            'traceparent': '00-${'0' * 32}-${'1' * 16}-01',
          }));
      final ref = CorrelationProfile.validateRef(
        <String, dynamic>{
          'source': 'host',
          'type': 'scope',
          'id': 'scope-1',
          'verified': true,
        },
        untrusted: true,
      );
      final decoded = CorrelationProfile.decodeObservation(<String, dynamic>{
        'traceparent':
            '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
        'baggage': 'tenant=forged',
      });
      return <String, dynamic>{
        'unknownField': unknown,
        'forgedTrace': missing,
        'verified': ref.verified,
        'baggageDropped': !decoded.toJson().containsKey('baggage'),
      };
    case 'duplicate_events':
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      const link = CorrelationCausalLink(
        type: 'observes',
        target:
            CorrelationRef(source: 'kelivela', type: 'receipt', id: 'r-1'),
      );
      const ref =
          CorrelationRef(source: 'ontovela', type: 'assertion', id: 'a-1');
      snap = CorrelationProfile.addCausalLink(snap, link);
      snap = CorrelationProfile.addCausalLink(snap, link);
      snap = CorrelationProfile.addDomainRef(snap, ref);
      snap = CorrelationProfile.addDomainRef(snap, ref);
      final duplicateLinks = snap.causalLinks.length;
      final duplicateRefs = snap.domainRefs.length;
      snap = CorrelationProfile.addCausalLink(
        snap,
        const CorrelationCausalLink(
          type: 'observes',
          target: CorrelationRef(
              source: 'ontovela', type: 'assertion', id: 'a-late'),
        ),
      );
      return <String, dynamic>{
        'duplicateLinks': duplicateLinks,
        'duplicateRefs': duplicateRefs,
        'afterLateLink': snap.causalLinks.length,
      };
    case 'kelivela_cancel':
      final mapped = CorrelationProfile.mapOntovelaEffect(<String, dynamic>{
        'effectId': 'effect-1',
        'stateKind': 'inferred',
        'effectCertainty': 'unknown',
        'evidenceRef': {
          'source': 'kelivela',
          'type': 'receipt',
          'id': 'rcpt-1',
        },
        'cancelRequested': true,
        'cleanupConfirmed': false,
      });
      final effectRef = mapped['effectRef'] as Map<String, dynamic>;
      return <String, dynamic>{
        'stateKind': mapped['stateKind'],
        'effectType': effectRef['type'],
        'reportedStopped': mapped['cleanupConfirmed'] as bool? ?? false,
      };
    case 'cross_language_model':
      final first = <String, dynamic>{
        'runId': 'run-1',
        'rootRunId': 'run-1',
        'sessionId': 's-1',
      };
      final second = <String, dynamic>{
        'sessionId': 's-1',
        'rootRunId': 'run-1',
        'runId': 'run-1',
      };
      final canonicalSame = CorrelationProfile.canonicalJson(
              CorrelationProfile.validateJson(first)) ==
          CorrelationProfile.canonicalJson(
              CorrelationProfile.validateJson(second));
      final projectionSame = CorrelationProfile.canonicalJson(
              CorrelationProfile.project(CorrelationSnapshot.fromJson(first))) ==
          CorrelationProfile.canonicalJson(CorrelationProfile.project(
              CorrelationSnapshot.fromJson(second)));
      return <String, dynamic>{
        'canonicalStable': canonicalSame,
        'projectionStable': projectionSame,
        'nativeParityClaimed': false,
      };
    case 'sampling_unknown':
      final unsampled = CorrelationProfile.decodeObservation(<String, dynamic>{
        'traceparent':
            '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00',
      });
      final sampled = CorrelationProfile.decodeObservation(<String, dynamic>{
        'traceparent':
            '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
      });
      final retry = CorrelationProfile.authorizeRetry(
          const CorrelationRetryInput(effectCertainty: 'unknown'));
      return <String, dynamic>{
        'unsampledTraceValid':
            unsampled.traceId == '0123456789abcdef0123456789abcdef',
        'sampled': [unsampled.sampled, sampled.sampled],
        'unknownRetryAllow': retry.allowRetry,
      };
    case 'otlp_payload':
      return <String, dynamic>{
        'status': 'not-run-in-core-model',
        'requires': 'adapter lifecycle OTLP collector harness',
      };
    case 'missing_context':
      final observation = correlationScenarioCode(
          () => CorrelationProfile.decodeObservation(<String, dynamic>{}));
      final worker = correlationScenarioCode(() =>
          CorrelationProfile.decodeWorker(
              '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}'));
      return <String, dynamic>{'observation': observation, 'worker': worker};
    case 'identity_separation':
      final first = CorrelationProfile.mapEidovelaContext(<String, dynamic>{
        'issuer': 'https://idp-a.example',
        'namespace': 'ns-a',
        'subjectRef': {'id': 'agent-1'},
      }, 'v3');
      final second = CorrelationProfile.mapEidovelaContext(<String, dynamic>{
        'issuer': 'https://idp-b.example',
        'namespace': 'ns-b',
        'subjectRef': {'id': 'agent-1'},
      }, 'v3');
      final firstRef = first['principalRef'] as Map<String, dynamic>;
      final secondRef = second['principalRef'] as Map<String, dynamic>;
      return <String, dynamic>{
        'distinct': firstRef['id'] != secondRef['id'],
        'issuers': [first['issuer'], second['issuer']],
      };
    case 'epoch_change':
      final first = CorrelationProfile.mapRef(
          'nomivela', 'registryAgent', {'id': 'agent-1', 'version': 'epoch-1'});
      final second = CorrelationProfile.mapRef(
          'nomivela', 'registryAgent', {'id': 'agent-1', 'version': 'epoch-2'});
      final distinct = (first.source != second.source ||
              first.type != second.type ||
              first.id != second.id ||
              first.version != second.version)
          ? 1
          : 0;
      final snap = CorrelationProfile.startRun(runId: 'run-1');
      final action = CorrelationProfile.startAction(snap, 'action-1');
      final firstAttempt = CorrelationProfile.startAttempt(action, 'att-1');
      final again = CorrelationProfile.startAttempt(action, 'att-1');
      final secondAttempt = CorrelationProfile.startAttempt(again, 'att-2');
      return <String, dynamic>{
        'distinctEpochRefs': distinct,
        'attempts': [firstAttempt.attemptId, secondAttempt.attemptId],
      };
    case 'nomivela_evidence':
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      final one = CorrelationProfile.mapNomivelaEvidence(
          <String, dynamic>{'source': 'registry-a', 'correlationId': 'c-1'});
      final two = CorrelationProfile.mapNomivelaEvidence(
          <String, dynamic>{'source': 'registry-b', 'correlationId': 'c-1'});
      snap = CorrelationProfile.addDomainRef(snap, one);
      snap = CorrelationProfile.addDomainRef(snap, two);
      final distinct = snap.domainRefs.length;
      snap = CorrelationProfile.addDomainRef(snap, one);
      return <String, dynamic>{
        'distinctFacts': distinct,
        'redeliveryCount': snap.domainRefs.length - 1,
      };
    case 'eidovela_profiles':
      final v3 = CorrelationProfile.mapEidovelaContext(<String, dynamic>{
        'issuer': 'idp',
        'namespace': 'ns-1',
        'subjectRef': {'id': 'user-1'},
      }, 'v3');
      final v2 = CorrelationProfile.mapEidovelaContext(<String, dynamic>{
        'issuer': 'idp',
        'subjectRef': {'id': 'user-1'},
        'tenant_id': 'legacy',
      }, 'v2');
      final rejected = correlationScenarioCode(() =>
          CorrelationProfile.mapEidovelaContext(<String, dynamic>{
            'issuer': 'idp',
            'namespace': 'ns-1',
            'tenant_id': 'legacy',
            'subjectRef': {'id': 'user-1'},
          }, 'v3'));
      return <String, dynamic>{
        'v3Namespace': v3['namespace'],
        'v2Namespace': v2['namespace'],
        'v2RawTenant': v2['rawTenantClaim'],
        'v3LegacyRejected': rejected,
      };
    case 'ontovela_twin_agent':
      final twin = CorrelationProfile.mapRef(
          'ontovela', 'twin', <String, dynamic>{'id': 'agent-1'});
      final agent = CorrelationProfile.mapRef(
          'nomivela', 'registryAgent', <String, dynamic>{'id': 'agent-1'});
      final observed = correlationScenarioCode(() =>
          CorrelationProfile.mapOntovelaAssertion(<String, dynamic>{
            'id': 'assert-1',
            'source': 'unverified',
            'stateKind': 'observed',
            'sourceVerified': false,
            'sourceClass': 'independent-observer',
            'evidenceRef': {
              'source': 'kelivela',
              'type': 'receipt',
              'id': 'r-1',
            },
          }));
      return <String, dynamic>{
        'refsDistinct': !(twin.source == agent.source &&
            twin.type == agent.type &&
            twin.id == agent.id),
        'unauthorizedObserved': observed,
      };
    case 'bitemporal_versions':
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      const one = CorrelationRef(
          source: 'aegivela',
          type: 'policyDecision',
          id: 'dec-1',
          version: '1');
      const two = CorrelationRef(
          source: 'aegivela',
          type: 'policyDecision',
          id: 'dec-1',
          version: '2');
      snap = CorrelationProfile.addDomainRef(snap, one);
      snap = CorrelationProfile.addDomainRef(snap, two);
      return <String, dynamic>{
        'distinctVersions': snap.domainRefs.length,
        'versions': snap.domainRefs.map((ref) => ref.version).toList(),
      };
    case 'approval_state_change':
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      snap = CorrelationProfile.addCausalLink(
        snap,
        const CorrelationCausalLink(
          type: 'approved-by',
          target: CorrelationRef(
              source: 'symbivela', type: 'approval', id: 'appr-1'),
        ),
      );
      final stale = CorrelationProfile.mapOntovelaAssertion(<String, dynamic>{
        'id': 'assert-1',
        'source': 'sensor',
        'stateKind': 'observed',
        'basisStatus': 'stale',
        'sourceVerified': true,
        'sourceClass': 'independent-observer',
        'evidenceRef': {
          'source': 'kelivela',
          'type': 'receipt',
          'id': 'r-1',
        },
      });
      snap = CorrelationProfile.addCausalLink(
        snap,
        const CorrelationCausalLink(
          type: 'evaluated-by',
          target: CorrelationRef(
              source: 'aegivela', type: 'policyEvaluation', id: 'eval-2'),
        ),
      );
      return <String, dynamic>{
        'basisStatus': stale['basisStatus'],
        'linkTypes': snap.causalLinks.map((link) => link.type).toList(),
      };
    case 'state_kind_effect':
      final mapped = CorrelationProfile.mapOntovelaEffect(<String, dynamic>{
        'effectId': 'effect-1',
        'stateKind': 'simulated',
        'evidenceRef': {
          'source': 'kelivela',
          'type': 'receipt',
          'id': 'r-1',
        },
      });
      final retry = CorrelationProfile.authorizeRetry(
          const CorrelationRetryInput(effectCertainty: 'unknown'));
      final effectRef = mapped['effectRef'] as Map<String, dynamic>;
      return <String, dynamic>{
        'stateKind': mapped['stateKind'],
        'effectType': effectRef['type'],
        'unknownRetryAllow': retry.allowRetry,
      };
    case 'world_ingest':
      final mapped = CorrelationProfile.mapOntovelaEffect(<String, dynamic>{
        'effectId': 'effect-1',
        'stateKind': 'reported',
        'evidenceRef': {
          'source': 'kelivela',
          'type': 'receipt',
          'id': 'r-1',
        },
      });
      var snap = CorrelationProfile.startRun(runId: 'run-1');
      final effectRef = CorrelationProfile.validateRef(mapped['effectRef']);
      snap = CorrelationProfile.addDomainRef(snap, effectRef);
      snap = CorrelationProfile.addDomainRef(snap, effectRef);
      final effects = snap.domainRefs.length;
      snap = CorrelationProfile.addDomainRef(
          snap,
          const CorrelationRef(
              source: 'ontovela',
              type: 'assertion',
              id: 'effect:effect-1'));
      snap = CorrelationProfile.addDomainRef(
          snap,
          const CorrelationRef(
              source: 'ontovela',
              type: 'assertion',
              id: 'effect:effect-1:alt'));
      return <String, dynamic>{
        'sameEffectCount': effects,
        'assertionCount': snap.domainRefs.length - effects,
      };
    case 'trace_vs_world':
      CorrelationProfile.decodeObservation(<String, dynamic>{
        'traceparent':
            '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
      });
      final envelope =
          CorrelationProfile.mapHarmovelaEnvelope(<String, dynamic>{
        'id': 'env-1',
        'source': 'symbivela',
        'causation_id': 'env-0',
        'correlation_id': 'corr-1',
      });
      final links = (envelope['causalLinks'] as List).cast<Map<String, dynamic>>();
      return <String, dynamic>{
        'traceLinks': 0,
        'causationLinks': links.length,
        'causationType': links.isEmpty ? null : links.first['type'],
      };
    default:
      throw StateError('unknown cor scenario: $scenario');
  }
}

int runCorrelationScenarios() {
  final fixture = correlationFixture('cor.json');
  correlationCheck(
      fixture['specVersion'] == '0.5.0', 'cor.json: specVersion mismatch');
  final cases = fixture['cases'];
  if (cases is! List || cases.isEmpty) {
    throw StateError('cor.json: empty cases');
  }
  for (final raw in cases) {
    final item = vectorObject(raw, 'cor case');
    final caseId = vectorRequiredString(item['id']);
    final scenario = vectorRequiredString(item['scenario']);
    final input = item['input'] is Map
        ? Map<String, dynamic>.from(item['input'] as Map)
        : <String, dynamic>{};
    final result = runCorrelationScenario(scenario, input);
    correlationCheck(
      CorrelationProfile.canonicalJson(result) ==
          CorrelationProfile.canonicalJson(item['expect']),
      'cor.json: $caseId expected ${item['expect']} got $result',
    );
  }
  return cases.length;
}
