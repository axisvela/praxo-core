#import "PraxoCorrelationInternal.h"

static NSSet<NSString *> *PXREnvelopeKeys(void) {
    return [NSSet setWithArray:@[
        @"kind", @"version", @"runId", @"rootRunId", @"sessionId",
        @"correlationRef", @"sessionRef", @"processRef", @"checkpointRef",
        @"domainRefs", @"causalLinks"
    ]];
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeEnvelope(
    id snapshot, NSError **error) {
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, NO, error);
    if (validated == nil) return nil;
    if (validated[@"runId"] == nil || validated[@"rootRunId"] == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"propagated snapshot requires runId and rootRunId");
    }
    NSMutableDictionary<NSString *, id> *envelope = [NSMutableDictionary dictionary];
    envelope[@"kind"] = PXRCorrelationPropagationKind;
    envelope[@"version"] = PXRCorrelationPropagationVersion;
    envelope[@"runId"] = validated[@"runId"];
    envelope[@"rootRunId"] = validated[@"rootRunId"];
    if (validated[@"sessionId"] != nil) envelope[@"sessionId"] = validated[@"sessionId"];
    for (NSString *key in @[@"correlationRef", @"sessionRef", @"processRef", @"checkpointRef"]) {
        if (validated[key] != nil) envelope[key] = PXRCorrelationProjectRefInternal(validated[key]);
    }
    if (validated[@"domainRefs"] != nil) {
        NSArray *items = validated[@"domainRefs"];
        if (items.count > 8) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"domainRefs exceeds propagation limit");
        }
        NSMutableArray *refs = [NSMutableArray array];
        for (id item in items) [refs addObject:PXRCorrelationProjectRefInternal(item)];
        envelope[@"domainRefs"] = refs;
    }
    if (validated[@"causalLinks"] != nil) {
        NSArray *items = validated[@"causalLinks"];
        if (items.count > 8) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"causalLinks exceeds propagation limit");
        }
        NSMutableArray *links = [NSMutableArray array];
        for (NSDictionary *link in items) {
            [links addObject:@{
                @"type": link[@"type"],
                @"target": PXRCorrelationProjectRefInternal(link[@"target"])
            }];
        }
        envelope[@"causalLinks"] = links;
    }
    if (PXRCorrelationByteLength(envelope) > 4096) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"envelope exceeds byte budget");
    }
    return envelope;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeEnvelope(
    id value, NSError **error) {
    if (!PXRCorrelationIsObject(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"envelope must be an object");
    }
    NSDictionary<NSString *, id> *envelope = value;
    NSSet<NSString *> *allowed = PXREnvelopeKeys();
    for (id key in envelope) {
        if (!PXRCorrelationSetContains(allowed, key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"envelope contains unknown fields");
        }
    }
    if (!PXRCorrelationIsString(envelope[@"kind"]) ||
        ![envelope[@"kind"] isEqualToString:PXRCorrelationPropagationKind] ||
        !PXRCorrelationIsString(envelope[@"version"]) ||
        ![envelope[@"version"] isEqualToString:PXRCorrelationPropagationVersion]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"envelope kind or version mismatch");
    }
    if (PXRCorrelationByteLength(envelope) > 4096) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"envelope exceeds byte budget");
    }
    NSMutableDictionary<NSString *, id> *snapshot = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"runId", @"rootRunId", @"sessionId"]) {
        if (envelope[key] != nil) snapshot[key] = PXRCorrelationCopy(envelope[key]);
    }
    if (snapshot[@"runId"] == nil || snapshot[@"rootRunId"] == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"envelope requires runId and rootRunId");
    }
    for (NSString *key in @[@"correlationRef", @"sessionRef", @"processRef", @"checkpointRef"]) {
        if (envelope[key] != nil) snapshot[key] = PXRCorrelationCopy(envelope[key]);
    }
    for (NSString *key in @[@"domainRefs", @"causalLinks"]) {
        if (envelope[key] == nil) continue;
        id items = envelope[key];
        NSUInteger limit = [key isEqualToString:@"domainRefs"] ? 8 : 8;
        if (![items isKindOfClass:[NSArray class]] || [(NSArray *)items count] > limit) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      [@"envelope " stringByAppendingString:key]);
        }
        snapshot[key] = PXRCorrelationCopy(items);
    }
    NSDictionary<NSString *, id> *validated = PXRCorrelationValidateSnapshotInternal(snapshot, YES, error);
    if (validated == nil) return nil;
    NSMutableDictionary<NSString *, id> *result = PXRCorrelationCopy(validated);
    for (NSString *key in @[@"correlationRef", @"sessionRef", @"processRef", @"checkpointRef"]) {
        if (result[key] != nil) result[key][@"verified"] = [NSNumber numberWithBool:NO];
    }
    for (NSMutableDictionary<NSString *, id> *ref in result[@"domainRefs"] ?: @[]) {
        ref[@"verified"] = [NSNumber numberWithBool:NO];
    }
    for (NSMutableDictionary<NSString *, id> *link in result[@"causalLinks"] ?: @[]) {
        link[@"target"][@"verified"] = [NSNumber numberWithBool:NO];
    }
    return result;
}

NSString * _Nullable PXRCorrelationEncodeWorker(id snapshot, NSError **error) {
    NSDictionary<NSString *, id> *envelope = PXRCorrelationEncodeEnvelope(snapshot, error);
    if (envelope == nil) return nil;
    NSString *encoded = PXRCorrelationCanonicalJSON(envelope);
    if ([encoded lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 4096) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"worker envelope exceeds byte budget");
    }
    return encoded;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeWorker(
    id payload, NSError **error) {
    if (!PXRCorrelationIsString(payload)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"worker payload must be a JSON string");
    }
    NSString *text = payload;
    if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 4096) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"worker envelope exceeds byte budget");
    }
    id parsed = nil;
    NSError *jsonError = nil;
    if (!PXRParseJSONText(text, &parsed, &jsonError)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"worker payload is not valid JSON");
    }
    return PXRCorrelationDecodeEnvelope(parsed, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeMCPMeta(
    id snapshot, NSError **error) {
    NSDictionary<NSString *, id> *envelope = PXRCorrelationEncodeEnvelope(snapshot, error);
    if (envelope == nil) return nil;
    return @{PXRCorrelationMCPMetaKey: envelope};
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeMCPMeta(
    id meta, NSError **error) {
    if (!PXRCorrelationIsObject(meta)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"MCP _meta must be an object");
    }
    id entry = ((NSDictionary *)meta)[PXRCorrelationMCPMetaKey];
    if (entry == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"MCP _meta missing correlation entry");
    }
    return PXRCorrelationDecodeEnvelope(entry, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptContext(
    id incoming, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error) {
    NSDictionary<NSString *, id> *validatedIncoming =
        PXRCorrelationValidateSnapshotInternal(incoming, YES, error);
    if (validatedIncoming == nil) return nil;
    NSString *incomingRun = validatedIncoming[@"runId"];
    if (!PXRCorrelationIsString(incomingRun)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"propagated context has no runId");
    }
    id validatedLocal = PXRCorrelationValidID(localRunId, error);
    if (validatedLocal == nil) return nil;
    if ([validatedLocal isEqualToString:incomingRun]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"adopted runId must differ from propagated runId");
    }
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"runId"] = validatedLocal;
    result[@"rootRunId"] = validatedLocal;
    if (sessionId != nil && sessionId != [NSNull null]) {
        result[@"sessionId"] = PXRCorrelationCopy(sessionId);
    } else if (validatedIncoming[@"sessionId"] != nil) {
        result[@"sessionId"] = PXRCorrelationCopy(validatedIncoming[@"sessionId"]);
    }
    for (NSString *key in @[@"correlationRef", @"sessionRef", @"processRef", @"checkpointRef"]) {
        if (validatedIncoming[key] != nil) {
            NSMutableDictionary<NSString *, id> *copied = PXRCorrelationCopy(
                PXRCorrelationProjectRefInternal(validatedIncoming[key]));
            copied[@"verified"] = [NSNumber numberWithBool:NO];
            result[key] = copied;
        }
    }
    if (hostScopeRef != nil && hostScopeRef != [NSNull null]) {
        id scope = PXRCorrelationValidateRefInternal(hostScopeRef, @[@"scope"], NO, error);
        if (scope == nil) return nil;
        result[@"scopeRef"] = scope;
    }
    if (validatedIncoming[@"domainRefs"] != nil) {
        NSMutableArray *refs = [NSMutableArray array];
        NSUInteger count = 0;
        for (id item in validatedIncoming[@"domainRefs"]) {
            if (count >= 8) break;
            NSMutableDictionary<NSString *, id> *copied = PXRCorrelationCopy(
                PXRCorrelationProjectRefInternal(item));
            copied[@"verified"] = [NSNumber numberWithBool:NO];
            [refs addObject:copied];
            count++;
        }
        result[@"domainRefs"] = refs;
    }
    NSMutableArray *links = [NSMutableArray array];
    for (NSDictionary *link in validatedIncoming[@"causalLinks"] ?: @[]) {
        NSMutableDictionary<NSString *, id> *target = PXRCorrelationCopy(
            PXRCorrelationProjectRefInternal(link[@"target"]));
        target[@"verified"] = [NSNumber numberWithBool:NO];
        [links addObject:@{@"type": link[@"type"], @"target": target}];
    }
    NSDictionary *newLink = @{
        @"type": @"links-run",
        @"target": @{
            @"source": @"praxo-core", @"type": @"run", @"id": incomingRun,
            @"verified": [NSNumber numberWithBool:NO]
        }
    };
    BOOL duplicate = NO;
    for (id existing in links) {
        if ([PXRCorrelationLinkKey(existing) isEqualToString:PXRCorrelationLinkKey(newLink)]) {
            duplicate = YES;
            break;
        }
    }
    if (!duplicate) [links addObject:newLink];
    if (links.count > 0) {
        if (links.count > 16) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"adopted causalLinks exceed snapshot limit");
        }
        result[@"causalLinks"] = links;
    }
    return PXRCorrelationValidateSnapshotInternal(result, NO, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptWorkerContext(
    id payload, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error) {
    NSDictionary<NSString *, id> *incoming = PXRCorrelationDecodeWorker(payload, error);
    if (incoming == nil) return nil;
    return PXRCorrelationAdoptContext(incoming, localRunId, sessionId, hostScopeRef, error);
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptMCPContext(
    id meta, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error) {
    NSDictionary<NSString *, id> *incoming = PXRCorrelationDecodeMCPMeta(meta, error);
    if (incoming == nil) return nil;
    return PXRCorrelationAdoptContext(incoming, localRunId, sessionId, hostScopeRef, error);
}

