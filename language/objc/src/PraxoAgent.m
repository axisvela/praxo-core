#import "PraxoCore.h"
#import "PraxoCorrelationInternal.h"

#include <string.h>

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSInteger PXRInteger(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}

static BOOL PXRDecisionBool(id value, BOOL *allowed) {
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    const char *type = [(NSNumber *)value objCType];
    if (type == NULL) return NO;
    if (strcmp(type, "c") != 0 && strcmp(type, "B") != 0) {
        return NO;
    }
    if (allowed != NULL) *allowed = [(NSNumber *)value boolValue];
    return YES;
}

static BOOL PXRStrictDecision(id value, BOOL *allowed, NSString **reason) {
    if (![value isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *decision = (NSDictionary *)value;
    if (!PXRDecisionBool(decision[@"allowed"], allowed)) return NO;
    id rawReason = decision[@"reason"];
    if (rawReason != nil) {
        if (![rawReason isKindOfClass:[NSString class]]) return NO;
        if (reason != NULL) *reason = (NSString *)rawReason;
    } else if (reason != NULL) {
        *reason = @"";
    }
    return YES;
}

static id PXRCloneJSONValue(id value) {
    if (value == nil) return nil;
    NSError *jsonError = nil;
    NSString *text = PXRJSONText(value, &jsonError);
    if (text == nil) return nil;
    id copy = nil;
    if (!PXRParseJSONText(text, &copy, &jsonError)) return nil;
    return copy;
}

static NSString *PXRReplaceRegex(NSString *pattern, NSString *text, NSString *replacement) {
    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:pattern
                             options:0
                               error:&error];
    if (regex == nil) {
        return text;
    }
    return [regex stringByReplacingMatchesInString:text
                                           options:0
                                             range:NSMakeRange(0, text.length)
                                      withTemplate:replacement];
}

NSString *PXRPIIRedact(NSString *text) {
    NSString *output = PXRReplaceRegex(@"[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}",
                                       text ?: @"", @"[REDACTED:email]");
    output = PXRReplaceRegex(@"\\b\\d{3}-\\d{2}-\\d{4}\\b", output, @"[REDACTED:ssn]");
    output = PXRReplaceRegex(@"\\b(?:\\d{4}[ -]?){3}\\d{4}\\b", output,
                              @"[REDACTED:credit_card]");
    output = PXRReplaceRegex(@"\\b(?:\\+?1[-. ]?)?\\(?\\d{3}\\)?[-. ]?\\d{3}[-. ]?\\d{4}\\b",
                              output, @"[REDACTED:phone]");
    return output;
}

id PXRRedactValue(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        return PXRPIIRedact(value);
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *output = [NSMutableArray array];
        for (id item in value) {
            [output addObject:PXRRedactValue(item)];
        }
        return output;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *output = [NSMutableDictionary dictionary];
        for (NSString *key in value) {
            output[key] = PXRRedactValue(value[key]);
        }
        return output;
    }
    return value;
}

static id _Nullable PXRRedactEventNode(id value,
                                       NSUInteger depth,
                                       NSUInteger *nodes,
                                       NSError **error) {
    if (depth > 32) {
        if (error != NULL) {
            *error = PXRCoreError(@"POLICY_ERROR",
                @"pii: event data exceeds redaction max depth");
        }
        return nil;
    }
    if (depth > 0) {
        *nodes += 1;
        if (*nodes > 4096) {
            if (error != NULL) {
                *error = PXRCoreError(@"POLICY_ERROR",
                    @"pii: event data exceeds redaction max nodes");
            }
            return nil;
        }
    }
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = value;
        if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > (1UL << 20)) {
            if (error != NULL) {
                *error = PXRCoreError(@"POLICY_ERROR",
                    @"pii: event data exceeds redaction max string size");
            }
            return nil;
        }
        return PXRPIIRedact(text);
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *output = [NSMutableArray array];
        for (id item in value) {
            id redacted = PXRRedactEventNode(item, depth + 1, nodes, error);
            if (redacted == nil) {
                return nil;
            }
            [output addObject:redacted];
        }
        return output;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *output = [NSMutableDictionary dictionary];
        for (id key in value) {
            id redacted = PXRRedactEventNode(value[key], depth + 1, nodes, error);
            if (redacted == nil) {
                return nil;
            }
            output[key] = redacted;
        }
        return output;
    }
    return value;
}

id _Nullable PXRRedactEventValue(id value, NSError **error) {
    if (value == nil) {
        return nil;
    }
    NSUInteger nodes = 1;
    return PXRRedactEventNode(value, 0, &nodes, error);
}

PXREventSink PXRPIIRedactedSink(PXREventSink target) {
    PXREventSink copy = [target copy];
    return [^(NSDictionary<NSString *, id> *event) {
        if (copy == nil) {
            return;
        }
        NSMutableDictionary<NSString *, id> *redacted = [event mutableCopy];
        id data = event[@"data"];
        if (data != nil && data != [NSNull null]) {
            NSError *redactError = nil;
            id redactedData = PXRRedactEventValue(data, &redactError);
            if (redactedData == nil && redactError != nil) {
                return;
            }
            if (redactedData != nil) {
                redacted[@"data"] = redactedData;
            }
        }
        copy(redacted);
    } copy];
}

static id PXRExtractJSON(NSString *text) {
    NSString *value = [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (value.length == 0) {
        return nil;
    }
    if (PXRStringHasPrefix(value, @"```")) {
        NSRange newline = [value rangeOfString:@"\n"];
        if (newline.location != NSNotFound) {
            value = [value substringFromIndex:NSMaxRange(newline)];
        }
        NSRange close = [value rangeOfString:@"```" options:NSBackwardsSearch];
        if (close.location != NSNotFound) {
            value = [value substringToIndex:close.location];
        }
        value = [value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }
    NSRange object = [value rangeOfString:@"{"];
    NSRange array = [value rangeOfString:@"["];
    NSUInteger start = NSUIntegerMax;
    if (object.location != NSNotFound) {
        start = object.location;
    }
    if (array.location != NSNotFound && array.location < start) {
        start = array.location;
    }
    if (start == NSUIntegerMax) {
        return nil;
    }
    id parsed = nil;
    if (!PXRParseJSONText([value substringFromIndex:start], &parsed, nil)) {
        return nil;
    }
    return parsed;
}

NSDictionary<NSString *, id> *PXRStructuredOutputCreate(NSDictionary<NSString *, id> *schema,
                                                        NSInteger maxRepairs,
                                                        PXRRepairer repairer) {
    NSMutableDictionary *config = [NSMutableDictionary dictionary];
    config[@"schema"] = schema ?: @{};
    config[@"maxRepairs"] = @(maxRepairs);
    if (repairer != nil) {
        config[@"repairer"] = [repairer copy];
    }
    return config;
}

NSString *PXRStructuredApply(NSDictionary<NSString *, id> *config,
                             NSString *text,
                             NSError **error) {
    NSString *output = text ?: @"";
    NSInteger maxRepairs = PXRInteger(config[@"maxRepairs"]);
    for (NSInteger attempt = 0; attempt <= maxRepairs; attempt++) {
        id value = PXRExtractJSON(output);
        if (value != nil && PXRValidateSchema(config[@"schema"] ?: @{}, value).count == 0) {
            return output;
        }
        if (attempt == maxRepairs) {
            break;
        }
        PXRRepairer repairer = config[@"repairer"];
        if (repairer == nil) {
            break;
        }
        NSString *repaired = repairer(output);
        if (repaired == nil ||
            [repaired stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]].length == 0) {
            break;
        }
        output = repaired;
    }
    if (error != NULL) {
        *error = PXRCoreError(@"AGENT_STRUCTURED_OUTPUT", @"structured output failed");
    }
    return nil;
}

NSMutableDictionary<NSString *, id> *PXRCallLimitCreate(NSInteger modelLimit, NSInteger toolLimit) {
    return [@{@"modelLimit": @(modelLimit),
              @"toolLimit": @(toolLimit),
              @"models": @0,
              @"tools": @0} mutableCopy];
}

BOOL PXRCallLimitModel(NSMutableDictionary<NSString *, id> *limit, NSError **error) {
    NSInteger count = PXRInteger(limit[@"models"]) + 1;
    limit[@"models"] = @(count);
    NSInteger maximum = PXRInteger(limit[@"modelLimit"]);
    if (maximum > 0 && count > maximum) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_MODEL_CALL_LIMIT", @"model call limit");
        }
        return NO;
    }
    return YES;
}

BOOL PXRCallLimitTool(NSMutableDictionary<NSString *, id> *limit, NSError **error) {
    NSInteger count = PXRInteger(limit[@"tools"]) + 1;
    limit[@"tools"] = @(count);
    NSInteger maximum = PXRInteger(limit[@"toolLimit"]);
    if (maximum > 0 && count > maximum) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_TOOL_CALL_LIMIT", @"tool call limit");
        }
        return NO;
    }
    return YES;
}

NSMutableSet<NSString *> *PXRToolSelectionCreate(NSArray<NSString *> *selected) {
    return [NSMutableSet setWithArray:selected ?: @[]];
}

NSArray<NSDictionary<NSString *, id> *> *PXRSelectTools(
    NSMutableSet<NSString *> *selection,
    NSArray<NSDictionary<NSString *, id> *> *tools) {
    NSMutableArray *output = [NSMutableArray array];
    for (NSDictionary *tool in tools) {
        if ([selection member:PXRString(tool[@"name"])] != nil) {
            [output addObject:tool];
        }
    }
    return output;
}

BOOL PXRCheckToolSelected(NSMutableSet<NSString *> *selection,
                          NSString *name,
                          NSError **error) {
    if ([selection member:(name ?: @"")] == nil) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_TOOL_NOT_SELECTED", @"tool not selected");
        }
        return NO;
    }
    return YES;
}

static BOOL PXRNameAllowed(NSArray *allowed, NSString *name) {
    if (allowed.count == 0) {
        return YES;
    }
    for (NSString *candidate in allowed) {
        if ([candidate isEqualToString:(name ?: @"")]) {
            return YES;
        }
    }
    return NO;
}

static BOOL PXRListContains(NSArray *values, NSString *value) {
    for (NSString *candidate in values) {
        if ([candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
}

static NSDictionary *PXRAction(NSString *kind,
                               NSString *sessionId,
                               NSString *toolName,
                               NSDictionary *arguments) {
    NSMutableDictionary *action = [NSMutableDictionary dictionary];
    action[@"kind"] = kind ?: @"";
    action[@"sessionId"] = sessionId ?: @"";
    if (toolName != nil) {
        action[@"toolName"] = toolName;
    }
    action[@"arguments"] = arguments ?: @{};
    return action;
}

static BOOL PXRAgentIsCancelled(NSDictionary<NSString *, id> *options) {
    BOOL (^cancellation)(void) = options[@"cancellation"];
    if (cancellation == nil) {
        return NO;
    }
    @try {
        return cancellation();
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL PXRAuthorize(NSMutableDictionary<NSString *, id> *options,
                         NSDictionary *action,
                         NSError **error) {
    id (^policy)(NSDictionary *) = options[@"policy"];
    if (policy == nil) {
        return YES;
    }
    id decision = nil;
    @try {
        decision = policy(action);
    } @catch (NSException *exception) {
        id code = exception.userInfo[PXRCodeKey];
        NSString *failureCode = [code isKindOfClass:[NSString class]] && [code length] > 0
            ? code : @"POLICY_ERROR";
        if (error != NULL) {
            *error = PXRCoreError(failureCode,
                                  exception.reason ?: @"policy backend failed");
        }
        return NO;
    }
    if ([decision isKindOfClass:[NSError class]]) {
        if (error != NULL) {
            *error = decision;
        }
        return NO;
    }
    BOOL allowed = NO;
    NSString *reason = @"";
    if (!PXRStrictDecision(decision, &allowed, &reason)) {
        if (error != NULL) {
            *error = PXRCoreError(@"POLICY_ERROR",
                                  @"policy: invalid authorization decision");
        }
        return NO;
    }
    if (allowed) {
        return YES;
    }
    NSString *message = [@"agent: " stringByAppendingFormat:@"%@ denied",
                         PXRString(action[@"kind"])];
    if (reason.length > 0) {
        message = [message stringByAppendingFormat:@": %@", reason];
    }
    if (error != NULL) {
        *error = PXRCoreError(@"AGENT_POLICY_DENIED", message);
    }
    return NO;
}

static NSString *PXRJSONStringValue(id value) {
    NSArray *wrapped = @[value ?: [NSNull null]];
    NSString *encoded = PXRJSONText(wrapped, NULL);
    if (encoded.length >= 2) {
        return [encoded substringWithRange:NSMakeRange(1, encoded.length - 2)];
    }
    return @"\"\"";
}

NSDictionary<NSString *, id> *PXRToolCreate(NSString *name,
                                            NSString *description,
                                            PXRToolInvoke invoke) {
    NSMutableDictionary *tool = [NSMutableDictionary dictionary];
    tool[@"name"] = name ?: @"";
    tool[@"description"] = description ?: @"";
    if (invoke != nil) {
        tool[@"invoke"] = [invoke copy];
    }
    return tool;
}

PXRModelGenerate PXRModelCreateScripted(NSArray<NSDictionary<NSString *, id> *> *steps) {
    NSArray *copy = [steps copy];
    __block NSUInteger index = 0;
    return ^BOOL(NSDictionary<NSString *, id> *request,
                 NSDictionary<NSString *, id> **response,
                 NSError **error) {
        if (index >= copy.count) {
            if (error != NULL) {
                *error = PXRCoreError(@"MODEL_ERROR", @"script exhausted");
            }
            return NO;
        }
        if (response != NULL) {
            *response = copy[index];
        }
        index++;
        return YES;
    };
}

PXRModelGenerate PXRModelCreateStatic(NSString *content) {
    NSString *value = [content copy];
    return ^BOOL(NSDictionary<NSString *, id> *request,
                 NSDictionary<NSString *, id> **response,
                 NSError **error) {
        if (response != NULL) {
            *response = PXRResponseCreate(PXRMessageAssistant(value, @[]),
                                          PXRUsageCreate(0, 0));
        }
        return YES;
    };
}

PXRModelGenerate PXRModelCreateFailing(void) {
    return ^BOOL(NSDictionary<NSString *, id> *request,
                 NSDictionary<NSString *, id> **response,
                 NSError **error) {
        if (error != NULL) {
            *error = PXRCoreError(@"MODEL_ERROR", @"primary model failed");
        }
        return NO;
    };
}

PXRModelGenerate PXRModelCreateFallback(PXRModelGenerate primary, PXRModelGenerate fallback) {
    PXRModelGenerate first = [primary copy];
    PXRModelGenerate second = [fallback copy];
    return ^BOOL(NSDictionary<NSString *, id> *request,
                 NSDictionary<NSString *, id> **response,
                 NSError **error) {
        NSError *primaryError = nil;
        if (first != nil && first(request, response, &primaryError)) {
            return YES;
        }
        if (second != nil) {
            return second(request, response, error);
        }
        if (error != NULL) {
            *error = primaryError ?: PXRCoreError(@"MODEL_ERROR", @"model failed");
        }
        return NO;
    };
}

NSMutableDictionary<NSString *, id> *PXRAgentOptionsCreate(PXRModelGenerate model) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (model != nil) {
        options[@"model"] = [model copy];
    }
    options[@"tools"] = @[];
    options[@"systemPrompt"] = @"";
    options[@"maxSteps"] = @8;
    options[@"maxTokens"] = @0;
    options[@"sessionId"] = @"s1";
    options[@"allowedTools"] = @[];
    options[@"interruptOn"] = @[];
    options[@"middleware"] = @[];
    options[@"requirePolicy"] = @NO;
    options[@"requireToolScope"] = @NO;
    return options;
}

static NSArray *PXRToolSpecs(NSArray<NSDictionary<NSString *, id> *> *tools) {
    NSMutableArray *specs = [NSMutableArray array];
    for (NSDictionary *tool in tools) {
        [specs addObject:PXRToolSpecProvider(tool)];
    }
    return specs;
}

NSDictionary<NSString *, id> *PXRToolSpecProvider(NSDictionary<NSString *, id> *tool) {
    id provided = tool[@"spec"];
    if ([provided isKindOfClass:[NSDictionary class]]) {
        return provided;
    }
    NSMutableDictionary *spec = [NSMutableDictionary dictionary];
    spec[@"name"] = PXRString(tool[@"name"]);
    spec[@"description"] = PXRString(tool[@"description"]);
    if (tool[@"parameters"] != nil && tool[@"parameters"] != [NSNull null]) {
        spec[@"parameters"] = tool[@"parameters"];
    }
    if (tool[@"risk"] != nil && tool[@"risk"] != [NSNull null]) {
        spec[@"risk"] = PXRString(tool[@"risk"]);
    }
    return spec;
}

static NSDictionary *PXRFindTool(NSArray<NSDictionary<NSString *, id> *> *tools, NSString *name) {
    for (NSDictionary *tool in tools) {
        if ([PXRString(tool[@"name"]) isEqualToString:name]) {
            return tool;
        }
    }
    return nil;
}

static NSDictionary *PXRAgentFail(NSMutableDictionary<NSString *, id> *options,
                                  NSString *sessionId,
                                  NSString *runId,
                                  NSString *code,
                                  NSString *message,
                                  NSError **error) {
    PXREventSink sink = options[@"events"];
    PXREmit(sink, PXREventCreate(@"run.failed", sessionId, runId,
                                 @{@"error": message ?: @""}));
    if (error != NULL) {
        *error = PXRCoreError(code, message ?: code);
    }
    return nil;
}

static BOOL PXRStreamEmit(NSMutableDictionary<NSString *, id> *options,
                          NSString *sessionId,
                          NSString *runId,
                          NSString *kind,
                          NSInteger step,
                          id data,
                          NSError **streamError) {
    PXRStreamHandler handler = options[@"onStream"];
    if (handler == nil) {
        return YES;
    }
    NSDictionary<NSString *, id> *part =
        PXRStreamPartCreate(runId, sessionId, kind, step, data);
    NSError *failure = nil;
    BOOL ok = NO;
    @try {
        ok = handler(part, &failure);
    } @catch (NSException *exception) {
        failure = PXRCoreError(@"STREAM_ERROR",
                               exception.reason ?: exception.name ?: @"stream callback failed");
        ok = NO;
    }
    if (ok) {
        return YES;
    }
    if (streamError != NULL) {
        *streamError = failure ?: PXRCoreError(@"STREAM_ERROR", @"stream callback failed");
    }
    return NO;
}

static NSDictionary *PXRAgentStreamFail(NSMutableDictionary<NSString *, id> *options,
                                        NSString *sessionId,
                                        NSString *runId,
                                        NSError *failure,
                                        NSError **error) {
    NSString *code = PXRCodeFromError(failure);
    NSString *message = failure.localizedDescription.length > 0
        ? failure.localizedDescription : (code.length > 0 ? code : @"stream failed");
    PXREventSink sink = options[@"events"];
    PXREmit(sink, PXREventCreate(@"run.failed", sessionId, runId,
                                 @{@"error": message ?: @""}));
    if (error != NULL) {
        *error = failure ?: PXRCoreError(@"STREAM_ERROR", @"stream callback failed");
    }
    return nil;
}

NSDictionary<NSString *, id> *PXRAgentRun(NSMutableDictionary<NSString *, id> *options,
                                          NSDictionary<NSString *, id> *session,
                                          NSString *prompt,
                                          NSError **error) {
    NSString *sessionId = [PXRString(session[@"id"]) copy];
    PXRModelGenerate model = options[@"model"];
    if (model == nil) {
        return PXRAgentFail(options, sessionId, @"", @"MODEL_ERROR", @"model is not configured", error);
    }
    NSMutableSet *requiredScope = options[@"toolSelection"];
    if ([options[@"requirePolicy"] boolValue] && options[@"policy"] == nil) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS",
                                  @"agent: require policy: policy is required");
        }
        return nil;
    }
    if ([options[@"requireToolScope"] boolValue] &&
        (requiredScope == nil || requiredScope.count == 0) &&
        PXRArray(options[@"allowedTools"]).count == 0) {
        if (error != NULL) {
            *error = PXRCoreError(@"AGENT_INVALID_OPTIONS",
                                  @"agent: require tool scope: allowedTools must not be empty");
        }
        return nil;
    }
    NSString *runId = [@"run-" stringByAppendingString:[[NSUUID UUID] UUIDString]];
    PXRExecutionCorrelationEnter(runId, sessionId);
    @try {
    PXREventSink sink = options[@"events"];
    NSMutableArray *messages = [NSMutableArray arrayWithArray:PXRArray(session[@"messages"])];
    NSString *systemPrompt = PXRString(options[@"systemPrompt"]);
    if (systemPrompt.length > 0) {
        [messages insertObject:PXRMessageCreate(@"system", systemPrompt) atIndex:0];
    }
    [messages addObject:PXRMessageCreate(@"user", prompt ?: @"")];
    NSError *valuesError = nil;
    if (!PXRStreamEmit(options, sessionId, runId, @"values", 0,
                       @{@"prompt": prompt ?: @"", @"messages": @(messages.count)},
                       &valuesError)) {
        return PXRAgentStreamFail(options, sessionId, runId, valuesError, error);
    }
    NSInteger maxSteps = PXRInteger(options[@"maxSteps"]);
    if (maxSteps <= 0) {
        maxSteps = 8;
    }
    NSInteger maxTokens = PXRInteger(options[@"maxTokens"]);
    NSArray *tools = PXRArray(options[@"tools"]);
    NSArray *allowedTools = PXRArray(options[@"allowedTools"]);
    NSArray *interruptOn = PXRArray(options[@"interruptOn"]);
    NSArray *middleware = PXRArray(options[@"middleware"]);
    NSMutableSet *selection = options[@"toolSelection"];
    BOOL pii = [options[@"pii"] boolValue];
    NSDictionary *structured = options[@"structuredOutput"];
    NSMutableDictionary *limit = PXRCallLimitCreate(PXRInteger(options[@"modelCallLimit"]),
                                                     PXRInteger(options[@"toolCallLimit"]));
    NSDictionary *total = PXRUsageCreate(0, 0);
    PXREmit(sink, PXREventCreate(@"run.started", sessionId, runId, nil));
    for (NSInteger step = 1; step <= maxSteps; step++) {
        if (PXRAgentIsCancelled(options)) {
            return PXRAgentFail(options, sessionId, runId, @"AGENT_CANCELLED",
                                @"agent: run cancelled", error);
        }
        NSError *streamError = nil;
        NSDictionary *response = nil;
        NSError *modelError = nil;
        if (!PXRCallLimitModel(limit, &modelError)) {
            return PXRAgentFail(options, sessionId, runId, PXRCodeFromError(modelError),
                                modelError.localizedDescription, error);
        }
        NSError *modelPolicyError = nil;
        if (!PXRAuthorize(options,
                          PXRAction(@"model.generate", sessionId, nil, @{}),
                          &modelPolicyError)) {
            return PXRAgentFail(options, sessionId, runId,
                                PXRCodeFromError(modelPolicyError),
                                modelPolicyError.localizedDescription, error);
        }
        NSMutableArray *modelMessages = [NSMutableArray array];
        for (NSDictionary *item in messages) {
            NSMutableDictionary *copy = [item mutableCopy];
            if (pii && [copy[@"content"] isKindOfClass:[NSString class]]) {
                copy[@"content"] = PXRPIIRedact(copy[@"content"]);
            }
            if (pii && [copy[@"contentBlocks"] isKindOfClass:[NSArray class]]) {
                NSMutableArray *blocks = [NSMutableArray array];
                for (id block in copy[@"contentBlocks"]) {
                    if ([block isKindOfClass:[NSDictionary class]]) {
                        NSMutableDictionary *safeBlock = [block mutableCopy];
                        if ([safeBlock[@"text"] isKindOfClass:[NSString class]]) {
                            safeBlock[@"text"] = PXRPIIRedact(safeBlock[@"text"]);
                        }
                        [blocks addObject:safeBlock];
                    } else {
                        [blocks addObject:block];
                    }
                }
                copy[@"contentBlocks"] = blocks;
            }
            if (pii && [copy[@"toolCalls"] isKindOfClass:[NSArray class]]) {
                NSMutableArray *toolCalls = [NSMutableArray array];
                for (id call in copy[@"toolCalls"]) {
                    if ([call isKindOfClass:[NSDictionary class]]) {
                        NSMutableDictionary *safeCall = [call mutableCopy];
                        safeCall[@"arguments"] = PXRRedactValue(safeCall[@"arguments"]);
                        [toolCalls addObject:safeCall];
                    } else {
                        [toolCalls addObject:call];
                    }
                }
                copy[@"toolCalls"] = toolCalls;
            }
            [modelMessages addObject:copy];
        }
        NSMutableDictionary *request = [PXRRequestCreate(modelMessages, PXRToolSpecs(
            selection != nil ? PXRSelectTools(selection, tools) : tools)) mutableCopy];
        if (options[@"onDelta"] != nil) {
            request[@"onDelta"] = options[@"onDelta"];
        }
        if (!model(request, &response, &modelError)) {
            return PXRAgentFail(options, sessionId, runId, PXRCodeFromError(modelError),
                                modelError.localizedDescription ?: @"model failed", error);
        }
        NSDictionary *message = response[@"message"] ?: @{};
        if (!PXRStreamEmit(options, sessionId, runId, @"messages", step, message,
                           &streamError)) {
            return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
        }
        total = PXRUsageAdd(total, response[@"usage"] ?: PXRUsageCreate(0, 0));
        if (maxTokens > 0 &&
            PXRInteger(total[@"inputTokens"]) + PXRInteger(total[@"outputTokens"]) > maxTokens) {
            return PXRAgentFail(options, sessionId, runId, @"AGENT_MAX_TOKENS", @"token budget exceeded", error);
        }
        [messages addObject:message];
        NSArray *calls = PXRArray(message[@"toolCalls"]);
        if (calls.count == 0) {
            if (PXRAgentIsCancelled(options)) {
                return PXRAgentFail(options, sessionId, runId, @"AGENT_CANCELLED",
                                    @"agent: run cancelled", error);
            }
            NSString *output = PXRString(message[@"content"]);
            if (structured != nil) {
                NSError *structuredError = nil;
                output = PXRStructuredApply(structured, output, &structuredError);
                if (output == nil) {
                    return PXRAgentFail(options, sessionId, runId, PXRCodeFromError(structuredError),
                                        structuredError.localizedDescription, error);
                }
            }
            NSDictionary *result = PXRRunResultCreate(runId, output, step, total);
            if (!PXRStreamEmit(options, sessionId, runId, @"checkpoint", step, result,
                               &streamError)) {
                return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
            }
            PXREmit(sink, PXREventCreate(@"run.completed", sessionId, runId, nil));
            return result;
        }
        for (NSDictionary *call in calls) {
            if (PXRAgentIsCancelled(options)) {
                return PXRAgentFail(options, sessionId, runId, @"AGENT_CANCELLED",
                                    @"agent: run cancelled", error);
            }
            NSString *originalName = PXRString(call[@"name"]);
            NSDictionary *originalArguments =
                [call[@"arguments"] isKindOfClass:[NSDictionary class]]
                    ? call[@"arguments"] : @{};
            if (!PXRNameAllowed(allowedTools, originalName)) {
                return PXRAgentFail(options, sessionId, runId,
                                    @"AGENT_TOOL_NOT_ALLOWED",
                                    [@"agent: tool " stringByAppendingFormat:
                                        @"%@ is not allowed", originalName], error);
            }
            NSError *policyError = nil;
            if (!PXRAuthorize(options,
                              PXRAction(@"tool.invoke", sessionId, originalName,
                                        originalArguments),
                              &policyError)) {
                return PXRAgentFail(options, sessionId, runId,
                                    PXRCodeFromError(policyError),
                                    policyError.localizedDescription, error);
            }
            NSMutableDictionary *active = [call mutableCopy];
            active[@"arguments"] = [originalArguments mutableCopy];
            for (id item in middleware) {
                PXRToolMiddleware handler = item;
                handler(runId, sessionId, active);
            }
            if (!PXRNameAllowed(allowedTools, PXRString(active[@"name"]))) {
                return PXRAgentFail(options, sessionId, runId,
                                    @"AGENT_TOOL_NOT_ALLOWED",
                                    [@"agent: tool " stringByAppendingFormat:
                                        @"%@ is not allowed", PXRString(active[@"name"])], error);
            }
            NSString *activeName = PXRString(active[@"name"]);
            BOOL skip = NO;
            id response = nil;
            if (PXRListContains(interruptOn, activeName)) {
                PXRInterruptHandler decisionHandler =
                    (PXRInterruptHandler)options[@"onInterruptDecision"];
                PXRInterruptApproval approval =
                    (PXRInterruptApproval)options[@"onInterrupt"];
                if (decisionHandler == nil && approval == nil) {
                    return PXRAgentFail(
                        options, sessionId, runId, @"AGENT_INTERRUPT_UNHANDLED",
                        [@"agent: approval handler not configured: "
                            stringByAppendingString:activeName], error);
                }
                PXREmit(sink, PXREventCreate(@"tool.interrupt", sessionId, runId,
                                            @{@"name": activeName,
                                              @"arguments": active[@"arguments"] ?: @{}}));
                NSDictionary *interrupt = PXRInterruptCreate(runId, sessionId,
                                                              PXRCloneJSONValue(active));
                NSDictionary *snapshot = PXRCloneJSONValue(active);
                BOOL (^unchanged)(void) = ^BOOL {
                    return PXRJSONEqual(active, snapshot)
                        && PXRJSONEqual(interrupt[@"call"], snapshot);
                };
                if (decisionHandler != nil) {
                    NSDictionary *decision = decisionHandler(interrupt);
                    if (!unchanged()) {
                        return PXRAgentFail(
                            options, sessionId, runId, @"AGENT_APPROVAL_DENIED",
                            [@"agent: tool call denied by approval: "
                                stringByAppendingFormat:@"%@: arguments changed after approval",
                                activeName], error);
                    }
                    if (![decision isKindOfClass:[NSDictionary class]]) {
                        return PXRAgentFail(options, sessionId, runId,
                                            @"AGENT_INTERRUPT_DECISION_INVALID",
                                            @"agent: invalid interrupt decision", error);
                    }
                    NSString *action = PXRString(decision[@"action"]);
                    if ([action isEqualToString:PXRInterruptApprove]) {
                    } else if ([action isEqualToString:PXRInterruptEdit]) {
                        NSDictionary *arguments = decision[@"arguments"];
                        if (![arguments isKindOfClass:[NSDictionary class]]) {
                            return PXRAgentFail(options, sessionId, runId,
                                                @"AGENT_INTERRUPT_DECISION_INVALID",
                                                @"agent: edit requires arguments", error);
                        }
                        active[@"arguments"] = [PXRCloneJSONValue(arguments) mutableCopy];
                    } else if ([action isEqualToString:PXRInterruptReject]) {
                        return PXRAgentFail(
                            options, sessionId, runId, @"AGENT_APPROVAL_DENIED",
                            [@"agent: tool call denied by approval: "
                                stringByAppendingFormat:@"%@: %@", activeName,
                                PXRString(decision[@"reason"])], error);
                    } else if ([action isEqualToString:PXRInterruptRespond]) {
                        skip = YES;
                        response = decision[@"response"] ?: @"";
                    } else {
                        return PXRAgentFail(
                            options, sessionId, runId,
                            @"AGENT_INTERRUPT_DECISION_INVALID",
                            [@"agent: invalid interrupt decision: "
                                stringByAppendingString:action], error);
                    }
                } else if (!approval(interrupt)) {
                    return PXRAgentFail(
                        options, sessionId, runId, @"AGENT_APPROVAL_DENIED",
                        [@"agent: tool call denied by approval: "
                            stringByAppendingString:activeName], error);
                } else if (!unchanged()) {
                    return PXRAgentFail(
                        options, sessionId, runId, @"AGENT_APPROVAL_DENIED",
                        [@"agent: tool call denied by approval: "
                            stringByAppendingFormat:@"%@: arguments changed after approval",
                            activeName], error);
                }
            }
            if (skip) {
                NSDictionary *endData = @{@"status": @"end",
                                          @"name": activeName ?: @"",
                                          @"result": response ?: [NSNull null]};
                if (!PXRStreamEmit(options, sessionId, runId, @"tasks", step, endData,
                                   &streamError)) {
                    return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
                }
                [messages addObject:PXRMessageTool(PXRJSONStringValue(response),
                                                   PXRString(active[@"id"]))];
                if (!PXRStreamEmit(options, sessionId, runId, @"updates", step,
                                   @{@"messages": @(messages.count),
                                     @"tool": activeName ?: @""},
                                   &streamError)) {
                    return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
                }
                continue;
            }
            if (!PXRNameAllowed(allowedTools, PXRString(active[@"name"]))) {
                return PXRAgentFail(options, sessionId, runId,
                                    @"AGENT_TOOL_NOT_ALLOWED",
                                    [@"agent: tool " stringByAppendingFormat:
                                        @"%@ is not allowed", PXRString(active[@"name"])], error);
            }
            if (![PXRString(active[@"name"]) isEqualToString:originalName] ||
                !PXRJSONEqual(active[@"arguments"], originalArguments)) {
                NSError *editPolicyError = nil;
                if (!PXRAuthorize(options,
                                  PXRAction(@"tool.invoke", sessionId,
                                            PXRString(active[@"name"]),
                                            active[@"arguments"]),
                                  &editPolicyError)) {
                    return PXRAgentFail(options, sessionId, runId,
                                        PXRCodeFromError(editPolicyError),
                                        editPolicyError.localizedDescription, error);
                }
            }
            NSError *selectionError = nil;
            if (selection != nil &&
                !PXRCheckToolSelected(selection, PXRString(active[@"name"]),
                                      &selectionError)) {
                return PXRAgentFail(options, sessionId, runId,
                                    PXRCodeFromError(selectionError),
                                    selectionError.localizedDescription, error);
            }
            NSDictionary *tool = PXRFindTool(tools, PXRString(active[@"name"]));
            if (tool == nil) {
                return PXRAgentFail(options, sessionId, runId, @"TOOL_NOT_FOUND",
                                    @"tool not found", error);
            }
            NSError *limitError = nil;
            if (!PXRCallLimitTool(limit, &limitError)) {
                return PXRAgentFail(options, sessionId, runId, PXRCodeFromError(limitError),
                                    limitError.localizedDescription, error);
            }
            PXREmit(sink, PXREventCreate(@"tool.call", sessionId, runId,
                                        @{@"name": PXRString(active[@"name"]),
                                          @"arguments": active[@"arguments"] ?: @{}}));
            if (!PXRStreamEmit(options, sessionId, runId, @"tasks", step,
                               @{@"status": @"start",
                                 @"name": activeName ?: @"",
                                 @"arguments": active[@"arguments"] ?: @{}},
                               &streamError)) {
                return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
            }
            if (PXRAgentIsCancelled(options)) {
                return PXRAgentFail(options, sessionId, runId, @"AGENT_CANCELLED",
                                    @"agent: run cancelled", error);
            }
            PXRToolInvoke invoke = tool[@"invoke"];
            NSError *toolError = nil;
            id value = invoke != nil ? invoke(active[@"arguments"] ?: @{}, &toolError)
                                     : active[@"arguments"];
            id resultValue = toolError != nil ? [NSNull null] : (value ?: [NSNull null]);
            NSMutableDictionary *endData = [@{@"status": @"end",
                                              @"name": activeName ?: @"",
                                              @"result": resultValue} mutableCopy];
            if (toolError != nil) {
                NSString *code = PXRCodeFromError(toolError);
                NSString *messageText = toolError.localizedDescription;
                endData[@"error"] = messageText.length > 0
                    ? messageText : (code.length > 0 ? code : @"tool failed");
            }
            if (!PXRStreamEmit(options, sessionId, runId, @"tasks", step, endData,
                               &streamError)) {
                if (toolError == nil) {
                    return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
                }
            }
            if (toolError != nil) {
                return PXRAgentFail(options, sessionId, runId, PXRCodeFromError(toolError),
                                    toolError.localizedDescription ?: @"tool failed", error);
            }
            NSString *content = PXRJSONText(pii ? PXRRedactValue(resultValue) : resultValue, NULL) ?: @"null";
            [messages addObject:PXRMessageTool(content, PXRString(active[@"id"]))];
            if (!PXRStreamEmit(options, sessionId, runId, @"updates", step,
                               @{@"messages": @(messages.count),
                                 @"tool": activeName ?: @""},
                               &streamError)) {
                return PXRAgentStreamFail(options, sessionId, runId, streamError, error);
            }
        }
    }
    return PXRAgentFail(options, sessionId, runId, @"AGENT_MAX_STEPS", @"maximum steps exceeded", error);
    } @finally {
        PXRExecutionCorrelationLeave();
    }
}
