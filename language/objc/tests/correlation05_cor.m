#import <Foundation/Foundation.h>
#import "PraxoCorrelation.h"
#import "PraxoCorrelationInternal.h"

static NSMutableDictionary<NSString *, id> *Cor05Dict(void) {
    return [NSMutableDictionary dictionary];
}

static NSMutableArray *Cor05Array(void) {
    return [NSMutableArray array];
}

static NSString *Cor05ErrorCode(NSError *error) {
    return error != nil ? error.userInfo[@"io.axisvela.praxo.code"] : @"ok";
}

static NSDictionary *Cor05Link(NSString *type, NSString *source, NSString *targetType, NSString *identifier) {
    return @{@"type": type, @"target": @{
        @"source": source, @"type": targetType, @"id": identifier
    }};
}

static NSDictionary *Cor05Evidence(NSString *source, NSString *type, NSString *identifier) {
    return @{@"source": source, @"type": type, @"id": identifier};
}

static NSDictionary *Cor05TraceHeaders(NSString *flags, NSError **error) {
    NSString *value = [NSString stringWithFormat:
        @"00-0123456789abcdef0123456789abcdef-0123456789abcdef-%@", flags];
    return @{@"traceparent": value};
}

static NSDictionary *Cor05Concurrent(NSDictionary *input) {
    (void)input;
    NSMutableArray *runs = Cor05Array();
    NSMutableArray *actions = Cor05Array();
    NSMutableArray *attempts = Cor05Array();
    NSMutableArray *sessions = Cor05Array();
    NSMutableSet *seenRuns = [NSMutableSet set];
    NSMutableSet *seenAttempts = [NSMutableSet set];
    BOOL distinct = YES;
    for (NSDictionary *row in input[@"runs"]) {
        NSDictionary *snap = PXRCorrelationStartRun(nil, row[@"id"], row[@"session"], nil, nil);
        snap = PXRCorrelationStartAction(snap, row[@"action"], nil);
        snap = PXRCorrelationStartAttempt(snap, row[@"attempt"], nil);
        NSString *rid = snap[@"runId"];
        NSString *tid = snap[@"attemptId"];
        if ([seenRuns member:rid] != nil) distinct = NO;
        if ([seenAttempts member:tid] != nil) distinct = NO;
        [seenRuns addObject:rid];
        [seenAttempts addObject:tid];
        [runs addObject:rid];
        [actions addObject:snap[@"actionId"]];
        [attempts addObject:tid];
        [sessions addObject:snap[@"sessionId"]];
    }
    return @{
        @"runIds": runs, @"actionIds": actions, @"attemptIds": attempts,
        @"sessions": sessions, @"distinct": [NSNumber numberWithBool:distinct]
    };
}

static NSDictionary *Cor05SameAction(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    snap = PXRCorrelationStartAction(snap, @"action-1", nil);
    NSDictionary *first = PXRCorrelationStartAttempt(snap, @"att-1", nil);
    first = PXRCorrelationAddCausalLink(first, Cor05Link(@"evaluated-by", @"aegivela", @"policyEvaluation", @"eval-1"), NO, nil);
    NSDictionary *second = PXRCorrelationStartAttempt(first, @"att-2", nil);
    second = PXRCorrelationAddCausalLink(second, Cor05Link(@"evaluated-by", @"aegivela", @"policyEvaluation", @"eval-2"), NO, nil);
    NSMutableArray *evaluationIds = Cor05Array();
    for (NSDictionary *link in second[@"causalLinks"]) {
        [evaluationIds addObject:link[@"target"][@"id"]];
    }
    return @{
        @"actionId": second[@"actionId"],
        @"attemptIds": @[first[@"attemptId"], second[@"attemptId"]],
        @"evaluationIds": evaluationIds
    };
}

static NSDictionary *Cor05FanIn(NSDictionary *input) {
    NSDictionary *root = PXRCorrelationStartRun(nil, input[@"root"], nil, nil, nil);
    NSMutableArray *children = Cor05Array();
    for (id childId in input[@"children"]) {
        [children addObject:PXRCorrelationStartRun(root, childId, nil, nil, nil)];
    }
    NSDictionary *joined = root;
    for (NSDictionary *child in children) {
        joined = PXRCorrelationAddCausalLink(joined, @{
            @"type": @"links-run",
            @"target": @{@"source": @"praxo-core", @"type": @"run", @"id": child[@"runId"]}
        }, NO, nil);
    }
    NSMutableArray *parentIds = Cor05Array();
    NSMutableArray *rootIds = Cor05Array();
    for (NSDictionary *child in children) {
        [parentIds addObject:child[@"parentRunId"]];
        [rootIds addObject:child[@"rootRunId"]];
    }
    NSMutableArray *joinTargets = Cor05Array();
    for (NSDictionary *link in joined[@"causalLinks"]) {
        [joinTargets addObject:link[@"target"][@"id"]];
    }
    return @{@"parentRunIds": parentIds, @"rootRunIds": rootIds, @"joinTargets": joinTargets};
}

static NSDictionary *Cor05WorkerResume(NSDictionary *input) {
    (void)input;
    NSDictionary *parent = PXRCorrelationValidateSnapshot(@{
        @"runId": @"run-parent", @"rootRunId": @"run-parent", @"sessionId": @"sess-1",
        @"scopeRef": @{@"source": @"host", @"type": @"scope", @"id": @"scope-1", @"verified": @YES},
        @"attemptId": @"attempt-old"
    }, NO, nil);
    NSString *encoded = PXRCorrelationEncodeWorker(parent, nil);
    NSDictionary *adopted = PXRCorrelationAdoptWorkerContext(encoded, @"run-worker", nil, nil, nil);
    NSDictionary *attempt = PXRCorrelationStartAttempt(
        PXRCorrelationStartAction(adopted, @"action-worker", nil), @"att-worker", nil);
    NSDictionary *resumed = PXRCorrelationResumeRun(attempt, @"run-worker-resumed",
        @{@"source": @"store", @"type": @"checkpoint", @"id": @"ckpt-w"}, nil, nil, nil);
    NSMutableArray *linkTypes = Cor05Array();
    for (NSDictionary *link in adopted[@"causalLinks"]) [linkTypes addObject:link[@"type"]];
    NSMutableArray *resumedTypes = Cor05Array();
    for (NSDictionary *link in resumed[@"causalLinks"]) [resumedTypes addObject:link[@"type"]];
    return @{
        @"localRun": adopted[@"runId"], @"localRoot": adopted[@"rootRunId"],
        @"attemptIdPreserved": [NSNumber numberWithBool:adopted[@"attemptId"] != nil],
        @"linkTypes": linkTypes, @"resumedRun": resumed[@"runId"],
        @"resumedTypes": resumedTypes,
        @"oldAttemptVisible": [NSNumber numberWithBool:resumed[@"attemptId"] != nil]
    };
}

static NSDictionary *Cor05HumanPolicy(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"authorized-by", @"aegivela", @"policyDecision", @"dec-1"), NO, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"approved-by", @"symbivela", @"approval", @"appr-1"), NO, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"human-decided-by", @"symbivela", @"humanDecision", @"hd-1"), NO, nil);
    NSMutableArray *linkTypes = Cor05Array();
    NSMutableArray *targetTypes = Cor05Array();
    for (NSDictionary *link in snap[@"causalLinks"]) {
        [linkTypes addObject:link[@"type"]];
        [targetTypes addObject:link[@"target"][@"type"]];
    }
    return @{@"linkTypes": linkTypes, @"targetTypes": targetTypes};
}

static NSDictionary *Cor05EffectUnknown(NSDictionary *input) {
    (void)input;
    return @{
        @"unknown": PXRCorrelationAuthorizeRetry(@{@"effectCertainty": @"unknown"}, nil),
        @"reconciled": PXRCorrelationAuthorizeRetry(@{@"effectCertainty": @"unknown",
            @"reconciled": @YES, @"effectConfirmedAbsent": @YES}, nil),
        @"committed": PXRCorrelationAuthorizeRetry(@{@"effectCertainty": @"committed"}, nil)
    };
}

static NSDictionary *Cor05OtelOff(NSDictionary *input) {
    (void)input;
    NSError *error = nil;
    PXRCorrelationDecodeObservation(@{@"baggage": @"tenant=secret"}, &error);
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"observes", @"kelivela", @"receipt", @"r-1"), NO, nil);
    return @{
        @"missingTrace": Cor05ErrorCode(error),
        @"linkCount": @([snap[@"causalLinks"] count]),
        @"observationRequired": @NO
    };
}

static NSDictionary *Cor05ForgedIdentity(NSDictionary *input) {
    (void)input;
    NSError *unknownError = nil;
    PXRCorrelationValidateSnapshot(@{@"runId": @"run-1", @"tenantId": @"forged"}, NO, &unknownError);
    NSError *traceError = nil;
    NSString *zero = [NSString stringWithFormat:@"00-%@-%@-01",
        [@"0" stringByPaddingToLength:32 withString:@"0" startingAtIndex:0],
        [@"1" stringByPaddingToLength:16 withString:@"1" startingAtIndex:0]];
    PXRCorrelationDecodeObservation(@{@"traceparent": zero}, &traceError);
    NSDictionary *ref = PXRCorrelationValidateRef(@{@"source": @"host", @"type": @"scope",
        @"id": @"scope-1", @"verified": @YES}, nil, YES, nil);
    NSDictionary *decoded = PXRCorrelationDecodeObservation(@{
        @"traceparent": @"00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        @"baggage": @"tenant=forged"
    }, nil);
    return @{
        @"unknownField": Cor05ErrorCode(unknownError),
        @"forgedTrace": Cor05ErrorCode(traceError),
        @"verified": ref[@"verified"],
        @"baggageDropped": [NSNumber numberWithBool:decoded[@"baggage"] == nil]
    };
}

static NSDictionary *Cor05DuplicateEvents(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    NSDictionary *link = Cor05Link(@"observes", @"kelivela", @"receipt", @"r-1");
    NSDictionary *ref = @{@"source": @"ontovela", @"type": @"assertion", @"id": @"a-1"};
    snap = PXRCorrelationAddCausalLink(snap, link, NO, nil);
    snap = PXRCorrelationAddCausalLink(snap, link, NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, ref, NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, ref, NO, nil);
    NSUInteger duplicateLinks = [snap[@"causalLinks"] count];
    NSUInteger duplicateRefs = [snap[@"domainRefs"] count];
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"observes", @"ontovela", @"assertion", @"a-late"), NO, nil);
    return @{
        @"duplicateLinks": @(duplicateLinks), @"duplicateRefs": @(duplicateRefs),
        @"afterLateLink": @([snap[@"causalLinks"] count])
    };
}

static NSDictionary *Cor05KelivelaCancel(NSDictionary *input) {
    (void)input;
    NSDictionary *mapped = PXRCorrelationMapOntovelaEffect(@{
        @"effectId": @"effect-1", @"stateKind": @"inferred",
        @"effectCertainty": @"unknown",
        @"evidenceRef": Cor05Evidence(@"kelivela", @"receipt", @"rcpt-1"),
        @"cancelRequested": @YES, @"cleanupConfirmed": @NO
    }, nil);
    return @{
        @"stateKind": mapped[@"stateKind"],
        @"effectType": mapped[@"effectRef"][@"type"],
        @"reportedStopped": @NO
    };
}

static NSDictionary *Cor05CrossLanguage(NSDictionary *input) {
    (void)input;
    NSDictionary *first = @{@"runId": @"run-1", @"rootRunId": @"run-1", @"sessionId": @"s-1"};
    NSDictionary *second = @{@"sessionId": @"s-1", @"rootRunId": @"run-1", @"runId": @"run-1"};
    NSString *canonicalOne = PXRCorrelationCanonicalJSON(PXRCorrelationValidateSnapshot(first, NO, nil));
    NSString *canonicalTwo = PXRCorrelationCanonicalJSON(PXRCorrelationValidateSnapshot(second, NO, nil));
    BOOL projectionSame = PXRJSONEqual(PXRCorrelationProject(first, NO, NO, nil),
                                       PXRCorrelationProject(second, NO, NO, nil));
    return @{
        @"canonicalStable": [NSNumber numberWithBool:[canonicalOne isEqualToString:canonicalTwo]],
        @"projectionStable": [NSNumber numberWithBool:projectionSame],
        @"nativeParityClaimed": @NO
    };
}

static NSDictionary *Cor05SamplingUnknown(NSDictionary *input) {
    (void)input;
    NSDictionary *unsampled = PXRCorrelationDecodeObservation(Cor05TraceHeaders(@"00", nil), nil);
    NSDictionary *sampled = PXRCorrelationDecodeObservation(Cor05TraceHeaders(@"01", nil), nil);
    NSDictionary *retry = PXRCorrelationAuthorizeRetry(@{@"effectCertainty": @"unknown"}, nil);
    return @{
        @"unsampledTraceValid": [NSNumber numberWithBool:
            [unsampled[@"traceId"] isEqualToString:@"0123456789abcdef0123456789abcdef"]],
        @"sampled": @[unsampled[@"sampled"], sampled[@"sampled"]],
        @"unknownRetryAllow": retry[@"allowRetry"]
    };
}

static NSDictionary *Cor05OtlpPayload(NSDictionary *input) {
    (void)input;
    return @{@"status": @"not-run-in-core-model",
             @"requires": @"adapter lifecycle OTLP collector harness"};
}

static NSDictionary *Cor05MissingContext(NSDictionary *input) {
    (void)input;
    NSError *observationError = nil;
    PXRCorrelationDecodeObservation(@{}, &observationError);
    NSError *workerError = nil;
    PXRCorrelationDecodeWorker(@"{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}", &workerError);
    return @{@"observation": Cor05ErrorCode(observationError),
             @"worker": Cor05ErrorCode(workerError)};
}

static NSDictionary *Cor05IdentitySeparation(NSDictionary *input) {
    (void)input;
    NSDictionary *first = PXRCorrelationMapEidovelaContext(@{
        @"issuer": @"https://idp-a.example", @"namespace": @"ns-a",
        @"subjectRef": @{@"id": @"agent-1"}}, @"v3", nil);
    NSDictionary *second = PXRCorrelationMapEidovelaContext(@{
        @"issuer": @"https://idp-b.example", @"namespace": @"ns-b",
        @"subjectRef": @{@"id": @"agent-1"}}, @"v3", nil);
    return @{
        @"distinct": [NSNumber numberWithBool:
            ![first[@"principalRef"][@"id"] isEqualToString:second[@"principalRef"][@"id"]]],
        @"issuers": @[first[@"issuer"], second[@"issuer"]]
    };
}

static NSDictionary *Cor05EpochChange(NSDictionary *input) {
    (void)input;
    NSDictionary *first = PXRCorrelationMapRef(@"nomivela", @"registryAgent",
        @{@"id": @"agent-1", @"version": @"epoch-1"}, NO, nil);
    NSDictionary *second = PXRCorrelationMapRef(@"nomivela", @"registryAgent",
        @{@"id": @"agent-1", @"version": @"epoch-2"}, NO, nil);
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    NSDictionary *action = PXRCorrelationStartAction(snap, @"action-1", nil);
    NSDictionary *att1 = PXRCorrelationStartAttempt(action, @"att-1", nil);
    NSDictionary *att2 = PXRCorrelationStartAttempt(att1, @"att-2", nil);
    BOOL distinct = ![first[@"version"] isEqualToString:second[@"version"]];
    return @{
        @"distinctEpochRefs": @(distinct ? 1 : 0),
        @"attempts": @[att1[@"attemptId"], att2[@"attemptId"]]
    };
}

static NSDictionary *Cor05NomivelaEvidence(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    NSDictionary *one = PXRCorrelationMapNomivelaEvidence(@{@"source": @"registry-a", @"correlationId": @"c-1"}, nil);
    NSDictionary *two = PXRCorrelationMapNomivelaEvidence(@{@"source": @"registry-b", @"correlationId": @"c-1"}, nil);
    snap = PXRCorrelationAddDomainRef(snap, one, NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, two, NO, nil);
    NSUInteger distinct = [snap[@"domainRefs"] count];
    snap = PXRCorrelationAddDomainRef(snap, one, NO, nil);
    return @{@"distinctFacts": @(distinct),
             @"redeliveryCount": @([snap[@"domainRefs"] count] - 1)};
}

static NSDictionary *Cor05EidovelaProfiles(NSDictionary *input) {
    (void)input;
    NSDictionary *v3 = PXRCorrelationMapEidovelaContext(@{
        @"issuer": @"idp", @"namespace": @"ns-1", @"subjectRef": @{@"id": @"user-1"}}, @"v3", nil);
    NSDictionary *v2 = PXRCorrelationMapEidovelaContext(@{
        @"issuer": @"idp", @"subjectRef": @{@"id": @"user-1"}, @"tenant_id": @"legacy"}, @"v2", nil);
    NSError *error = nil;
    PXRCorrelationMapEidovelaContext(@{
        @"issuer": @"idp", @"namespace": @"ns-1", @"tenant_id": @"legacy",
        @"subjectRef": @{@"id": @"user-1"}}, @"v3", &error);
    return @{
        @"v3Namespace": v3[@"namespace"], @"v2Namespace": v2[@"namespace"],
        @"v2RawTenant": v2[@"rawTenantClaim"], @"v3LegacyRejected": Cor05ErrorCode(error)
    };
}

static NSDictionary *Cor05OntovelaTwin(NSDictionary *input) {
    (void)input;
    NSDictionary *twin = PXRCorrelationMapRef(@"ontovela", @"twin", @{@"id": @"agent-1"}, NO, nil);
    NSDictionary *agent = PXRCorrelationMapRef(@"nomivela", @"registryAgent", @{@"id": @"agent-1"}, NO, nil);
    NSError *error = nil;
    PXRCorrelationMapOntovelaAssertion(@{
        @"id": @"assert-1", @"source": @"unverified", @"stateKind": @"observed",
        @"sourceVerified": @NO, @"sourceClass": @"independent-observer",
        @"evidenceRef": Cor05Evidence(@"kelivela", @"receipt", @"r-1")
    }, &error);
    return @{
        @"refsDistinct": [NSNumber numberWithBool:
            ![twin[@"type"] isEqualToString:agent[@"type"]]],
        @"unauthorizedObserved": Cor05ErrorCode(error)
    };
}

static NSDictionary *Cor05Bitemporal(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    NSDictionary *one = @{@"source": @"aegivela", @"type": @"policyDecision", @"id": @"dec-1", @"version": @"1"};
    NSDictionary *two = @{@"source": @"aegivela", @"type": @"policyDecision", @"id": @"dec-1", @"version": @"2"};
    snap = PXRCorrelationAddDomainRef(snap, one, NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, two, NO, nil);
    NSMutableArray *versions = Cor05Array();
    for (NSDictionary *ref in snap[@"domainRefs"]) [versions addObject:ref[@"version"]];
    return @{@"distinctVersions": @([snap[@"domainRefs"] count]), @"versions": versions};
}

static NSDictionary *Cor05ApprovalState(NSDictionary *input) {
    (void)input;
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"approved-by", @"symbivela", @"approval", @"appr-1"), NO, nil);
    NSDictionary *stale = PXRCorrelationMapOntovelaAssertion(@{
        @"id": @"assert-1", @"source": @"sensor", @"stateKind": @"observed",
        @"basisStatus": @"stale", @"sourceVerified": @YES,
        @"sourceClass": @"independent-observer",
        @"evidenceRef": Cor05Evidence(@"kelivela", @"receipt", @"r-1")
    }, nil);
    snap = PXRCorrelationAddCausalLink(snap, Cor05Link(@"evaluated-by", @"aegivela", @"policyEvaluation", @"eval-2"), NO, nil);
    NSMutableArray *linkTypes = Cor05Array();
    for (NSDictionary *link in snap[@"causalLinks"]) [linkTypes addObject:link[@"type"]];
    return @{@"basisStatus": stale[@"basisStatus"], @"linkTypes": linkTypes};
}

static NSDictionary *Cor05StateKindEffect(NSDictionary *input) {
    (void)input;
    NSDictionary *mapped = PXRCorrelationMapOntovelaEffect(@{
        @"effectId": @"effect-1", @"stateKind": @"simulated",
        @"evidenceRef": Cor05Evidence(@"kelivela", @"receipt", @"r-1")
    }, nil);
    NSDictionary *retry = PXRCorrelationAuthorizeRetry(@{@"effectCertainty": @"unknown"}, nil);
    return @{
        @"stateKind": mapped[@"stateKind"],
        @"effectType": mapped[@"effectRef"][@"type"],
        @"unknownRetryAllow": retry[@"allowRetry"]
    };
}

static NSDictionary *Cor05WorldIngest(NSDictionary *input) {
    (void)input;
    NSDictionary *mapped = PXRCorrelationMapOntovelaEffect(@{
        @"effectId": @"effect-1", @"stateKind": @"reported",
        @"evidenceRef": Cor05Evidence(@"kelivela", @"receipt", @"r-1")
    }, nil);
    NSDictionary *snap = PXRCorrelationStartRun(nil, @"run-1", nil, nil, nil);
    snap = PXRCorrelationAddDomainRef(snap, mapped[@"effectRef"], NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, mapped[@"effectRef"], NO, nil);
    NSUInteger effects = [snap[@"domainRefs"] count];
    snap = PXRCorrelationAddDomainRef(snap, Cor05Evidence(@"ontovela", @"assertion", @"effect:effect-1"), NO, nil);
    snap = PXRCorrelationAddDomainRef(snap, Cor05Evidence(@"ontovela", @"assertion", @"effect:effect-1:alt"), NO, nil);
    return @{@"sameEffectCount": @(effects),
             @"assertionCount": @([snap[@"domainRefs"] count] - effects)};
}

static NSDictionary *Cor05TraceVsWorld(NSDictionary *input) {
    (void)input;
    NSDictionary *decoded = PXRCorrelationDecodeObservation(Cor05TraceHeaders(@"01", nil), nil);
    NSDictionary *envelope = PXRCorrelationMapHarmovelaEnvelope(@{
        @"id": @"env-1", @"source": @"symbivela",
        @"causation_id": @"env-0", @"correlation_id": @"corr-1"
    }, nil);
    return @{
        @"traceLinks": @([decoded[@"causalLinks"] count]),
        @"causationLinks": @([envelope[@"causalLinks"] count]),
        @"causationType": envelope[@"causalLinks"][0][@"type"]
    };
}

NSDictionary<NSString *, id> *PXRCorrelation05RunScenario(NSString *scenario, NSDictionary *input) {
    if ([scenario isEqualToString:@"concurrent_runs"]) return Cor05Concurrent(input);
    if ([scenario isEqualToString:@"same_action"]) return Cor05SameAction(input);
    if ([scenario isEqualToString:@"delegation_fan_in"]) return Cor05FanIn(input);
    if ([scenario isEqualToString:@"worker_retry_resume"]) return Cor05WorkerResume(input);
    if ([scenario isEqualToString:@"human_vs_policy"]) return Cor05HumanPolicy(input);
    if ([scenario isEqualToString:@"effect_unknown"]) return Cor05EffectUnknown(input);
    if ([scenario isEqualToString:@"otel_off"]) return Cor05OtelOff(input);
    if ([scenario isEqualToString:@"forged_identity"]) return Cor05ForgedIdentity(input);
    if ([scenario isEqualToString:@"duplicate_events"]) return Cor05DuplicateEvents(input);
    if ([scenario isEqualToString:@"kelivela_cancel"]) return Cor05KelivelaCancel(input);
    if ([scenario isEqualToString:@"cross_language_model"]) return Cor05CrossLanguage(input);
    if ([scenario isEqualToString:@"sampling_unknown"]) return Cor05SamplingUnknown(input);
    if ([scenario isEqualToString:@"otlp_payload"]) return Cor05OtlpPayload(input);
    if ([scenario isEqualToString:@"missing_context"]) return Cor05MissingContext(input);
    if ([scenario isEqualToString:@"identity_separation"]) return Cor05IdentitySeparation(input);
    if ([scenario isEqualToString:@"epoch_change"]) return Cor05EpochChange(input);
    if ([scenario isEqualToString:@"nomivela_evidence"]) return Cor05NomivelaEvidence(input);
    if ([scenario isEqualToString:@"eidovela_profiles"]) return Cor05EidovelaProfiles(input);
    if ([scenario isEqualToString:@"ontovela_twin_agent"]) return Cor05OntovelaTwin(input);
    if ([scenario isEqualToString:@"bitemporal_versions"]) return Cor05Bitemporal(input);
    if ([scenario isEqualToString:@"approval_state_change"]) return Cor05ApprovalState(input);
    if ([scenario isEqualToString:@"state_kind_effect"]) return Cor05StateKindEffect(input);
    if ([scenario isEqualToString:@"world_ingest"]) return Cor05WorldIngest(input);
    if ([scenario isEqualToString:@"trace_vs_world"]) return Cor05TraceVsWorld(input);
    return @{};
}

