#import "PraxoCorrelationInternal.h"

static BOOL PXRIsLowerHex(unichar c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
}

static BOOL PXRZeroHex(NSString *text) {
    if (text.length == 0) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        if ([text characterAtIndex:i] != '0') return NO;
    }
    return YES;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateTraceParent(
    id value, NSError **error) {
    if (!PXRCorrelationIsString(value) || [(NSString *)value length] > 55) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"traceparent must be a string of at most 55 characters");
    }
    NSString *text = value;
    if (text.length != 55 || [text characterAtIndex:2] != '-' ||
        [text characterAtIndex:35] != '-' || [text characterAtIndex:52] != '-' ||
        [text characterAtIndex:0] != '0' || [text characterAtIndex:1] != '0') {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"traceparent must be strict lowercase version 00");
    }
    for (NSUInteger i = 0; i < text.length; i++) {
        if (i == 2 || i == 35 || i == 52) continue;
        if (!PXRIsLowerHex([text characterAtIndex:i])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"traceparent must be strict lowercase version 00");
        }
    }
    NSString *traceId = [text substringWithRange:NSMakeRange(3, 32)];
    NSString *spanId = [text substringWithRange:NSMakeRange(36, 16)];
    NSString *flags = [text substringWithRange:NSMakeRange(53, 2)];
    if (PXRZeroHex(traceId) || PXRZeroHex(spanId)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"traceparent ids must not be all zero");
    }
    unsigned int flagValue = 0;
    for (NSUInteger i = 0; i < flags.length; i++) {
        unichar c = [flags characterAtIndex:i];
        flagValue <<= 4;
        if (c >= '0' && c <= '9') flagValue += (unsigned)(c - '0');
        else flagValue += (unsigned)(c - 'a' + 10);
    }
    return @{
        @"version": @"00", @"traceId": traceId, @"spanId": spanId,
        @"flags": flags,
        @"sampled": [NSNumber numberWithBool:((flagValue & 1) == 1)]
    };
}

NSString * _Nullable PXRCorrelationFormatTraceParent(
    id traceId, id spanId, id flags, NSError **error) {
    if (!PXRCorrelationIsString(traceId) || [(NSString *)traceId length] != 32 ||
        PXRZeroHex(traceId)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"trace-id must be 32 lowercase hex characters");
    }
    if (!PXRCorrelationIsString(spanId) || [(NSString *)spanId length] != 16 ||
        PXRZeroHex(spanId)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"span-id must be 16 lowercase hex characters");
    }
    if (!PXRCorrelationIsString(flags) || [(NSString *)flags length] != 2) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"trace flags must be 2 lowercase hex characters");
    }
    NSString *trace = traceId;
    NSString *span = spanId;
    NSString *flagText = flags;
    for (NSUInteger i = 0; i < trace.length; i++) {
        if (!PXRIsLowerHex([trace characterAtIndex:i])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"trace-id must be 32 lowercase hex characters");
        }
    }
    for (NSUInteger i = 0; i < span.length; i++) {
        if (!PXRIsLowerHex([span characterAtIndex:i])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"span-id must be 16 lowercase hex characters");
        }
    }
    for (NSUInteger i = 0; i < flagText.length; i++) {
        if (!PXRIsLowerHex([flagText characterAtIndex:i])) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"trace flags must be 2 lowercase hex characters");
        }
    }
    NSString *value = [NSString stringWithFormat:@"00-%@-%@-%@", trace, span, flagText];
    if (PXRCorrelationValidateTraceParent(value, error) == nil) return nil;
    return value;
}

static BOOL PXRValidTraceStateKey(NSString *key) {
    if (key.length == 0) return NO;
    NSRange atRange = [key rangeOfString:@"@"];
    if (atRange.location != NSNotFound) {
        if (atRange.location == 0 || atRange.location == key.length - 1) return NO;
        NSString *tenant = [key substringToIndex:atRange.location];
        NSString *system = [key substringFromIndex:atRange.location + 1];
        if (system.length < 1 || system.length > 256) return NO;
        for (NSUInteger i = 0; i < tenant.length; i++) {
            unichar c = [tenant characterAtIndex:i];
            BOOL lowerDigit = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
            if (i == 0) {
                if (!lowerDigit) return NO;
            } else if (!(lowerDigit || c == '_' || c == '-')) return NO;
        }
        unichar first = [system characterAtIndex:0];
        if (!(first >= 'a' && first <= 'z')) return NO;
        for (NSUInteger i = 1; i < system.length; i++) {
            unichar c = [system characterAtIndex:i];
            BOOL ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                      c == '_' || c == '*' || c == '-';
            if (!ok) return NO;
        }
        return YES;
    }
    if (key.length > 256) return NO;
    unichar first = [key characterAtIndex:0];
    if (!(first >= 'a' && first <= 'z')) return NO;
    for (NSUInteger i = 1; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                  c == '_' || c == '*' || c == '/' || c == ':' || c == '-';
        if (!ok) return NO;
    }
    return YES;
}

static BOOL PXRValidTraceStateValue(NSString *value) {
    if (value.length == 0 || [value characterAtIndex:0] == ' ' || [value characterAtIndex:value.length - 1] == ' ') return NO;
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        unsigned char b = bytes[i];
        if (!((b >= 0x20 && b <= 0x2b) || (b >= 0x2d && b <= 0x3c) ||
              (b >= 0x3e && b <= 0x7e))) return NO;
    }
    return YES;
}

static id _Nullable PXRParseTraceState(id _Nullable value, NSError **error) {
    if (value == nil || value == [NSNull null]) return @[];
    if (!PXRCorrelationIsString(value)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"tracestate must be a string");
    }
    NSString *text = value;
    if (PXRCorrelationHasControl(text)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"tracestate contains control characters");
    }
    if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 512) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"tracestate exceeds byte limit");
    }
    if (PXRCorrelationTrim(text).length == 0) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"tracestate must not be empty when present");
    }
    NSArray<NSString *> *members = [text componentsSeparatedByString:@","];
    if (members.count > 32) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"tracestate exceeds member limit");
    }
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSDictionary<NSString *, id> *> *parsed = [NSMutableArray array];
    for (NSString *raw in members) {
        NSString *item = PXRCorrelationTrim(raw);
        NSRange eq = [item rangeOfString:@"="];
        if (eq.location == NSNotFound) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"tracestate member missing '='");
        }
        NSString *key = [item substringToIndex:eq.location];
        NSString *val = [item substringFromIndex:eq.location + 1];
        if (!PXRValidTraceStateKey(key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"tracestate key invalid");
        }
        if (PXRCorrelationSetContains(seen, key)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"duplicate tracestate key");
        }
        if (!PXRValidTraceStateValue(val)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"tracestate value invalid");
        }
        [seen addObject:key];
        [parsed addObject:@{@"key": key, @"value": val}];
    }
    return parsed;
}

NSArray<NSDictionary<NSString *, id> *> * _Nullable PXRCorrelationValidateTraceState(
    id _Nullable value, NSError **error) {
    return PXRParseTraceState(value, error);
}

static NSString *PXRFormatTraceState(NSArray<NSDictionary<NSString *, id> *> *parsed) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSDictionary<NSString *, id> *item in parsed) {
        [parts addObject:[NSString stringWithFormat:@"%@=%@", item[@"key"], item[@"value"]]];
    }
    return [parts componentsJoinedByString:@","];
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeObservation(
    id _Nullable traceId, id _Nullable spanId, id flags, id _Nullable tracestate,
    id _Nullable traceParent, NSError **error) {
    id trace = (traceId == [NSNull null]) ? nil : traceId;
    id span = (spanId == [NSNull null]) ? nil : spanId;
    id flagValue = flags;
    if (traceParent != nil && traceParent != [NSNull null]) {
        NSDictionary<NSString *, id> *parsed = PXRCorrelationValidateTraceParent(traceParent, error);
        if (parsed == nil) return nil;
        if (trace != nil || span != nil) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"provide traceparent or trace_id/span_id, not both");
        }
        trace = parsed[@"traceId"];
        span = parsed[@"spanId"];
        flagValue = parsed[@"flags"];
    }
    if (flagValue == nil) flagValue = @"01";
    if (!PXRCorrelationIsString(flagValue)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"trace flags must be 2 lowercase hex characters");
    }
    NSString *traceParentText = PXRCorrelationFormatTraceParent(trace, span, flagValue, error);
    if (traceParentText == nil) return nil;
    NSMutableDictionary<NSString *, id> *headers = [NSMutableDictionary dictionary];
    headers[@"traceparent"] = traceParentText;
    if (tracestate != nil && tracestate != [NSNull null]) {
        id parsed = PXRParseTraceState(tracestate, error);
        if (parsed == nil) return nil;
        if ([(NSArray *)parsed count] > 0) {
            headers[@"tracestate"] = PXRFormatTraceState(parsed);
        }
    }
    return headers;
}

NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeObservation(
    id headers, NSError **error) {
    if (!PXRCorrelationIsObject(headers)) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"headers must be an object");
    }
    NSMutableDictionary<NSString *, NSString *> *lowered = [NSMutableDictionary dictionary];
    for (id key in (NSDictionary *)headers) {
        id value = ((NSDictionary *)headers)[key];
        if (!PXRCorrelationIsString(key) || !PXRCorrelationIsString(value)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"header names and values must be strings");
        }
        if (PXRCorrelationHasControl(value)) {
            return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                      @"header value contains control characters");
        }
        lowered[[(NSString *)key lowercaseString]] = value;
    }
    NSString *traceParent = lowered[@"traceparent"];
    if (traceParent == nil) {
        return PXRCorrelationFail(error, PXRCorrelationInvalidErrorCode,
                                  @"traceparent header is required");
    }
    NSDictionary<NSString *, id> *parsed = PXRCorrelationValidateTraceParent(traceParent, error);
    if (parsed == nil) return nil;
    id normalized = [NSNull null];
    if (lowered[@"tracestate"] != nil) {
        id parsedState = PXRParseTraceState(lowered[@"tracestate"], error);
        if (parsedState == nil) return nil;
        if ([(NSArray *)parsedState count] > 0) normalized = PXRFormatTraceState(parsedState);
    }
    return @{
        @"traceId": parsed[@"traceId"], @"spanId": parsed[@"spanId"],
        @"flags": parsed[@"flags"], @"sampled": parsed[@"sampled"],
        @"tracestate": normalized
    };
}

