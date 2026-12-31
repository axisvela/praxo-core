#import "PraxoCorrelationInternal.h"

static BOOL PXRHostAllowedKey(id key) {
    return PXRCorrelationIsString(key) &&
        ([key isEqualToString:@"scopeRef"] || [key isEqualToString:@"correlationRef"] ||
         [key isEqualToString:@"sessionRef"] || [key isEqualToString:@"processRef"]);
}

static NSDictionary<NSString *, NSArray<NSString *> *> *PXRRefFieldTypes(void) {
    return @{
        @"scopeRef": @[@"scope"],
        @"correlationRef": @[@"correlation"],
        @"sessionRef": @[@"session"],
        @"processRef": @[@"process"],
        @"checkpointRef": @[@"checkpoint"],
    };
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartRun(
    id _Nullable parent, NSString *runId, id _Nullable sessionId,
    id _Nullable host, NSError **error) {
    id validatedRun = PXRCorrelationValidID(runId, error);
    if (validatedRun == nil) return nil;
    id hostValue = (host == nil || host == [NSNull null]) ? @{} : host;
    if (!PXRCorrelationIsObject(hostValue)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"host context contains non-host keys");
    }
    for (id key in (NSDictionary *)hostValue) {
        if (!PXRHostAllowedKey(key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"host context contains non-host keys");
        }
    }
    NSDictionary<NSString *, NSArray<NSString *> *> *refTypes = PXRRefFieldTypes();
    NSMutableDictionary<NSString *, id> *hostRefs = [NSMutableDictionary dictionary];
    for (NSString *key in refTypes) {
        id item = ((NSDictionary *)hostValue)[key];
        if (item == nil) continue;
        id validated = PXRCorrelationValidateRefInternal(item, refTypes[key], NO, error);
        if (validated == nil) return nil;
        hostRefs[key] = validated;
    }
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"runId"] = validatedRun;
    BOOL hasParent = parent != nil && parent != [NSNull null];
    if (!hasParent) {
        result[@"rootRunId"] = validatedRun;
        if (sessionId != nil) {
            result[@"sessionId"] = PXRCorrelationCopy(sessionId);
        }
    } else {
        NSDictionary<NSString *, id> *p = PXRCorrelationValidateSnapshotInternal(parent, NO, error);
        if (p == nil) return nil;
        id parentRunValue = p[@"runId"];
        NSString *parentRunId = PXRCorrelationIsString(parentRunValue) ? parentRunValue : nil;
        if (parentRunId == nil) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"parent run has no runId");
        }
        if ([parentRunId isEqualToString:validatedRun]) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"spawn runId must differ from parent runId");
        }
        NSString *rootRunId = p[@"rootRunId"];
        if (!PXRCorrelationIsString(rootRunId) || [rootRunId length] == 0) rootRunId = parentRunId;
        result[@"rootRunId"] = rootRunId;
        result[@"parentRunId"] = parentRunId;
        for (NSString *key in @[@"scopeRef", @"correlationRef", @"processRef", @"sessionRef"]) {
            if (p[key] != nil) result[key] = PXRCorrelationCopy(p[key]);
        }
        if (sessionId == nil) {
            if (p[@"sessionId"] != nil) result[@"sessionId"] = PXRCorrelationCopy(p[@"sessionId"]);
        } else {
            result[@"sessionId"] = PXRCorrelationCopy(sessionId);
        }
    }
    for (NSString *key in @[@"scopeRef", @"correlationRef", @"sessionRef", @"processRef"]) {
        if (hostRefs[key] != nil) result[key] = hostRefs[key];
    }
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartAction(
    id snapshot, NSString *actionId, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    id validatedAction = PXRCorrelationValidID(actionId, error);
    if (validatedAction == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = PXRCorrelationCopy(validated);
    result[@"actionId"] = validatedAction;
    [result removeObjectForKey:@"attemptId"];
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartAttempt(
    id snapshot, NSString *attemptId, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    if (validated[@"actionId"] == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"attempt requires actionId");
    }
    id validatedAttempt = PXRCorrelationValidID(attemptId, error);
    if (validatedAttempt == nil) return nil;
    if (validated[@"attemptId"] != nil &&
        [validated[@"attemptId"] isEqualToString:validatedAttempt]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"attemptId must be fresh per dispatch");
    }
    NSMutableDictionary<NSString *, id> *result = PXRCorrelationCopy(validated);
    result[@"attemptId"] = validatedAttempt;
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAuthorizeRetry(
    id input, NSError **error) {
    if (!PXRCorrelationIsObject(input)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"retry input must be an object");
    }
    NSDictionary<NSString *, id> *data = input;
    id certainty = data[@"effectCertainty"];
    if (!PXRCorrelationIsString(certainty) ||
        !PXRCorrelationArrayContains(@[@"not-started", @"proven-no-effect", @"committed", @"unknown"], certainty)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"unknown effectCertainty");
    }
    for (NSString *key in @[@"idempotent", @"hasIdempotencyKey", @"reconciled", @"effectConfirmedAbsent"]) {
        if (data[key] != nil && !PXRCorrelationIsBool(data[key])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      [key stringByAppendingString:@" must be boolean"]);
        }
    }
    BOOL idempotent = data[@"idempotent"] != nil && [data[@"idempotent"] boolValue];
    BOOL hasKey = data[@"hasIdempotencyKey"] != nil && [data[@"hasIdempotencyKey"] boolValue];
    BOOL reconciled = data[@"reconciled"] != nil && [data[@"reconciled"] boolValue];
    BOOL absent = data[@"effectConfirmedAbsent"] != nil && [data[@"effectConfirmedAbsent"] boolValue];
    BOOL allow = NO;
    NSString *reason = @"unknown-effect-no-idempotency";
    if ([certainty isEqualToString:@"committed"]) {
        reason = @"committed-effect";
    } else if ([certainty isEqualToString:@"not-started"] ||
               [certainty isEqualToString:@"proven-no-effect"]) {
        allow = YES;
        reason = @"no-effect-evidence";
    } else if (reconciled && absent) {
        allow = YES;
        reason = @"reconciled-absent";
    } else if (idempotent && hasKey) {
        allow = YES;
        reason = @"idempotency-key";
    }
    return @{@"allowRetry": [NSNumber numberWithBool:allow], @"reason": reason};
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationResumeRun(
    id previous, NSString *newRunId, id _Nullable checkpointRef,
    id _Nullable relation, id _Nullable hostScopeRef, NSError **error) {
    NSDictionary<NSString *, id> *p = PXRCorrelationValidateSnapshotInternal(previous, NO, error);
    if (p == nil) return nil;
    NSString *oldRunId = p[@"runId"];
    if (!PXRCorrelationIsString(oldRunId)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"previous run has no runId");
    }
    id validatedRun = PXRCorrelationValidID(newRunId, error);
    if (validatedRun == nil) return nil;
    if ([validatedRun isEqualToString:oldRunId]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"resume must mint a new runId");
    }
    NSString *relationText = @"resume-of";
    if (relation != nil) {
        if (!PXRCorrelationIsString(relation) ||
            (![relation isEqualToString:@"resume-of"] && ![relation isEqualToString:@"retry-of"])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"resume relation must be resume-of or retry-of");
        }
        relationText = relation;
    }
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"runId"] = validatedRun;
    result[@"rootRunId"] = validatedRun;
    NSMutableArray *links = [NSMutableArray array];
    NSDictionary *runTarget = @{
        @"source": @"praxo-core", @"type": @"run", @"id": oldRunId,
        @"verified": [NSNumber numberWithBool:YES]
    };
    [links addObject:@{@"type": relationText, @"target": runTarget}];
    if (checkpointRef != nil) {
        id cref = PXRCorrelationValidateRefInternal(checkpointRef, @[@"checkpoint"], NO, error);
        if (cref == nil) return nil;
        result[@"checkpointRef"] = cref;
        [links addObject:@{@"type": relationText, @"target": PXRCorrelationCopy(cref)}];
    }
    for (NSString *key in @[@"sessionId", @"correlationRef", @"processRef"]) {
        if (p[key] != nil) result[key] = PXRCorrelationCopy(p[key]);
    }
    if (hostScopeRef != nil) {
        id scope = PXRCorrelationValidateRefInternal(hostScopeRef, @[@"scope"], NO, error);
        if (scope == nil) return nil;
        result[@"scopeRef"] = scope;
    }
    result[@"causalLinks"] = links;
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAddCausalLink(
    id snapshot, id link, BOOL untrusted, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    id item = PXRCorrelationValidateLinkInternal(link, untrusted, error);
    if (item == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = PXRCorrelationCopy(validated);
    NSMutableArray *links = [NSMutableArray array];
    for (id existing in validated[@"causalLinks"] ?: @[]) {
        if ([PXRCorrelationLinkKey(existing) isEqualToString:PXRCorrelationLinkKey(item)]) {
            return PXRCorrelationValidateSnapshotInternal(result, NO, error);
        }
        [links addObject:PXRCorrelationCopy(existing)];
    }
    if (links.count >= 16) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"causalLinks limit reached");
    }
    [links addObject:item];
    result[@"causalLinks"] = links;
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAddDomainRef(
    id snapshot, id ref, BOOL untrusted, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    id item = PXRCorrelationValidateRefInternal(ref, nil, untrusted, error);
    if (item == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = PXRCorrelationCopy(validated);
    NSMutableArray *refs = [NSMutableArray array];
    BOOL replaced = NO;
    for (id existing in validated[@"domainRefs"] ?: @[]) {
        NSMutableDictionary<NSString *, id> *copy = PXRCorrelationCopy(existing);
        if ([PXRCorrelationRefKey(existing) isEqualToString:PXRCorrelationRefKey(item)]) {
            BOOL left = [existing[@"verified"] boolValue];
            BOOL right = [item[@"verified"] boolValue];
            copy[@"verified"] = [NSNumber numberWithBool:(left && right)];
            replaced = YES;
        }
        [refs addObject:copy];
    }
    if (replaced) {
        result[@"domainRefs"] = refs;
        return PXRCorrelationValidateSnapshotInternal(result, NO, error);
    }
    if (refs.count >= 32) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"domainRefs limit reached");
    }
    [refs addObject:item];
    result[@"domainRefs"] = refs;
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationResolveContext(
    id _Nullable explicitContext, id _Nullable ambient, BOOL untrustedExplicit,
    NSError **error) {
    BOOL hasExplicit = explicitContext != nil && explicitContext != [NSNull null];
    BOOL hasAmbient = ambient != nil && ambient != [NSNull null];
    if (!hasExplicit && !hasAmbient) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"no context provided");
    }
    NSDictionary<NSString *, id> *a = nil;
    NSDictionary<NSString *, id> *e = nil;
    if (hasAmbient) {
        a = PXRCorrelationValidateSnapshotInternal(ambient, NO, error);
        if (a == nil) return nil;
    }
    if (hasExplicit) {
        e = PXRCorrelationValidateSnapshotInternal(explicitContext, untrustedExplicit, error);
        if (e == nil) return nil;
    }
    if (e == nil) return PXRCorrelationCopy(a);
    if (a == nil) return PXRCorrelationCopy(e);
    for (NSString *key in @[@"runId", @"rootRunId", @"sessionId", @"parentRunId"]) {
        if (a[key] != nil && e[key] != nil && ![a[key] isEqualToString:e[key]]) {
            return PXRCorrelationFail(error, PXRCorrelationConflictErrorCode,
                                      [@"explicit and ambient disagree on " stringByAppendingString:key]);
        }
    }
    NSArray<NSString *> *refKeys = @[@"scopeRef", @"correlationRef", @"sessionRef",
                                     @"processRef", @"checkpointRef"];
    for (NSString *key in refKeys) {
        if (a[key] != nil && e[key] != nil && !PXRCorrelationRefEqual(a[key], e[key])) {
            return PXRCorrelationFail(error, PXRCorrelationConflictErrorCode,
                                      [@"explicit and ambient disagree on " stringByAppendingString:key]);
        }
    }
    NSMutableDictionary<NSString *, id> *merged = PXRCorrelationCopy(a);
    for (NSString *key in @[@"runId", @"rootRunId", @"sessionId", @"parentRunId"]) {
        if (merged[key] == nil && e[key] != nil) merged[key] = PXRCorrelationCopy(e[key]);
    }
    for (NSString *key in @[@"actionId", @"attemptId"]) {
        if (e[key] != nil) merged[key] = PXRCorrelationCopy(e[key]);
    }
    for (NSString *key in refKeys) {
        if (a[key] != nil && e[key] != nil) {
            NSMutableDictionary<NSString *, id> *pair = PXRCorrelationCopy(e[key]);
            BOOL left = [a[key][@"verified"] boolValue];
            BOOL right = [e[key][@"verified"] boolValue];
            pair[@"verified"] = [NSNumber numberWithBool:(left && right)];
            merged[key] = pair;
        } else if (e[key] != nil) {
            merged[key] = PXRCorrelationCopy(e[key]);
        }
    }
    NSMutableArray *domain = [NSMutableArray array];
    for (id item in a[@"domainRefs"] ?: @[]) [domain addObject:PXRCorrelationCopy(item)];
    for (id item in e[@"domainRefs"] ?: @[]) {
        BOOL found = NO;
        for (NSUInteger i = 0; i < domain.count; i++) {
            if ([PXRCorrelationRefKey(domain[i]) isEqualToString:PXRCorrelationRefKey(item)]) {
                NSMutableDictionary<NSString *, id> *existing = PXRCorrelationCopy(domain[i]);
                BOOL left = [existing[@"verified"] boolValue];
                BOOL right = [item[@"verified"] boolValue];
                existing[@"verified"] = [NSNumber numberWithBool:(left || right)];
                domain[i] = existing;
                found = YES;
                break;
            }
        }
        if (!found) [domain addObject:PXRCorrelationCopy(item)];
    }
    if (domain.count > 0) merged[@"domainRefs"] = domain;
    NSMutableArray *links = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *linkIndexes = [NSMutableDictionary dictionary];
    for (NSDictionary *source in @[a, e]) {
        for (id link in source[@"causalLinks"] ?: @[]) {
            NSString *key = PXRCorrelationLinkKey(link);
            NSNumber *index = linkIndexes[key];
            if (index != nil) {
                links[[index unsignedIntegerValue]] = PXRCorrelationCopy(link);
            } else {
                linkIndexes[key] = [NSNumber numberWithUnsignedInteger:links.count];
                [links addObject:PXRCorrelationCopy(link)];
            }
        }
    }
    if (links.count > 0) merged[@"causalLinks"] = links;
    return PXRCorrelationValidateSnapshotInternal(merged, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationProject(
    id snapshot, BOOL includeScopeRef, BOOL includeDomainRefs, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"specVersion"] = PXRCorrelationSpecVersion;
    for (NSString *key in @[@"runId", @"rootRunId", @"parentRunId", @"actionId", @"attemptId", @"sessionId"]) {
        if (validated[key] != nil) result[key] = PXRCorrelationCopy(validated[key]);
    }
    for (NSString *key in @[@"correlationRef", @"sessionRef", @"processRef", @"checkpointRef"]) {
        if (validated[key] != nil) result[key] = PXRCorrelationProjectRefInternal(validated[key]);
    }
    if (includeScopeRef && validated[@"scopeRef"] != nil) {
        result[@"scopeRef"] = PXRCorrelationProjectRefInternal(validated[@"scopeRef"]);
    }
    if (includeDomainRefs && validated[@"domainRefs"] != nil) {
        NSMutableArray *refs = [NSMutableArray array];
        for (id item in validated[@"domainRefs"]) {
            [refs addObject:PXRCorrelationProjectRefInternal(item)];
        }
        result[@"domainRefs"] = refs;
    }
    if (validated[@"causalLinks"] != nil) {
        NSMutableArray *links = [NSMutableArray array];
        for (NSDictionary *link in validated[@"causalLinks"]) {
            [links addObject:@{
                @"type": link[@"type"],
                @"target": PXRCorrelationProjectRefInternal(link[@"target"])
            }];
        }
        result[@"causalLinks"] = links;
    }
    return result;
}

