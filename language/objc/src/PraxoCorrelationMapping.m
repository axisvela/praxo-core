#import "PraxoCorrelationInternal.h"

static NSString * _Nullable PXRCoreTypeForProduct(NSString *product, NSString *kind) {
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *mapping = @{
        @"nomivela": @{
            @"registryAgent": @"registryAgent", @"namespace": @"namespace",
            @"instance": @"instance", @"evidence": @"external"
        },
        @"eidovela": @{@"verifiedContext": @"principal"},
        @"symbivela": @{@"approval": @"approval", @"humanDecision": @"humanDecision"},
        @"rheovela": @{@"process": @"process", @"event": @"event"},
        @"aegivela": @{
            @"policyEvaluation": @"policyEvaluation", @"policyDecision": @"policyDecision",
            @"approval": @"approval", @"grant": @"grant", @"evidence": @"external"
        },
        @"harmovela": @{@"envelope": @"correlation", @"event": @"event"},
        @"kelivela": @{@"sandbox": @"sandbox", @"operation": @"operation"},
        @"ontovela": @{
            @"twin": @"twin", @"assertion": @"assertion", @"snapshot": @"snapshot",
            @"effect": @"effect", @"receipt": @"receipt"
        }
    };
    NSDictionary<NSString *, NSString *> *productMap = mapping[product];
    if (productMap == nil) return nil;
    return productMap[kind];
}

static NSString * _Nullable PXRText(NSString * _Nullable label, id record, NSString *key,
                                    NSError **error) {
    id value = PXRCorrelationIsObject(record) ? ((NSDictionary *)record)[key] : nil;
    if (!PXRCorrelationIsString(value) || [value length] == 0 ||
        ![value isEqualToString:PXRCorrelationTrim(value)] ||
        PXRCorrelationHasControl(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
            [NSString stringWithFormat:@"%@ must be a non-empty trimmed string", label ?: key]);
    }
    return value;
}

static BOOL PXRTruthy(id value) {
    if (value == nil || value == [NSNull null]) return NO;
    if (PXRIsBooleanValue(value)) return [value boolValue];
    if ([value isKindOfClass:[NSNumber class]]) return [value doubleValue] != 0.0;
    if ([value isKindOfClass:[NSString class]]) return [value length] > 0;
    if ([value isKindOfClass:[NSArray class]]) return [value count] > 0;
    if ([value isKindOfClass:[NSDictionary class]]) return [value count] > 0;
    return NO;
}

static id _Nullable PXRRecordObject(id value, NSError **error) {
    if (!PXRCorrelationIsObject(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"product record must be an object");
    }
    return value;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapRef(
    id product, id kind, id record, BOOL trusted, NSError **error) {
    if (!PXRCorrelationIsString(product) || !PXRCorrelationIsString(kind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown product mapping");
    }
    NSString *coreType = PXRCoreTypeForProduct(product, kind);
    if (coreType == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown product mapping kind");
    }
    if (PXRRecordObject(record, error) == nil) return nil;
    NSMutableDictionary<NSString *, id> *ref = [NSMutableDictionary dictionary];
    ref[@"source"] = product;
    ref[@"type"] = coreType;
    NSString *identifier = PXRText(@"id", record, @"id", error);
    if (identifier == nil) return nil;
    ref[@"id"] = identifier;
    if (((NSDictionary *)record)[@"version"] != nil) {
        NSString *version = PXRText(@"version", record, @"version", error);
        if (version == nil) return nil;
        ref[@"version"] = version;
    }
    BOOL verified = NO;
    if (((NSDictionary *)record)[@"verified"] != nil) {
        if (!PXRCorrelationIsBool(((NSDictionary *)record)[@"verified"])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"verified must be boolean");
        }
        verified = [((NSDictionary *)record)[@"verified"] boolValue];
    }
    ref[@"verified"] = [NSNumber numberWithBool:(trusted ? verified : NO)];
    return PXRCorrelationValidateRefInternal(ref, @[coreType], !trusted, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapNomivelaEvidence(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    NSString *source = PXRText(@"evidence source", record, @"source", error);
    if (source == nil) return nil;
    NSString *correlationId = PXRText(@"evidence correlationId", record, @"correlationId", error);
    if (correlationId == nil) return nil;
    id idValue = ((NSDictionary *)record)[@"id"];
    id evidenceId = PXRTruthy(idValue) ? PXRCorrelationCopy(idValue) :
        [NSString stringWithFormat:@"%@:%@", source, correlationId];
    NSMutableDictionary<NSString *, id> *mapped = [NSMutableDictionary dictionary];
    mapped[@"id"] = evidenceId;
    if (((NSDictionary *)record)[@"version"] != nil) {
        mapped[@"version"] = PXRCorrelationCopy(((NSDictionary *)record)[@"version"]);
    }
    return PXRCorrelationMapRef(@"nomivela", @"evidence", mapped, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapEidovelaContext(
    id record, id profile, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    if (!PXRCorrelationIsString(profile) ||
        (![profile isEqualToString:@"v2"] && ![profile isEqualToString:@"v3"])) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"EIDOVELA profile must be v2 or v3");
    }
    NSString *issuer = PXRText(@"EIDOVELA issuer", record, @"issuer", error);
    if (issuer == nil) return nil;
    id subject = ((NSDictionary *)record)[@"subjectRef"];
    NSString *subjectId = nil;
    if (PXRCorrelationIsObject(subject)) {
        subjectId = PXRText(@"EIDOVELA subjectRef.id", subject, @"id", error);
    } else if (PXRCorrelationIsString(subject)) {
        subjectId = PXRText(@"EIDOVELA subjectRef", record, @"subjectRef", error);
    } else {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"EIDOVELA verified context requires subjectRef");
    }
    if (subjectId == nil) return nil;
    BOOL isV3 = [profile isEqualToString:@"v3"];
    id namespaceValue = [NSNull null];
    if (isV3) {
        if (((NSDictionary *)record)[@"tenant_id"] != nil) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"EIDOVELA v3 uses namespace, not legacy tenant_id");
        }
        NSString *space = PXRText(@"EIDOVELA v3 namespace", record, @"namespace", error);
        if (space == nil) return nil;
        namespaceValue = space;
    }
    NSString *namespaceText = isV3 ? namespaceValue : @"-";
    NSString *composite = [NSString stringWithFormat:@"%@:%@:%@", issuer, namespaceText, subjectId];
    NSMutableDictionary<NSString *, id> *refRecord = [NSMutableDictionary dictionary];
    refRecord[@"id"] = composite;
    refRecord[@"version"] = profile;
    if (((NSDictionary *)record)[@"verified"] != nil) {
        refRecord[@"verified"] = PXRCorrelationCopy(((NSDictionary *)record)[@"verified"]);
    } else {
        refRecord[@"verified"] = [NSNumber numberWithBool:NO];
    }
    NSDictionary<NSString *, id> *principalRef = PXRCorrelationMapRef(
        @"eidovela", @"verifiedContext", refRecord, NO, error);
    if (principalRef == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"profile"] = profile;
    result[@"issuer"] = issuer;
    result[@"principalRef"] = principalRef;
    result[@"namespace"] = namespaceValue;
    if (!isV3 && ((NSDictionary *)record)[@"tenant_id"] != nil) {
        id tenant = ((NSDictionary *)record)[@"tenant_id"];
        if (!PXRCorrelationIsString(tenant) ||
            PXRCorrelationTrim(tenant).length == 0) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"EIDOVELA raw tenant_id invalid");
        }
        result[@"rawTenantClaim"] = PXRCorrelationCopy(tenant);
    }
    return result;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapSymbivelaRecord(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    id kind = ((NSDictionary *)record)[@"kind"];
    if (!PXRCorrelationIsString(kind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown SYMBIVELA mapping kind");
    }
    id idValue = nil;
    NSString *mappedKind = nil;
    if ([kind isEqualToString:@"approval"]) {
        idValue = ((NSDictionary *)record)[@"approval_id"];
        if (!PXRTruthy(idValue)) idValue = ((NSDictionary *)record)[@"id"];
        mappedKind = @"approval";
    } else if ([kind isEqualToString:@"humanDecision"]) {
        idValue = ((NSDictionary *)record)[@"decision_id"];
        if (!PXRTruthy(idValue)) idValue = ((NSDictionary *)record)[@"id"];
        mappedKind = @"humanDecision";
    } else {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown SYMBIVELA mapping kind");
    }
    NSMutableDictionary<NSString *, id> *mapped = [NSMutableDictionary dictionary];
    mapped[@"id"] = idValue ?: [NSNull null];
    if (((NSDictionary *)record)[@"version"] != nil) {
        mapped[@"version"] = PXRCorrelationCopy(((NSDictionary *)record)[@"version"]);
    }
    return PXRCorrelationMapRef(@"symbivela", mappedKind, mapped, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapRheovelaRecord(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    id kind = ((NSDictionary *)record)[@"kind"];
    if (!PXRCorrelationIsString(kind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown RHEOVELA mapping kind");
    }
    NSMutableDictionary<NSString *, id> *mapped = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, id> *ref = nil;
    if ([kind isEqualToString:@"process"]) {
        id idValue = ((NSDictionary *)record)[@"stream_id"];
        if (!PXRTruthy(idValue)) idValue = ((NSDictionary *)record)[@"id"];
        mapped[@"id"] = idValue ?: [NSNull null];
        ref = PXRCorrelationMapRef(@"rheovela", @"process", mapped, NO, error);
    } else if ([kind isEqualToString:@"event"]) {
        NSString *idText = PXRText(@"id", record, @"id", error);
        if (idText == nil) return nil;
        mapped[@"id"] = idText;
        ref = PXRCorrelationMapRef(@"rheovela", @"event", mapped, NO, error);
    } else {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown RHEOVELA mapping kind");
    }
    if (ref == nil) return nil;
    return @{@"ref": ref, @"orderingAuthority": @"rheovela"};
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapAegivelaRecord(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    NSString *kind = PXRText(@"kind", record, @"kind", error);
    if (kind == nil) return nil;
    if (!PXRCorrelationArrayContains(@[@"policyEvaluation", @"policyDecision", @"approval", @"grant", @"evidence"], kind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown AEGIVELA mapping kind");
    }
    NSMutableDictionary<NSString *, id> *mapped = [NSMutableDictionary dictionary];
    mapped[@"id"] = ((NSDictionary *)record)[@"id"] ?: [NSNull null];
    if (((NSDictionary *)record)[@"version"] != nil) {
        mapped[@"version"] = PXRCorrelationCopy(((NSDictionary *)record)[@"version"]);
    }
    NSDictionary<NSString *, id> *ref = PXRCorrelationMapRef(
        @"aegivela", kind, mapped, NO, error);
    if (ref == nil) return nil;
    return @{@"ref": ref};
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapHarmovelaEnvelope(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    NSString *envelopeId = PXRText(@"id", record, @"id", error);
    if (envelopeId == nil) return nil;
    if (PXRText(@"source", record, @"source", error) == nil) return nil;
    NSDictionary<NSString *, id> *eventRef = PXRCorrelationMapRef(
        @"harmovela", @"event", @{@"id": envelopeId}, NO, error);
    if (eventRef == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"eventRef"] = eventRef;
    NSMutableArray *links = [NSMutableArray array];
    if (((NSDictionary *)record)[@"correlation_id"] != nil) {
        NSString *correlationId = PXRText(@"correlation_id", record, @"correlation_id", error);
        if (correlationId == nil) return nil;
        result[@"correlationRef"] = @{
            @"source": @"harmovela", @"type": @"correlation", @"id": correlationId,
            @"verified": [NSNumber numberWithBool:NO]
        };
    }
    if (((NSDictionary *)record)[@"causation_id"] != nil) {
        NSString *causationId = PXRText(@"causation_id", record, @"causation_id", error);
        if (causationId == nil) return nil;
        [links addObject:@{
            @"type": @"triggered-by",
            @"target": @{
                @"source": @"harmovela", @"type": @"event", @"id": causationId,
                @"verified": [NSNumber numberWithBool:NO]
            }
        }];
    }
    result[@"causalLinks"] = links;
    return result;
}

static BOOL PXRValidateObserved(id record, NSString *label, NSError **error) {
    id verified = ((NSDictionary *)record)[@"sourceVerified"];
    if (!PXRCorrelationIsBool(verified) || ![verified boolValue]) {
        PXRCorrelationReport(error, PXRCorrelationInvalidErrorCode,
                             [label stringByAppendingString:@": observed state requires sourceVerified"]);
        return NO;
    }
    id sourceClass = ((NSDictionary *)record)[@"sourceClass"];
    if (!PXRCorrelationIsString(sourceClass) ||
        ![sourceClass isEqualToString:@"independent-observer"]) {
        PXRCorrelationReport(error, PXRCorrelationInvalidErrorCode,
                             [label stringByAppendingString:@": observed state requires independent-observer"]);
        return NO;
    }
    id evidence = ((NSDictionary *)record)[@"evidenceRef"];
    if (!PXRCorrelationIsObject(evidence) || [evidence count] == 0) {
        PXRCorrelationReport(error, PXRCorrelationInvalidErrorCode,
                             [label stringByAppendingString:@": observed state requires evidenceRef"]);
        return NO;
    }
    if (PXRCorrelationValidateRefInternal(evidence, nil, NO, error) == nil) return NO;
    return YES;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapOntovelaAssertion(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    NSString *assertionId = PXRText(@"id", record, @"id", error);
    if (assertionId == nil) return nil;
    if (PXRText(@"source", record, @"source", error) == nil) return nil;
    NSString *stateKind = PXRText(@"stateKind", record, @"stateKind", error);
    if (stateKind == nil) return nil;
    NSArray<NSString *> *stateKinds = @[@"observed", @"reported", @"derived",
                                        @"inferred", @"predicted", @"simulated"];
    if (!PXRCorrelationArrayContains(stateKinds, stateKind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ONTOVELA stateKind not in frozen enum");
    }
    NSString *basisStatus = @"ready";
    if (((NSDictionary *)record)[@"basisStatus"] != nil) {
        id rawBasis = ((NSDictionary *)record)[@"basisStatus"];
        if (!PXRCorrelationIsString(rawBasis)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"ONTOVELA basisStatus not in frozen enum");
        }
        basisStatus = rawBasis;
    }
    if (!PXRCorrelationArrayContains(@[@"ready", @"stale", @"unknown", @"conflicted"], basisStatus)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ONTOVELA basisStatus not in frozen enum");
    }
    if ([basisStatus isEqualToString:@"ready"] &&
        !PXRCorrelationArrayContains(@[@"observed", @"reported", @"derived"], stateKind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ONTOVELA ready basis requires observed, reported or derived state");
    }
    if ([stateKind isEqualToString:@"observed"] &&
        !PXRValidateObserved(record, @"ONTOVELA assertion", error)) return nil;
    NSDictionary<NSString *, id> *assertionRef = PXRCorrelationMapRef(
        @"ontovela", @"assertion", @{@"id": assertionId}, NO, error);
    if (assertionRef == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"assertionRef"] = assertionRef;
    result[@"stateKind"] = stateKind;
    result[@"basisStatus"] = basisStatus;
    if (((NSDictionary *)record)[@"evidenceRef"] != nil) {
        id evidence = PXRCorrelationValidateRefInternal(
            ((NSDictionary *)record)[@"evidenceRef"], nil, YES, error);
        if (evidence == nil) return nil;
        result[@"evidenceRef"] = evidence;
    }
    return result;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapOntovelaEffect(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    NSString *effectId = PXRText(@"effectId", record, @"effectId", error);
    if (effectId == nil) return nil;
    NSString *stateKind = PXRText(@"stateKind", record, @"stateKind", error);
    if (stateKind == nil) return nil;
    if (!PXRCorrelationArrayContains(@[@"observed", @"reported", @"derived", @"inferred", @"predicted", @"simulated"], stateKind)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ONTOVELA effect stateKind is required and must be in frozen enum");
    }
    if ([stateKind isEqualToString:@"observed"] &&
        !PXRValidateObserved(record, @"ONTOVELA effect", error)) return nil;
    id evidenceValue = ((NSDictionary *)record)[@"evidenceRef"];
    if (!PXRCorrelationIsObject(evidenceValue)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ONTOVELA effect requires evidenceRef");
    }
    id evidence = PXRCorrelationValidateRefInternal(evidenceValue, nil, YES, error);
    if (evidence == nil) return nil;
    NSDictionary<NSString *, id> *effectRef = PXRCorrelationMapRef(
        @"ontovela", @"effect", @{@"id": effectId}, NO, error);
    if (effectRef == nil) return nil;
    id rawAssertion = ((NSDictionary *)record)[@"assertionId"];
    NSString *assertionId = [NSString stringWithFormat:@"effect:%@", effectId];
    if (PXRTruthy(rawAssertion)) {
        if (!PXRCorrelationIsString(rawAssertion)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"ONTOVELA assertionId must be a string");
        }
        assertionId = rawAssertion;
    }
    NSDictionary<NSString *, id> *assertionRef = PXRCorrelationMapRef(
        @"ontovela", @"assertion", @{@"id": assertionId}, NO, error);
    if (assertionRef == nil) return nil;
    return @{
        @"effectRef": effectRef, @"assertionRef": assertionRef,
        @"stateKind": stateKind, @"evidenceRef": evidence
    };
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapKelivelaRecord(
    id record, NSError **error) {
    if (PXRRecordObject(record, error) == nil) return nil;
    id kind = ((NSDictionary *)record)[@"kind"];
    if (!PXRCorrelationIsString(kind) ||
        (![kind isEqualToString:@"sandbox"] && ![kind isEqualToString:@"operation"])) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown Kelivela mapping kind");
    }
    NSString *identifier = PXRText(@"id", record, @"id", error);
    if (identifier == nil) return nil;
    NSDictionary<NSString *, id> *ref = PXRCorrelationMapRef(
        @"kelivela", kind, @{@"id": identifier}, NO, error);
    if (ref == nil) return nil;
    return @{@"ref": ref};
}

