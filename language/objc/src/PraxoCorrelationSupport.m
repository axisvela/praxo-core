#import "PraxoCorrelationInternal.h"

NSString *const PXRCorrelationSpecVersion = @"0.5.0";
NSString *const PXRCorrelationProfileName = @"execution-correlation";
NSString *const PXRCorrelationPropagationVersion = @"0.5.0";
NSString *const PXRCorrelationPropagationKind = @"praxo/correlation";
NSString *const PXRCorrelationMCPMetaKey = @"praxo.correlation/0.5.0";
NSString *const PXRCorrelationInvalidErrorCode = @"AGENT_CORRELATION_INVALID";
NSString *const PXRCorrelationConflictErrorCode = @"AGENT_CORRELATION_CONFLICT";

void PXRCorrelationReport(NSError **error, NSString *code, NSString *message) {
    if (error != NULL) {
        *error = PXRCoreError(code, message);
    }
}

id _Nullable PXRCorrelationFail(NSError **error, NSString *code, NSString *message) {
    PXRCorrelationReport(error, code, message);
    return nil;
}

BOOL PXRCorrelationHasControl(NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 32 || c == 127) {
            return YES;
        }
    }
    return NO;
}

NSString *PXRCorrelationTrim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

BOOL PXRCorrelationIsObject(id value) {
    return value != nil && [value isKindOfClass:[NSDictionary class]];
}

BOOL PXRCorrelationIsString(id value) {
    return value != nil && [value isKindOfClass:[NSString class]];
}

BOOL PXRCorrelationIsBool(id value) {
    return value != nil && PXRIsBooleanValue(value);
}

BOOL PXRCorrelationArrayContains(NSArray *array, id value) {
    for (id item in array) {
        if ([item isEqual:value]) return YES;
    }
    return NO;
}

BOOL PXRCorrelationSetContains(NSSet *set, id value) {
    return [set member:value] != nil;
}

BOOL PXRCorrelationMatchesSource(NSString *text) {
    if (text.length < 1 || text.length > 64) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL alpha = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if (i == 0) {
            if (!alpha) return NO;
        } else if (!(alpha || c == '.' || c == '_' || c == '-')) {
            return NO;
        }
    }
    return YES;
}

BOOL PXRCorrelationMatchesRefType(NSString *text) {
    if (text.length < 1 || text.length > 64) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9');
        if (i == 0) {
            if (!(c >= 'a' && c <= 'z')) return NO;
        } else if (!ok) {
            return NO;
        }
    }
    return YES;
}

BOOL PXRCorrelationMatchesId(NSString *text) {
    if (text.length < 1 || text.length > 128) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '.' || c == '_' || c == ':' || c == '-';
        if (!ok) return NO;
    }
    return YES;
}

id _Nullable PXRCorrelationValidID(id value, NSError **error) {
    if (!PXRCorrelationIsString(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"id must be a non-empty trimmed string");
    }
    NSString *text = value;
    if (text.length == 0 || ![text isEqualToString:PXRCorrelationTrim(text)]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"id must be a non-empty trimmed string");
    }
    if (text.length > 128 || PXRCorrelationHasControl(text)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"id exceeds length or contains control characters");
    }
    if (!PXRCorrelationMatchesId(text)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"id format rejected");
    }
    return [text copy];
}

static NSArray<NSString *> *PXRCorrelationRefTypes(void) {
    static NSArray<NSString *> *types = nil;
    if (types == nil) {
        types = @[
            @"scope", @"correlation", @"session", @"process", @"checkpoint", @"run",
            @"event", @"namespace", @"registryAgent", @"principal", @"instance",
            @"policyEvaluation", @"policyDecision", @"approval", @"grant",
            @"humanDecision", @"effect", @"receipt", @"operation", @"twin",
            @"assertion", @"snapshot", @"sandbox", @"external"
        ];
    }
    return types;
}

static NSArray<NSString *> *PXRCorrelationEdgeAllowed(NSString *edge) {
    NSDictionary<NSString *, NSArray<NSString *> *> *edges = @{
        @"triggered-by": @[@"event", @"operation", @"process"],
        @"retry-of": @[@"run", @"operation"],
        @"resume-of": @[@"run", @"checkpoint"],
        @"compensates": @[@"effect", @"operation"],
        @"authorized-by": @[@"policyDecision"],
        @"approved-by": @[@"approval"],
        @"human-decided-by": @[@"humanDecision"],
        @"evaluated-by": @[@"policyEvaluation"],
        @"observes": @[@"effect", @"receipt", @"assertion"],
        @"links-run": @[@"run"],
    };
    return edges[edge];
}

id _Nullable PXRCorrelationValidateRefInternal(id value,
    NSArray<NSString *> * _Nullable expectedTypes, BOOL untrusted, NSError **error) {
    if (!PXRCorrelationIsObject(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ref must be an object");
    }
    NSDictionary<NSString *, id> *ref = value;
    NSSet<NSString *> *allowed = [NSSet setWithArray:@[
        @"source", @"type", @"id", @"version", @"verified"
    ]];
    for (id key in ref) {
        if (!PXRCorrelationSetContains(allowed, key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"ref contains unknown fields");
        }
    }
    id source = ref[@"source"];
    if (!PXRCorrelationIsString(source) || !PXRCorrelationMatchesSource(source)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ref source invalid");
    }
    id type = ref[@"type"];
    if (!PXRCorrelationIsString(type) ||
        !PXRCorrelationArrayContains(PXRCorrelationRefTypes(), type) ||
        !PXRCorrelationMatchesRefType(type)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ref type not in frozen enum");
    }
    if (expectedTypes != nil && !PXRCorrelationArrayContains(expectedTypes, type)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ref type not allowed for this field or edge");
    }
    id identifier = ref[@"id"];
    if (!PXRCorrelationIsString(identifier) || [identifier length] == 0 ||
        ![identifier isEqualToString:PXRCorrelationTrim(identifier)] ||
        [identifier length] > 256 || PXRCorrelationHasControl(identifier)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"ref id invalid");
    }
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    result[@"source"] = source;
    result[@"type"] = type;
    result[@"id"] = identifier;
    if (ref[@"version"] != nil) {
        id version = ref[@"version"];
        if (!PXRCorrelationIsString(version) || [version length] == 0 ||
            [version length] > 64 || PXRCorrelationHasControl(version)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"ref version invalid");
        }
        result[@"version"] = version;
    }
    BOOL verified = NO;
    if (ref[@"verified"] != nil) {
        if (!PXRCorrelationIsBool(ref[@"verified"])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"ref verified must be a boolean");
        }
        verified = [ref[@"verified"] boolValue];
    }
    result[@"verified"] = [NSNumber numberWithBool:(untrusted ? NO : verified)];
    return result;
}

id _Nullable PXRCorrelationValidateRef(id value,
    NSArray<NSString *> * _Nullable expectedTypes, BOOL untrusted, NSError **error) {
    return PXRCorrelationValidateRefInternal(value, expectedTypes, untrusted, error);
}

id _Nullable PXRCorrelationValidateLinkInternal(id value, BOOL untrusted,
    NSError **error) {
    if (!PXRCorrelationIsObject(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"causal link must have exactly type and target");
    }
    NSDictionary<NSString *, id> *link = value;
    if (link.count != 2 || link[@"type"] == nil || link[@"target"] == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"causal link must have exactly type and target");
    }
    id type = link[@"type"];
    if (!PXRCorrelationIsString(type) || PXRCorrelationEdgeAllowed(type) == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"causal edge type not in frozen enum");
    }
    id target = PXRCorrelationValidateRefInternal(link[@"target"],
        PXRCorrelationEdgeAllowed(type), untrusted, error);
    if (target == nil) return nil;
    return @{@"type": type, @"target": target};
}

id _Nullable PXRCorrelationValidateCausalLink(id value, BOOL untrusted,
    NSError **error) {
    return PXRCorrelationValidateLinkInternal(value, untrusted, error);
}

NSString *PXRCorrelationRefKey(id ref) {
    if (!PXRCorrelationIsObject(ref)) return @"";
    NSDictionary<NSString *, id> *dict = ref;
    NSString *source = PXRCorrelationIsString(dict[@"source"]) ? dict[@"source"] : @"";
    NSString *type = PXRCorrelationIsString(dict[@"type"]) ? dict[@"type"] : @"";
    NSString *identifier = PXRCorrelationIsString(dict[@"id"]) ? dict[@"id"] : @"";
    NSString *version = PXRCorrelationIsString(dict[@"version"]) ? dict[@"version"] : @"\x00";
    return [NSString stringWithFormat:@"%@\x1f%@\x1f%@\x1f%@", source, type, identifier, version];
}

NSString *PXRCorrelationLinkKey(id link) {
    if (!PXRCorrelationIsObject(link)) return @"";
    NSDictionary<NSString *, id> *dict = link;
    NSString *type = PXRCorrelationIsString(dict[@"type"]) ? dict[@"type"] : @"";
    return [NSString stringWithFormat:@"%@\x1e%@", type,
            PXRCorrelationRefKey(dict[@"target"])];
}

BOOL PXRCorrelationRefEqual(id left, id right) {
    return [PXRCorrelationRefKey(left) isEqualToString:PXRCorrelationRefKey(right)];
}

NSDictionary<NSString *, id> *PXRCorrelationProjectRefInternal(id ref) {
    if (!PXRCorrelationIsObject(ref)) return @{};
    NSDictionary<NSString *, id> *dict = ref;
    NSMutableDictionary<NSString *, id> *out = [NSMutableDictionary dictionary];
    if (PXRCorrelationIsString(dict[@"source"])) out[@"source"] = dict[@"source"];
    if (PXRCorrelationIsString(dict[@"type"])) out[@"type"] = dict[@"type"];
    if (PXRCorrelationIsString(dict[@"id"])) out[@"id"] = dict[@"id"];
    if (PXRCorrelationIsString(dict[@"version"])) out[@"version"] = dict[@"version"];
    return out;
}

id PXRCorrelationCopy(id value) {
    if (value == nil || value == [NSNull null]) return [NSNull null];
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *copy = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)value) {
            copy[key] = PXRCorrelationCopy(((NSDictionary *)value)[key]);
        }
        return copy;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *copy = [NSMutableArray array];
        for (id item in (NSArray *)value) {
            [copy addObject:PXRCorrelationCopy(item)];
        }
        return copy;
    }
    return [value copy];
}

static void PXRAppendASCII(NSMutableData *data, const char *text) {
    [data appendBytes:text length:strlen(text)];
}

static void PXRAppendEscaped(NSMutableData *data, NSString *text) {
    PXRAppendASCII(data, "\"");
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    const unsigned char *bytes = utf8.bytes;
    for (NSUInteger i = 0; i < utf8.length; i++) {
        unsigned char b = bytes[i];
        switch (b) {
            case '"': PXRAppendASCII(data, "\\\""); break;
            case '\\': PXRAppendASCII(data, "\\\\"); break;
            case '\b': PXRAppendASCII(data, "\\b"); break;
            case '\f': PXRAppendASCII(data, "\\f"); break;
            case '\n': PXRAppendASCII(data, "\\n"); break;
            case '\r': PXRAppendASCII(data, "\\r"); break;
            case '\t': PXRAppendASCII(data, "\\t"); break;
            default:
                if (b < 0x20) {
                    char buf[7];
                    snprintf(buf, sizeof(buf), "\\u%04x", (unsigned)b);
                    PXRAppendASCII(data, buf);
                } else {
                    [data appendBytes:&b length:1];
                }
                break;
        }
    }
    PXRAppendASCII(data, "\"");
}

static void PXRCanonicalAppend(NSMutableData *data, id value) {
    if (value == nil || value == [NSNull null]) {
        PXRAppendASCII(data, "null");
        return;
    }
    if (PXRIsBooleanValue(value)) {
        PXRAppendASCII(data, [value boolValue] ? "true" : "false");
        return;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        PXRAppendASCII(data, [[(NSNumber *)value stringValue] UTF8String]);
        return;
    }
    if ([value isKindOfClass:[NSString class]]) {
        PXRAppendEscaped(data, value);
        return;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        PXRAppendASCII(data, "[");
        BOOL first = YES;
        for (id item in (NSArray *)value) {
            if (!first) PXRAppendASCII(data, ",");
            first = NO;
            PXRCanonicalAppend(data, item);
        }
        PXRAppendASCII(data, "]");
        return;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = value;
        NSArray *keys = [[dict allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            return [(NSString *)a compare:(NSString *)b];
        }];
        PXRAppendASCII(data, "{");
        BOOL first = YES;
        for (id key in keys) {
            if (!first) PXRAppendASCII(data, ",");
            first = NO;
            PXRAppendEscaped(data, PXRCorrelationIsString(key) ? key : [key description]);
            PXRAppendASCII(data, ":");
            PXRCanonicalAppend(data, dict[key]);
        }
        PXRAppendASCII(data, "}");
    }
}

NSString *PXRCorrelationCanonicalJSON(id value) {
    NSMutableData *data = [NSMutableData data];
    PXRCanonicalAppend(data, value);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

NSUInteger PXRCorrelationByteLength(id value) {
    return [PXRCorrelationCanonicalJSON(value) lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

NSMutableDictionary<NSString *, id> *PXRCorrelationMutableDictionary(void) {
    return [NSMutableDictionary dictionary];
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateSnapshotInternal(
    id value, BOOL untrusted, NSError **error) {
    if (!PXRCorrelationIsObject(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"snapshot must be an object");
    }
    NSDictionary<NSString *, id> *snapshot = value;
    NSSet<NSString *> *fields = [NSSet setWithArray:@[
        @"runId", @"rootRunId", @"parentRunId", @"actionId", @"attemptId",
        @"sessionId", @"scopeRef", @"correlationRef", @"sessionRef",
        @"processRef", @"checkpointRef", @"domainRefs", @"causalLinks"
    ]];
    for (id key in snapshot) {
        if (!PXRCorrelationSetContains(fields, key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"snapshot contains unknown fields");
        }
    }
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    NSArray<NSString *> *stringFields = @[
        @"runId", @"rootRunId", @"parentRunId", @"actionId", @"attemptId", @"sessionId"
    ];
    for (NSString *key in stringFields) {
        id item = snapshot[key];
        if (item == nil) continue;
        if ([key isEqualToString:@"sessionId"]) {
            if (!PXRCorrelationIsString(item) || [item length] == 0 ||
                [item length] > 128 ||
                ![item isEqualToString:PXRCorrelationTrim(item)] ||
                PXRCorrelationHasControl(item)) {
                return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                          @"sessionId invalid");
            }
            result[key] = item;
        } else {
            id validated = PXRCorrelationValidID(item, error);
            if (validated == nil) return nil;
            result[key] = validated;
        }
    }
    if (result[@"runId"] != nil && result[@"parentRunId"] != nil &&
        [result[@"runId"] isEqualToString:result[@"parentRunId"]]) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"run cannot be its own parent");
    }
    NSDictionary<NSString *, NSArray<NSString *> *> *refFields = @{
        @"scopeRef": @[@"scope"],
        @"correlationRef": @[@"correlation"],
        @"sessionRef": @[@"session"],
        @"processRef": @[@"process"],
        @"checkpointRef": @[@"checkpoint"],
    };
    for (NSString *key in refFields) {
        id item = snapshot[key];
        if (item == nil) continue;
        if (item == [NSNull null]) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      [key stringByAppendingString:@" must be omitted when absent, not null"]);
        }
        id validated = PXRCorrelationValidateRefInternal(item, refFields[key], untrusted, error);
        if (validated == nil) return nil;
        result[key] = validated;
    }
    if (snapshot[@"domainRefs"] != nil) {
        id raw = snapshot[@"domainRefs"];
        if (![raw isKindOfClass:[NSArray class]] || [(NSArray *)raw count] > 32) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"domainRefs exceeds limit");
        }
        NSMutableArray *merged = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (id item in (NSArray *)raw) {
            id validated = PXRCorrelationValidateRefInternal(item, nil, untrusted, error);
            if (validated == nil) return nil;
            NSString *key = PXRCorrelationRefKey(validated);
            if (!PXRCorrelationSetContains(seen, key)) {
                [seen addObject:key];
                [merged addObject:validated];
            }
        }
        if (merged.count > 0) result[@"domainRefs"] = merged;
    }
    if (snapshot[@"causalLinks"] != nil) {
        id raw = snapshot[@"causalLinks"];
        if (![raw isKindOfClass:[NSArray class]] || [(NSArray *)raw count] > 16) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"causalLinks exceeds limit");
        }
        NSMutableArray *merged = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (id item in (NSArray *)raw) {
            id validated = PXRCorrelationValidateLinkInternal(item, untrusted, error);
            if (validated == nil) return nil;
            NSString *key = PXRCorrelationLinkKey(validated);
            if (!PXRCorrelationSetContains(seen, key)) {
                [seen addObject:key];
                [merged addObject:validated];
            }
        }
        if (merged.count > 0) result[@"causalLinks"] = merged;
    }
    if (PXRCorrelationByteLength(result) > 4096) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"snapshot exceeds byte budget");
    }
    return result;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateSnapshot(
    id value, BOOL untrusted, NSError **error) {
    return PXRCorrelationValidateSnapshotInternal(value, untrusted, error);
}

