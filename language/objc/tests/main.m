#import <Foundation/Foundation.h>

#import "PraxoCore.h"
#import "PraxoJSON.h"
#import "PraxoWire.h"

static NSUInteger failures = 0;
static NSUInteger checks = 0;

void runJSONResultTests(void (*check)(BOOL, NSString *));
void runLifecycleTests(void (*check)(BOOL, NSString *));
void runPortableConfigTests(void (*check)(BOOL, NSString *));
void runPortableSharedTests(void (*check)(BOOL, NSString *));

void runSpec04Tests(NSString *specRoot, void (*check)(BOOL, NSString *));
void runCorrelation05Tests(NSString *specRoot, void (*check)(BOOL, NSString *));
void runCandidateTests(void (*check)(BOOL, NSString *)); void runExecutionTests(void (*check)(BOOL, NSString *)); void runCorrelationTests(void (*check)(BOOL, NSString *)); void runMiddlewareIntegrationTests(void (*check)(BOOL, NSString *)); void runOpenAIAdapterTests(void (*check)(BOOL, NSString *)); void runProviderAdapterTests(void (*check)(BOOL, NSString *)); void runHarmovelaTests(void (*check)(BOOL, NSString *)); void runKelivelaTests(void (*check)(BOOL, NSString *)); void runMcpTests(void (*check)(BOOL, NSString *)); void runOtelTests(void (*check)(BOOL, NSString *)); void runHttpDefaultTests(void (*check)(BOOL, NSString *)); void runRetrieverTests(void (*check)(BOOL, NSString *)); void runDelegationTests(void (*check)(BOOL, NSString *)); void runSessionCheckpointTests(void (*check)(BOOL, NSString *)); void runHitlTests(void (*check)(BOOL, NSString *)); void runPluginProcessTests(void (*check)(BOOL, NSString *));

static void check(BOOL condition, NSString *message) {
    checks++;
    if (!condition) {
        failures++;
        fprintf(stderr, "FAIL %s\n", message.UTF8String);
    }
}

static NSString *stringValue(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSInteger integerValue(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}

static NSArray *arrayValue(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSDictionary *objectValue(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : @{};
}

static NSDictionary<NSString *, id> *loadJSON(NSString *path) {
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:&error];
    if (text == nil) {
        fprintf(stderr, "cannot read %s: %s\n", path.UTF8String,
                error.description.UTF8String);
        return nil;
    }
    id value = nil;
    if (!PXRParseJSONText(text, &value, &error) ||
        ![value isKindOfClass:[NSDictionary class]]) {
        fprintf(stderr, "cannot parse %s: %s\n", path.UTF8String,
                error.description.UTF8String);
        return nil;
    }
    return value;
}

static NSArray<NSDictionary<NSString *, id> *> *vectors(NSDictionary *group) {
    id value = group[@"vectors"];
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static void runToolCall(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSString *operation = stringValue(input[@"operation"]);
    NSString *content = stringValue(input[@"content"]);
    if ([operation isEqualToString:@"strip"]) {
        check([PXRStripToolCallMarkup(content) isEqualToString:stringValue(expect[@"text"])],
              [identifier stringByAppendingString:@" strip result"]);
        return;
    }
    NSError *error = nil;
    NSDictionary *call = PXRParseToolCall(content, &error);
    if ([expect[@"nil"] boolValue]) {
        check(call == nil, [identifier stringByAppendingString:@" expected nil"]);
        return;
    }
    check(call != nil, [identifier stringByAppendingString:@" expected call"]);
    if (call == nil) {
        return;
    }
    check([call[@"name"] isEqual:expect[@"name"]],
          [identifier stringByAppendingString:@" name"]);
    check(PXRJSONEqual(call[@"input"], expect[@"input"]),
          [identifier stringByAppendingString:@" input"]);
}

static void runSchema(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSArray<NSString *> *paths = PXRValidateSchema(objectValue(input[@"schema"]), input[@"data"]);
    check((paths.count == 0) == [expect[@"valid"] boolValue],
          [identifier stringByAppendingString:@" validity"]);
    NSArray *expectedPaths = expect[@"errorPaths"];
    if ([expectedPaths isKindOfClass:[NSArray class]]) {
        check(PXRJSONEqual([paths sortedArrayUsingSelector:@selector(compare:)],
                           [expectedPaths sortedArrayUsingSelector:@selector(compare:)]),
              [identifier stringByAppendingString:@" error paths"]);
    }
}

static void runPlugin(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSString *raw = input[@"raw"];
    if (raw == nil) {
        raw = PXRJSONText(input[@"manifest"] ?: @{}, nil);
    }
    NSError *error = nil;
    NSDictionary *manifest = PXRParseManifest(raw, &error);
    BOOL valid = manifest != nil;
    check(valid == [expect[@"valid"] boolValue],
          [NSString stringWithFormat:@"%@ validity (%@)", identifier,
           error.description ?: @"no error"]);
    if (!valid) {
        return;
    }
    if (expect[@"id"] != nil) {
        check([manifest[@"id"] isEqual:expect[@"id"]],
              [identifier stringByAppendingString:@" id"]);
    }
    if (expect[@"kind"] != nil) {
        check([manifest[@"kind"] isEqual:expect[@"kind"]],
              [identifier stringByAppendingString:@" kind"]);
    }
}

static void runMemory(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSMutableDictionary *store = PXRMemoryStoreCreate();
    for (NSDictionary *put in arrayValue(input[@"puts"])) {
        NSDictionary *record = objectValue(put[@"record"]);
        PXRMemoryPut(store, stringValue(put[@"session"]),
                     PXRMemoryRecordCreate(stringValue(record[@"id"]),
                                           stringValue(record[@"frame"]),
                                           stringValue(record[@"content"]),
                                           record[@"createdAt"]));
    }
    NSArray *records = PXRMemorySearch(store, stringValue(input[@"session"]),
                                       stringValue(input[@"query"]),
                                       integerValue(input[@"limit"]));
    id ids = records.count > 0 ? [records valueForKey:@"id"] : [NSNull null];
    id contents = records.count > 0 ? [records valueForKey:@"content"] : [NSNull null];
    check(PXRJSONEqual(ids, expect[@"ids"]),
          [identifier stringByAppendingString:@" ids"]);
    check(PXRJSONEqual(contents, expect[@"contents"]),
          [identifier stringByAppendingString:@" contents"]);
}

static void runEvent(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSMutableArray<NSDictionary *> *events = [NSMutableArray array];
    for (NSString *type in arrayValue(input[@"events"])) {
        [events addObject:PXREventCreate(type, @"s1", nil, nil)];
    }
    if ([stringValue(input[@"sink"]) isEqualToString:@"multi"]) {
        NSInteger count = MAX(1, integerValue(input[@"sinkCount"]));
        NSMutableArray<PXREventSink> *sinks = [NSMutableArray array];
        NSMutableArray<NSMutableArray<NSString *> *> *types = [NSMutableArray array];
        for (NSInteger index = 0; index < count; index++) {
            NSMutableArray<NSString *> *sinkTypes = [NSMutableArray array];
            [types addObject:sinkTypes];
            [sinks addObject:^(NSDictionary *event) {
                [sinkTypes addObject:stringValue(event[@"type"])];
            }];
        }
        PXREventSink multi = PXRMultiSink(sinks);
        for (NSDictionary *event in events) {
            multi(event);
        }
        check(PXRJSONEqual(types, expect[@"perSink"]),
              [identifier stringByAppendingString:@" perSink"]);
        return;
    }
    NSMutableArray<NSString *> *delivered = [NSMutableArray array];
    PXREventSink sink = ^(NSDictionary *event) {
        [delivered addObject:stringValue(event[@"type"])];
    };
    PXREventSink filter = PXRFilterSink(sink, arrayValue(input[@"predicateTypes"]));
    for (NSDictionary *event in events) {
        filter(event);
    }
    id output = delivered.count > 0 ? delivered : [NSNull null];
    check(PXRJSONEqual(output, expect[@"delivered"]),
          [identifier stringByAppendingString:@" delivered"]);
}

static void runStream(NSDictionary<NSString *, id> *vector) {
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSArray *kinds = PXRStreamKinds();
    check(PXRJSONEqual(kinds, expect[@"kinds"]),
          [identifier stringByAppendingString:@" kinds"]);
}

static void runCheckpoint(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSMutableSet<NSString *> *allowlist = PXRCheckpointAllowlistCreate();
    for (NSString *type in arrayValue(input[@"registered"])) {
        PXRCheckpointRegister(allowlist, type);
    }
    NSString *operation = stringValue(input[@"operation"]);
    if (operation.length == 0) {
        operation = @"roundtrip";
    }
    NSString *type = stringValue(input[@"type"]);
    id value = input[@"value"] ?: [NSNull null];
    NSError *error = nil;
    if ([operation isEqualToString:@"roundtrip"]) {
        NSString *data = PXRCheckpointMarshal(allowlist, type, value, &error);
        id decoded = PXRCheckpointUnmarshal(allowlist, data, &error);
        check(PXRJSONEqual(decoded, expect[@"value"]),
              [identifier stringByAppendingString:@" value"]);
        return;
    }
    if ([operation isEqualToString:@"marshal"]) {
        PXRCheckpointMarshal(allowlist, type, value, &error);
    } else {
        NSString *envelope = PXRJSONText(@{@"type": type, @"data": value}, nil);
        PXRCheckpointUnmarshal(allowlist, envelope, &error);
    }
    check([PXRCodeFromError(error) isEqualToString:stringValue(expect[@"errorCode"])],
          [identifier stringByAppendingString:@" errorCode"]);
}

static void runPolicy(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSMutableArray<NSDictionary *> *grants = [NSMutableArray array];
    for (NSDictionary *item in arrayValue(input[@"grants"])) {
        [grants addObject:PXRPathGrantCreate(stringValue(item[@"root"]),
                                             stringValue(item[@"access"]))];
    }
    NSError *error = nil;
    NSArray *checker = PXRPathCheckerCreate(grants, &error);
    NSDictionary *decision = PXRPathCheck(checker, stringValue(input[@"target"]),
                                          stringValue(input[@"need"]), &error);
    if ([expect[@"error"] boolValue]) {
        check(decision == nil, [identifier stringByAppendingString:@" expected error"]);
        return;
    }
    check(decision != nil && [decision[@"allowed"] boolValue] == [expect[@"allowed"] boolValue],
          [identifier stringByAppendingString:@" allowed"]);
}

static void runContext(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSMutableArray<NSDictionary *> *messages = [NSMutableArray array];
    for (NSDictionary *item in arrayValue(input[@"messages"])) {
        [messages addObject:PXRMessageCreate(stringValue(item[@"role"]),
                                             stringValue(item[@"content"]))];
    }
    if ([stringValue(input[@"operation"]) isEqualToString:@"estimate"]) {
        check(PXREstimateTokens(messages) == integerValue(expect[@"tokens"]),
              [identifier stringByAppendingString:@" tokens"]);
        return;
    }
    BOOL ok = NO;
    NSArray *output = PXRCompactContext(objectValue(input[@"budget"]), messages, &ok);
    check(ok == [expect[@"ok"] boolValue],
          [identifier stringByAppendingString:@" ok"]);
    if (!ok) {
        return;
    }
    check(PXREstimateTokens(output) == integerValue(expect[@"tokens"]),
          [identifier stringByAppendingString:@" tokens"]);
    NSMutableArray *wire = [NSMutableArray array];
    for (NSDictionary *message in output) {
        [wire addObject:PXRMessageWire(message)];
    }
    check(PXRJSONEqual(wire, expect[@"messages"]),
          [identifier stringByAppendingString:@" messages"]);
}

static void runMiddleware(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    NSString *operation = stringValue(input[@"operation"]);
    if ([operation isEqualToString:@"pii"]) {
        check([PXRPIIRedact(stringValue(input[@"text"])) isEqualToString:stringValue(expect[@"text"])],
              [identifier stringByAppendingString:@" text"]);
    } else if ([operation isEqualToString:@"pii-value"]) {
        check(PXRJSONEqual(PXRRedactValue(input[@"value"]), expect[@"value"]),
              [identifier stringByAppendingString:@" value"]);
    } else if ([operation isEqualToString:@"structured"]) {
        NSString *repair = stringValue(input[@"repairOutput"]);
        PXRRepairer repairer = repair.length > 0
            ? ^NSString *(NSString *text) { return repair; }
            : nil;
        NSDictionary *config = PXRStructuredOutputCreate(objectValue(input[@"schema"]),
                                                         integerValue(input[@"maxRepairs"]),
                                                         repairer);
        NSError *error = nil;
        NSString *output = PXRStructuredApply(config, stringValue(input[@"output"]), &error);
        if ([expect[@"ok"] boolValue]) {
            check(output != nil && [output isEqualToString:stringValue(expect[@"output"])],
                  [identifier stringByAppendingString:@" output"]);
        } else {
            check([PXRCodeFromError(error) isEqualToString:stringValue(expect[@"errorCode"])],
                  [identifier stringByAppendingString:@" errorCode"]);
        }
    } else if ([operation isEqualToString:@"call-limit"]) {
        NSMutableDictionary *limit = PXRCallLimitCreate(integerValue(input[@"modelLimit"]),
                                                        integerValue(input[@"toolLimit"]));
        NSMutableArray<NSString *> *outcomes = [NSMutableArray array];
        for (NSString *kind in arrayValue(input[@"calls"])) {
            NSError *error = nil;
            BOOL ok = [kind isEqualToString:@"model"]
                ? PXRCallLimitModel(limit, &error)
                : PXRCallLimitTool(limit, &error);
            [outcomes addObject:ok ? @"ok" : PXRCodeFromError(error)];
        }
        check(PXRJSONEqual(outcomes, expect[@"outcomes"]),
              [identifier stringByAppendingString:@" outcomes"]);
    } else if ([operation isEqualToString:@"tool-selection"]) {
        NSMutableSet *selection = PXRToolSelectionCreate(arrayValue(input[@"selected"]));
        NSMutableArray *tools = [NSMutableArray array];
        for (NSString *name in arrayValue(input[@"tools"])) {
            [tools addObject:PXRToolSpecCreate(name, @"")];
        }
        NSArray *advertised = PXRSelectTools(selection, tools);
        NSMutableArray *names = [NSMutableArray array];
        for (NSDictionary *tool in advertised) {
            [names addObject:stringValue(tool[@"name"])];
        }
        check(PXRJSONEqual(names, expect[@"advertised"]),
              [identifier stringByAppendingString:@" advertised"]);
        NSError *error = nil;
        BOOL ok = PXRCheckToolSelected(selection, stringValue(input[@"requested"]), &error);
        check([(ok ? @"ok" : PXRCodeFromError(error)) isEqualToString:stringValue(expect[@"reject"])],
              [identifier stringByAppendingString:@" reject"]);
    } else if ([operation isEqualToString:@"fallback"]) {
        NSString *content = stringValue(input[@"fallbackContent"]);
        PXRModelGenerate model = PXRModelCreateFallback(PXRModelCreateFailing(),
                                                        PXRModelCreateStatic(content));
        NSDictionary *response = nil;
        model(PXRRequestCreate(@[], @[]), &response, nil);
        check([stringValue(response[@"message"][@"content"]) isEqualToString:content],
              [identifier stringByAppendingString:@" output"]);
    }
}

static void runAgentLoop(NSDictionary<NSString *, id> *vector) {
    NSDictionary *input = objectValue(vector[@"input"]);
    NSDictionary *expect = objectValue(vector[@"expect"]);
    NSString *identifier = stringValue(vector[@"id"]);
    __block NSUInteger invocations = 0;
    NSMutableArray<NSDictionary *> *tools = [NSMutableArray array];
    for (NSDictionary *item in arrayValue(input[@"tools"])) {
        [tools addObject:PXRToolCreate(stringValue(item[@"name"]),
                                       stringValue(item[@"description"]),
                                       ^id(NSDictionary *arguments, NSError **error) {
            invocations++;
            return arguments;
        })];
    }
    NSMutableArray<NSDictionary *> *script = [NSMutableArray array];
    for (NSDictionary *item in arrayValue(input[@"script"])) {
        NSMutableArray<NSDictionary *> *calls = [NSMutableArray array];
        for (NSDictionary *call in arrayValue(item[@"toolCalls"])) {
            [calls addObject:PXRToolCallCreate(stringValue(call[@"id"]),
                                               stringValue(call[@"name"]),
                                               objectValue(call[@"arguments"]))];
        }
        [script addObject:PXRResponseCreate(
            PXRMessageAssistant(stringValue(item[@"content"]), calls),
            PXRUsageCreate(integerValue(item[@"inputTokens"]),
                           integerValue(item[@"outputTokens"])))];
    }
    PXRModelGenerate model = PXRModelCreateScripted(script);
    NSMutableDictionary *options = PXRAgentOptionsCreate(model);
    options[@"tools"] = tools;
    options[@"maxSteps"] = input[@"maxSteps"] ?: @0;
    options[@"maxTokens"] = input[@"maxTokens"] ?: @0;
    NSMutableArray<NSString *> *eventTypes = [NSMutableArray array];
    options[@"events"] = ^(NSDictionary *event) {
        [eventTypes addObject:stringValue(event[@"type"])];
    };
    NSError *error = nil;
    NSDictionary *result = PXRAgentRun(options, PXRSessionCreate(@"s1", @[]),
                                       stringValue(input[@"prompt"]), &error);
    if ([expect[@"error"] boolValue]) {
        check(result == nil, [identifier stringByAppendingString:@" expected error"]);
        if (expect[@"errorCode"] != nil) {
            check([PXRCodeFromError(error) isEqualToString:stringValue(expect[@"errorCode"])],
                  [identifier stringByAppendingString:@" errorCode"]);
        }
    } else {
        check(result != nil, [identifier stringByAppendingString:@" expected success"]);
        check([stringValue(result[@"output"]) isEqualToString:stringValue(expect[@"output"])],
              [identifier stringByAppendingString:@" output"]);
        check(integerValue(result[@"steps"]) == integerValue(expect[@"steps"]),
              [identifier stringByAppendingString:@" steps"]);
    }
    check((NSInteger)invocations == integerValue(expect[@"toolInvocations"]),
          [identifier stringByAppendingString:@" tool invocations"]);
    id events = eventTypes.count > 0 ? eventTypes : [NSNull null];
    check(PXRJSONEqual(events, expect[@"events"]),
          [identifier stringByAppendingString:@" events"]);
}

static void runSafeDefaultGuardTests(void (*check)(BOOL, NSString *)) {
    NSError *error = nil;
    NSMutableDictionary *defaults = PXRAgentOptionsCreate(PXRModelCreateStatic(@"ok"));
    check(![defaults[@"requirePolicy"] boolValue] &&
          ![defaults[@"requireToolScope"] boolValue],
          @"safe-default guards off by default");
    check(PXRAgentRun(defaults, PXRSessionCreate(@"s1", @[]), @"go", &error) != nil &&
          error == nil,
          @"defaults preserve behavior");

    NSMutableDictionary *policyOpen = PXRAgentOptionsCreate(PXRModelCreateStatic(@"ok"));
    policyOpen[@"requirePolicy"] = @YES;
    error = nil;
    check(PXRAgentRun(policyOpen, PXRSessionCreate(@"s1", @[]), @"go", &error) == nil,
          @"require policy rejects missing policy");
    check([PXRCodeFromError(error) isEqualToString:@"AGENT_INVALID_OPTIONS"],
          @"require policy error code");

    policyOpen[@"policy"] = ^id(NSDictionary *action) {
        (void)action;
        return PXRDecisionCreate(YES, @"ok");
    };
    error = nil;
    check(PXRAgentRun(policyOpen, PXRSessionCreate(@"s1", @[]), @"go", &error) != nil,
          @"require policy accepts configured policy");

    NSMutableDictionary *scopeOpen = PXRAgentOptionsCreate(PXRModelCreateStatic(@"ok"));
    scopeOpen[@"requireToolScope"] = @YES;
    error = nil;
    check(PXRAgentRun(scopeOpen, PXRSessionCreate(@"s1", @[]), @"go", &error) == nil,
          @"require tool scope rejects empty allowed tools");
    check([PXRCodeFromError(error) isEqualToString:@"AGENT_INVALID_OPTIONS"],
          @"require tool scope error code");

    scopeOpen[@"toolSelection"] = PXRToolSelectionCreate(@[@"echo"]);
    error = nil;
    check(PXRAgentRun(scopeOpen, PXRSessionCreate(@"s1", @[]), @"go", &error) != nil,
          @"require tool scope accepts allowed tools");
}

static void runPolicyDecisionTests(void (*check)(BOOL, NSString *)) {
    NSArray *malformed = @[
        [NSNull null], @"allow", @1, @{@"allowed": @1},
        @{@"allowed": @"YES"}, @{@"allowed": @YES, @"reason": @42},
        @{@"reason": @"missing allowed"}
    ];
    NSUInteger index = 0;
    for (id outcome in malformed) {
        __block NSInteger modelCalls = 0;
        PXRModelGenerate model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            modelCalls++;
            *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]), PXRUsageCreate(0, 0));
            return YES;
        };
        NSMutableDictionary *options = PXRAgentOptionsCreate(model);
        options[@"requirePolicy"] = @YES;
        options[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            return outcome;
        };
        NSError *error = nil;
        NSDictionary *result = PXRAgentRun(options, PXRSessionCreate(@"policy-invalid", @[]), @"go", &error);
        check(result == nil && [PXRCodeFromError(error) isEqualToString:@"POLICY_ERROR"],
              [NSString stringWithFormat:@"malformed policy decision %lu rejected", (unsigned long)index]);
        check(modelCalls == 0, @"malformed policy decision zero model calls");
        index++;
    }

    {
        __block NSInteger modelCalls = 0;
        PXRModelGenerate model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            modelCalls++;
            return NO;
        };
        NSMutableDictionary *options = PXRAgentOptionsCreate(model);
        options[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            return nil;
        };
        NSError *error = nil;
        check(PXRAgentRun(options, PXRSessionCreate(@"policy-nil", @[]), @"go", &error) == nil &&
              [PXRCodeFromError(error) isEqualToString:@"POLICY_ERROR"] && modelCalls == 0,
              @"nil policy decision rejected");
    }

    {
        __block NSInteger modelCalls = 0;
        PXRModelGenerate model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            modelCalls++;
            return NO;
        };
        NSMutableDictionary *options = PXRAgentOptionsCreate(model);
        options[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            @throw [NSException exceptionWithName:@"Policy" reason:@"backend unavailable" userInfo:nil];
        };
        NSError *error = nil;
        check(PXRAgentRun(options, PXRSessionCreate(@"policy-throw", @[]), @"go", &error) == nil &&
              [PXRCodeFromError(error) isEqualToString:@"POLICY_ERROR"] && modelCalls == 0,
              @"throwing policy decision classified");
    }

    {
        NSMutableDictionary *options = PXRAgentOptionsCreate(PXRModelCreateStatic(@"done"));
        options[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            return PXRDecisionCreate(NO, @"private deny reason");
        };
        NSError *error = nil;
        check(PXRAgentRun(options, PXRSessionCreate(@"policy-deny", @[]), @"go", &error) == nil &&
              [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_DENIED"],
              @"valid policy denial distinguished");
    }

    {
        __block NSInteger toolCalls = 0;
        NSMutableDictionary *options = PXRAgentOptionsCreate(PXRModelCreateScripted(@[
            PXRResponseCreate(PXRMessageAssistant(@"", @[PXRToolCallCreate(@"c1", @"echo", @{})]),
                              PXRUsageCreate(0, 0))
        ]));
        options[@"tools"] = @[PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **error) {
            toolCalls++;
            return arguments;
        })];
        options[@"toolSelection"] = PXRToolSelectionCreate(@[@"echo"]);
        options[@"middleware"] = @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            (void)runId; (void)sessionId;
            call[@"arguments"] = @{@"edited": @YES};
        }];
        options[@"policy"] = ^id(NSDictionary *action) {
            if ([action[@"kind"] isEqual:@"tool.invoke"]) {
                id arguments = action[@"arguments"];
                if ([arguments isKindOfClass:[NSDictionary class]] && arguments[@"edited"] != nil) {
                    return nil;
                }
            }
            return PXRDecisionCreate(YES, @"");
        };
        NSError *error = nil;
        check(PXRAgentRun(options, PXRSessionCreate(@"policy-edit", @[]), @"go", &error) == nil &&
              [PXRCodeFromError(error) isEqualToString:@"POLICY_ERROR"] && toolCalls == 0,
              @"malformed final policy decision rejected with zero effects");
    }
}

static NSArray<NSString *> *patternErrors(NSString *pattern, NSString *value) {
    return PXRValidateSchema(@{@"type": @"string", @"pattern": pattern}, value);
}

static void runPortablePatternTests(void (*check)(BOOL, NSString *)) {
    NSArray<NSArray<NSString *> *> *matches = @[
        @[@"^a+$", @"aaa"],
        @[@"^a$", @"a"],
        @[@"a$", @"ba"],
        @[@"^a", @"ab"],
        @[@"^.$", @"\U0001F600"],
        @[@"^..$", @"\u00E9\u4F60"],
        @[@"^\\d+$", @"123"],
        @[@"^\\w+$", @"abc_1"],
        @[@"^\\W+$", @"\u00E9\u4F60"],
        @[@"^\\s+$", @" \t\n\f\r"],
        @[@"^\\bfoo\\b$", @"foo"],
        @[@"^\u00E9$", @"\u00E9"],
        @[@"^[\u00E9]$", @"\u00E9"],
        @[@"^[\u03B1-\u03C9]$", @"\u03B2"],
        @[@"^[^a]$", @"\u00E9"],
        @[@"^\\x41$", @"A"],
        @[@"^a\\.b$", @"a.b"],
        @[@"^a+?$", @"aaa"],
        @[@"^a{2,3}?$", @"aa"],
        @[@"^a{2,}$", @"aaaa"],
        @[@"^a{1,1000}$", [@"" stringByPaddingToLength:1000
                                             withString:@"a"
                                          startingAtIndex:0]],
        @[@"^a+a+a+b$", @"aaab"],
    ];
    for (NSArray<NSString *> *item in matches) {
        check(patternErrors(item[0], item[1]).count == 0,
              [NSString stringWithFormat:@"portable pattern match: %@", item[0]]);
    }
    NSArray<NSArray<NSString *> *> *realWorld = @[
        @[@"^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)*\\.v[0-9]+$",
          @"com.example.echo.v1"],
        @[@"^[0-9]+\\.[0-9]+\\.[0-9]+$", @"1.2.3"],
        @[@"^[A-Za-z_][A-Za-z0-9_]*$", @"API_KEY_1"],
        @[@"^https?://", @"https://example.com"],
        @[@"^(foo|bar)+$", @"foobar"],
        @[@"^(ab+c)+$", @"abbcabc"],
        @[@"^[a-z]+([0-9]+)?$", @"abc123"],
        @[@"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$",
          @"a.b+tag@example.com"],
        @[@"^\\d{4}-\\d{2}-\\d{2}$", @"2026-12-18"],
    ];
    for (NSArray<NSString *> *item in realWorld) {
        check(patternErrors(item[0], item[1]).count == 0,
              [NSString stringWithFormat:@"real-world pattern: %@", item[0]]);
    }
    NSArray<NSArray<NSString *> *> *mismatches = @[
        @[@"^a+$", @"b"],
        @[@"^a+$", @"aaa\n"],
        @[@"^a$", @"a\n"],
        @[@"a$", @"a\n"],
        @[@"^a", @"ba"],
        @[@"^.$", @"\n"],
        @[@"^\\d+$", @"\u0663"],
        @[@"^\\w+$", @"caf\u00E9"],
        @[@"^\\W+$", @"a"],
        @[@"^\\s+$", @"\u00A0"],
        @[@"^\\bfoo\\b$", @"\u00E9foo"],
        @[@"^\u00E9$", @"e"],
        @[@"^[^a]$", @"a"],
        @[@"^a\\.b$", @"axb"],
        @[@"^a{2,3}?$", @"aaaa"],
    ];
    for (NSArray<NSString *> *item in mismatches) {
        check(patternErrors(item[0], item[1]).count == 1,
              [NSString stringWithFormat:@"portable pattern mismatch: %@", item[0]]);
    }
    NSString *nested = [[@"" stringByPaddingToLength:40
                                            withString:@"("
                                         startingAtIndex:0]
        stringByAppendingFormat:@"a%@",
        [@"" stringByPaddingToLength:40 withString:@")" startingAtIndex:0]];
    NSArray<NSString *> *pathological = @[
        @"(a+)+$", @"(a*)*", @"(a|a)+$", @"(a|aa)+$", @"(a?)+",
        @"(\\w+|\\d+)+$", @"a+a+a+a+b", @"(a{2,3})+", nested,
    ];
    for (NSString *pattern in pathological) {
        check(patternErrors(pattern, @"aaaa").count == 1,
              [NSString stringWithFormat:@"pathological pattern: %@", pattern]);
    }
    NSArray<NSString *> *unsupported = @[
        @"a(?=b)", @"(?!a)", @"(?<=a)b", @"(?<!a)b", @"(a)\\1",
        @"(?i)a", @"(?P<name>a)", @"[[:alpha:]]", @"a++", @"a*+",
        @"\\q", @"\\p{L}", @"\\P{L}", @"\\A", @"a\\z", @"\\v", @"\\a",
        @"\\x{41}", @"a{1001}", @"a**", @"(?:a", @"a)", @"[abc",
        @"[]", @"[^]", @"(a|", @"\\", @"[\\D]", @"[\\b]", @"a{3,2}",
        @"a{,2}",
    ];
    for (NSString *pattern in unsupported) {
        check(patternErrors(pattern, @"aaaa").count == 1,
              [NSString stringWithFormat:@"unsupported pattern: %@", pattern]);
    }

    NSDictionary *maxZero = @{@"type": @"number", @"maximum": @0};
    check(PXRValidateSchema(maxZero, @5).count == 0,
          @"schema maximum zero unset");
    NSDictionary *bareEnum = @{@"enum": @[@"a"]};
    check(PXRValidateSchema(bareEnum, @"a").count == 0,
          @"schema bare enum match");
    check(PXRValidateSchema(bareEnum, @"b").count == 1,
          @"schema bare enum reject");
    NSDictionary *numericEnum = @{@"enum": @[@1]};
    check(PXRValidateSchema(numericEnum, @1.0).count == 0,
          @"schema numeric enum equality");
    check(PXRValidateSchema(numericEnum, @YES).count == 1,
          @"schema numeric enum boolean distinct");
    NSDictionary *unicodeLength = @{
        @"type": @"string", @"minLength": @2, @"maxLength": @2,
    };
    check(PXRValidateSchema(unicodeLength, @"\u4F60\u597D").count == 0,
          @"schema unicode length two");
    check(PXRValidateSchema(unicodeLength, @"\U0001F600").count == 1,
          @"schema unicode length emoji one code point");

    NSArray *invalidShapes = @[
        (id)@[],
        @{@"type": @42},
        @{@"required": @YES},
        @{@"properties": @[]},
        @{@"items": @NO},
        @{@"minimum": @"x"},
        @{@"minimum": @YES},
        @{@"maxLength": @"x"},
        @{@"minLength": @1.5},
        @{@"enum": @{}},
        @{@"pattern": @42},
        @{@"properties": @{@"absent": @{@"type": @42}}},
        @{@"required": @[@"a", @1]},
    ];
    for (id schema in invalidShapes) {
        NSArray<NSString *> *errors = PXRValidateSchema(schema, [NSNull null]);
        check(errors.count == 1 && [errors[0] isEqualToString:@"$"],
              @"malformed schema rejected");
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *spec = argc > 1
            ? [NSString stringWithUTF8String:argv[1]]
            : @"../../spec";
        NSString *version = PXRSpecVersion;
        NSString *vectorsDir = @"vectors";
        NSDictionary *catalog = loadJSON([spec stringByAppendingPathComponent:
            @"contract-versions.json"]);
        NSDictionary *entry = catalog[@"versions"][version];
        NSString *configured = entry[@"vectors"];
        if ([configured isKindOfClass:[NSString class]] && configured.length > 0) {
            vectorsDir = configured;
        }
        {
            id decoded = nil;
            NSError *jsonError = nil;
            BOOL ok = PXRParseJSONText(@"\"\\ud83d\\ude00\"", &decoded, &jsonError);
            check(ok && [decoded isKindOfClass:[NSString class]] &&
                  PXRCodePointCount(decoded) == 1, @"json surrogate pair");
            id lone = nil;
            BOOL loneOk = PXRParseJSONText(@"\"\\ud83d\"", &lone, &jsonError);
            check(!loneOk, @"json lone surrogate rejected");
        }
        NSArray<NSString *> *groups = @[
            @"toolcall", @"jsonschema", @"plugin", @"memory", @"event",
            @"stream", @"checkpoint", @"policy", @"context", @"middleware",
            @"agent-loop"
        ];
        for (NSString *group in groups) {
            NSDictionary *file = loadJSON([spec stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@/%@.json", vectorsDir, group]]);
            if (file == nil) {
                return 1;
            }
            if (![file[@"group"] isEqualToString:group] ||
                ![file[@"specVersion"] isEqualToString:version]) {
                return 1;
            }
            NSArray<NSDictionary<NSString *, id> *> *items = vectors(file);
            if (items.count == 0) {
                return 1;
            }
            for (NSDictionary *vector in items) {
                if ([group isEqualToString:@"toolcall"]) {
                    runToolCall(vector);
                } else if ([group isEqualToString:@"jsonschema"]) {
                    runSchema(vector);
                } else if ([group isEqualToString:@"plugin"]) {
                    runPlugin(vector);
                } else if ([group isEqualToString:@"memory"]) {
                    runMemory(vector);
                } else if ([group isEqualToString:@"event"]) {
                    runEvent(vector);
                } else if ([group isEqualToString:@"stream"]) {
                    runStream(vector);
                } else if ([group isEqualToString:@"checkpoint"]) {
                    runCheckpoint(vector);
                } else if ([group isEqualToString:@"policy"]) {
                    runPolicy(vector);
                } else if ([group isEqualToString:@"context"]) {
                    runContext(vector);
                } else if ([group isEqualToString:@"middleware"]) {
                    runMiddleware(vector);
                } else if ([group isEqualToString:@"agent-loop"]) {
                    runAgentLoop(vector);
                }
            }
        }
        {
            id untyped = nil;
            id numberEnum = nil;
            id objectEnum = nil;
            NSError *schemaError = nil;
            check(PXRParseJSONText(@"{\"enum\":[\"a\",null,{\"x\":1},[1]]}", &untyped, &schemaError)
                  && PXRValidateSchema(untyped, @"a").count == 0
                  && PXRValidateSchema(untyped, [NSNull null]).count == 0
                  && PXRValidateSchema(untyped, @{@"x": @1.0}).count == 0
                  && PXRValidateSchema(untyped, @[@1.0]).count == 0
                  && PXRValidateSchema(untyped, @"b").count == 1,
                  @"schema untyped enum");
            check(PXRParseJSONText(@"{\"enum\":[]}", &untyped, &schemaError)
                  && PXRValidateSchema(untyped, @"b").count == 0,
                  @"schema empty enum");
            check(PXRParseJSONText(@"{\"type\":\"number\",\"enum\":[1]}", &numberEnum, &schemaError)
                  && PXRValidateSchema(numberEnum, @1.0).count == 0
                  && PXRValidateSchema(numberEnum, @YES).count == 1,
                  @"schema numeric enum");
            check(PXRParseJSONText(@"{\"type\":\"object\",\"enum\":[{\"x\":1}]}", &objectEnum, &schemaError)
                  && PXRValidateSchema(objectEnum, @{@"x": @1.0}).count == 0,
                  @"schema object enum");
            check(PXRParseJSONText(@"{\"type\":\"string\",\"minLength\":-1}", &untyped, &schemaError)
                  && PXRValidateSchema(untyped, @"a").count == 0,
                  @"schema negative length ignored");
            check(PXRParseJSONText(@"{\"type\":\"string\",\"pattern\":\"^(a|b)+$\"}", &untyped, &schemaError)
                  && PXRValidateSchema(untyped, @"abab").count == 0
                  && PXRValidateSchema(untyped, @"abc").count == 1,
                  @"schema alternation pattern");
            check(PXRParseJSONText(@"{\"type\":\"string\",\"pattern\":\"^é$\"}", &untyped, &schemaError)
                  && PXRValidateSchema(untyped, @"é").count == 0,
                  @"schema unicode pattern");
        }
        runJSONResultTests(check);
        runPortableConfigTests(check);
        runPortableSharedTests(check);
        runSpec04Tests(spec, check);
        runCorrelation05Tests(spec, check);
        runCandidateTests(check);
        runLifecycleTests(check);
        runExecutionTests(check);
        runCorrelationTests(check);
        runMiddlewareIntegrationTests(check);
        runOpenAIAdapterTests(check);
        runProviderAdapterTests(check);
        runHarmovelaTests(check);
        runKelivelaTests(check);
        runMcpTests(check);
        runOtelTests(check);
        runHttpDefaultTests(check);
        runRetrieverTests(check);
        runDelegationTests(check);
        runSessionCheckpointTests(check);
        runHitlTests(check);
        runPluginProcessTests(check);
        runSafeDefaultGuardTests(check);
        runPolicyDecisionTests(check);
        runPortablePatternTests(check);
        NSArray *relativeChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(@"allowed", @"read")], nil);
        check(!PXRPathAllowed(relativeChecker, @"../allowed/secret", @"read"),
              @"relative target outside root");
        check(!PXRPathAllowed(relativeChecker, @"a/../../allowed/secret", @"read"),
              @"relative target with unmatched parent outside root");
        check(PXRPathAllowed(relativeChecker, @"a/../allowed/secret", @"read"),
              @"relative target with canceled component inside root");
        NSArray *parentChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(@"../../allowed", @"read")], nil);
        check(PXRPathAllowed(parentChecker, @"../../allowed/secret", @"read"),
              @"relative root retains consecutive parents");
        check(!PXRPathAllowed(parentChecker, @"../allowed/secret", @"read"),
              @"relative root distinguishes parent depth");
        NSArray *absoluteChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(@"/allowed", @"read")], nil);
        check(PXRPathAllowed(absoluteChecker, @"/../../allowed/secret", @"read"),
              @"absolute target clamps parents at root");
        NSError *emptyGrantError = nil;
        check(PXRPathCheckerCreate(@[PXRPathGrantCreate(@"", @"read")], &emptyGrantError) == nil
              && emptyGrantError != nil, @"empty path grant rejected");
        NSArray *currentChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(@".", @"read")], nil);
        check(PXRPathAllowed(currentChecker, @"inside/file", @"read"),
              @"current directory permits relative descendant");
        check(!PXRPathAllowed(currentChecker, @"/outside", @"read"),
              @"current directory rejects absolute target");
        check(!PXRPathAllowed(currentChecker, @"../outside", @"read"),
              @"current directory rejects parent target");
#if !defined(_WIN32)
        NSArray *rootChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(@"/", @"read")], nil);
        check(PXRPathAllowed(rootChecker, @"/outside", @"read"),
              @"filesystem root permits descendants");
#endif
        NSFileManager *manager = [NSFileManager defaultManager];
        NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"praxo-path-%@", [NSUUID UUID].UUIDString]];
        NSString *allowed = [base stringByAppendingPathComponent:@"allowed"];
        NSString *outside = [base stringByAppendingPathComponent:@"outside/subdir"];
        [manager createDirectoryAtPath:allowed withIntermediateDirectories:YES attributes:nil error:nil];
        [manager createDirectoryAtPath:outside withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *linkPath = [allowed stringByAppendingPathComponent:@"link"];
        NSError *linkError = nil;
        BOOL linked = [manager createSymbolicLinkAtPath:linkPath
                                   withDestinationPath:outside error:&linkError];
        if (linked) {
            NSArray *linkChecker = PXRPathCheckerCreate(@[PXRPathGrantCreate(allowed, @"readwrite")], nil);
            check(PXRPathAllowed(linkChecker, [allowed stringByAppendingPathComponent:@"file"], @"read"),
                  @"path inside granted link root");
            NSString *escaping = [NSString stringWithFormat:@"%@/link/../file", allowed];
            check(!PXRPathAllowed(linkChecker, escaping, @"read"),
                  @"symlink followed before parent component");
        }
        [manager removeItemAtPath:base error:nil];
        id value = nil;
        NSError *error = nil;
        check(!PXRParseJSONText(@"{\"a\":1}\n{}", &value, &error),
              @"trailing JSON must be rejected");
        check(!PXRParseJSONText(@"{\"a\":1,\"a\":2}", &value, &error),
              @"duplicate JSON keys must be rejected");
        printf("%s: %lu checks, %lu failures\n",
               failures == 0 ? "ok" : "failed",
               (unsigned long)checks, (unsigned long)failures);
    }
    return failures == 0 ? 0 : 1;
}
