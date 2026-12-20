#import <Foundation/Foundation.h>

#import "PraxoCandidate.h"

static void (*executionCheck)(BOOL, NSString *);

static NSDictionary *executionRun(PXRCandidateOptions *options, NSError **error) {
    return [[[PXRCandidateRunner alloc] initWithOptions:options]
        runSession:PXRSessionCreate(@"execution", @[])
             prompt:@"go"
              error:error];
}

static PXRModelGenerate executionStatic(NSString *content) {
    return ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        if (response != NULL) {
            *response = PXRResponseCreate(PXRMessageAssistant(content, @[]),
                                          PXRUsageCreate(0, 0));
        }
        return YES;
    };
}

static PXRModelGenerate executionSequence(NSArray<NSDictionary *> *responses,
                                          NSMutableArray *requests) {
    __block NSInteger index = 0;
    return ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        if (requests != nil) {
            [requests addObject:request[@"messages"] ?: @[]];
        }
        if (index >= (NSInteger)responses.count) {
            if (error != NULL) {
                *error = PXRCoreError(@"AGENT_MODEL_FAILED", @"sequence exhausted");
            }
            return NO;
        }
        NSDictionary *next = responses[(NSUInteger)index];
        index++;
        if (response != NULL) {
            *response = next;
        }
        return YES;
    };
}

static NSArray *executionToolMessages(NSArray<NSDictionary *> *messages) {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *message in messages) {
        if ([message[@"role"] isEqualToString:@"tool"]) {
            [ids addObject:message[@"toolId"] ?: @""];
        }
    }
    return ids;
}

static NSDictionary *executionAssistant(NSArray<NSDictionary *> *messages) {
    NSDictionary *found = nil;
    for (NSDictionary *message in messages) {
        NSArray *calls = [message[@"toolCalls"] isKindOfClass:[NSArray class]]
            ? message[@"toolCalls"] : @[];
        if ([message[@"role"] isEqualToString:@"assistant"] && calls.count > 0) {
            found = message;
        }
    }
    return found;
}

static BOOL executionContains(NSArray<NSString *> *values, NSString *value) {
    for (NSString *candidate in values) {
        if ([candidate isEqualToString:value]) {
            return YES;
        }
    }
    return NO;
}

static NSUInteger executionTerminalCount(NSArray<NSString *> *types) {
    NSUInteger count = 0;
    for (NSString *type in types) {
        if ([type isEqualToString:@"run.completed"] ||
            [type isEqualToString:@"run.failed"]) {
            count++;
        }
    }
    return count;
}

static void exec01EffectiveHistory(void) {
    __block NSInteger echoCalls = 0;
    __block NSInteger replacementCalls = 0;
    __block NSInteger otherCalls = 0;
    __block NSDictionary *replacementArguments = nil;
    NSMutableArray *requests = [NSMutableArray array];
    NSDictionary *proposal = PXRMessageAssistant(@"proposal", @[
        PXRToolCallCreate(@"c1", @"echo", @{@"value": @{@"text": @"original"}}),
        PXRToolCallCreate(@"c2", @"other", @{@"value": @"untouched"}),
    ]);
    PXRModelGenerate model = executionSequence(@[
        PXRResponseCreate(proposal, PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"final", @[]), PXRUsageCreate(0, 0)),
    ], requests);
    PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:model];
    options.allowWithoutPolicy = YES;
    options.toolScope = @[@"echo", @"replacement", @"other"];
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    options.legacyOptions[@"tools"] = @[
        PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **error) {
            echoCalls++;
            return @"original";
        }),
        PXRToolCreate(@"replacement", @"", ^id(NSDictionary *arguments, NSError **error) {
            replacementCalls++;
            replacementArguments = arguments;
            return @"replacement";
        }),
        PXRToolCreate(@"other", @"", ^id(NSDictionary *arguments, NSError **error) {
            otherCalls++;
            return arguments;
        }),
    ];
    options.legacyOptions[@"middleware"] =
        @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            if (![call[@"id"] isEqualToString:@"c1"]) {
                return;
            }
            call[@"id"] = @"replacement-id";
            call[@"name"] = @"replacement";
            call[@"arguments"] = @{@"value": @{@"text": @"edited"}};
        }];
    NSError *error = nil;
    NSDictionary *result = executionRun(options, &error);
    executionCheck(result != nil && [result[@"output"] isEqualToString:@"final"],
                   @"EXEC-01 final output");
    executionCheck(echoCalls == 0 && replacementCalls == 1 && otherCalls == 1,
                   @"EXEC-01 effective tool invoked");
    executionCheck([replacementArguments[@"value"][@"text"] isEqualToString:@"edited"],
                   @"EXEC-01 effective arguments");
    executionCheck([proposal[@"toolCalls"][0][@"id"] isEqualToString:@"c1"],
                   @"EXEC-01 proposal not mutated");
    NSArray *history = requests.lastObject;
    NSDictionary *assistant = executionAssistant(history);
    NSArray *calls = assistant[@"toolCalls"];
    executionCheck(calls.count == 2, @"EXEC-01 record count");
    executionCheck([calls[0][@"id"] isEqualToString:@"replacement-id"] &&
                       [calls[0][@"name"] isEqualToString:@"replacement"] &&
                       [calls[0][@"arguments"][@"value"][@"text"] isEqualToString:@"edited"],
                   @"EXEC-01 effective first call history");
    executionCheck([calls[1][@"id"] isEqualToString:@"c2"] &&
                       [calls[1][@"name"] isEqualToString:@"other"],
                   @"EXEC-01 untouched second call history");
    NSArray *toolIds = executionToolMessages(history);
    executionCheck(toolIds.count == 2 &&
                       [toolIds[0] isEqualToString:@"replacement-id"] &&
                       [toolIds[1] isEqualToString:@"c2"],
                   @"EXEC-01 results paired by final id");
}

static void exec01HitlHistory(void) {
    __block NSDictionary *invokedArguments = nil;
    NSMutableArray *requests = [NSMutableArray array];
    NSDictionary *proposal = PXRMessageAssistant(@"proposal", @[
        PXRToolCallCreate(@"c1", @"echo", @{@"text": @"original"}),
    ]);
    PXRModelGenerate model = executionSequence(@[
        PXRResponseCreate(proposal, PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"final", @[]), PXRUsageCreate(0, 0)),
    ], requests);
    PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:model];
    options.allowWithoutPolicy = YES;
    options.toolScope = @[@"echo"];
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    options.legacyOptions[@"tools"] = @[
        PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **error) {
            invokedArguments = arguments;
            return @"hitl";
        }),
    ];
    options.legacyOptions[@"interruptOn"] = @[@"echo"];
    options.legacyOptions[@"onInterruptDecision"] = ^NSDictionary *(NSDictionary *interrupt) {
        return PXRInterruptDecisionCreate(PXRInterruptEdit, @{@"text": @"approved"}, nil, nil);
    };
    NSError *error = nil;
    NSDictionary *result = executionRun(options, &error);
    executionCheck(result != nil && [result[@"output"] isEqualToString:@"final"],
                   @"EXEC-01 hitl final output");
    executionCheck([invokedArguments[@"text"] isEqualToString:@"approved"],
                   @"EXEC-01 hitl arguments");
    executionCheck([proposal[@"toolCalls"][0][@"arguments"][@"text"] isEqualToString:@"original"],
                   @"EXEC-01 hitl proposal not mutated");
    NSArray *history = requests.lastObject;
    NSDictionary *assistant = executionAssistant(history);
    NSArray *calls = assistant[@"toolCalls"];
    executionCheck(calls.count == 1 &&
                       [calls[0][@"id"] isEqualToString:@"c1"] &&
                       [calls[0][@"arguments"][@"text"] isEqualToString:@"approved"],
                   @"EXEC-01 hitl effective history");
    NSArray *toolIds = executionToolMessages(history);
    executionCheck(toolIds.count == 1 && [toolIds[0] isEqualToString:@"c1"],
                   @"EXEC-01 hitl result id");
}

static void exec02ModelMiddleware(void) {
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    PXRModelGenerate model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        id onDelta = request[@"onDelta"];
        if (onDelta != nil) {
            ((void (^)(id))onDelta)(@"delta");
        }
        if (response != NULL) {
            *response = PXRResponseCreate(PXRMessageAssistant(@"streamed", @[]),
                                          PXRUsageCreate(0, 0));
        }
        return YES;
    };
    PXRModelMiddleware first = ^BOOL(NSString *kind, NSDictionary *request, id onDelta,
                                     PXRModelHandler next, NSDictionary **response,
                                     NSError **error) {
        [order addObject:[@"first:" stringByAppendingString:kind]];
        return next(kind, request, onDelta, response, error);
    };
    PXRModelMiddleware second = ^BOOL(NSString *kind, NSDictionary *request, id onDelta,
                                      PXRModelHandler next, NSDictionary **response,
                                      NSError **error) {
        [order addObject:[@"second:" stringByAppendingString:kind]];
        return next(kind, request, onDelta, response, error);
    };
    PXRCandidateOptions *plain = [PXRCandidateOptions optionsWithModel:model];
    plain.allowWithoutPolicy = YES;
    plain.toolScope = @[];
    plain.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    plain.modelMiddleware = @[first, second];
    NSError *error = nil;
    NSDictionary *plainResult = executionRun(plain, &error);
    executionCheck(plainResult != nil &&
                       [order componentsJoinedByString:@","].length > 0 &&
                       [[order componentsJoinedByString:@","]
                           isEqualToString:@"first:generate,second:generate"],
                   @"EXEC-02 non-stream middleware order");
    [order removeAllObjects];
    PXRCandidateOptions *streaming = [PXRCandidateOptions optionsWithModel:model];
    streaming.allowWithoutPolicy = YES;
    streaming.toolScope = @[];
    streaming.streamingSupported = YES;
    streaming.onDelta = ^(id delta) {};
    streaming.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    streaming.modelMiddleware = @[first, second];
    error = nil;
    NSDictionary *streamResult = executionRun(streaming, &error);
    executionCheck(streamResult != nil &&
                       [[order componentsJoinedByString:@","]
                           isEqualToString:@"first:stream,second:stream"],
                   @"EXEC-02 stream middleware order");
}

static void exec03BatchOutcomes(void) {
    NSError *native = [NSError errorWithDomain:@"tool.native"
                                          code:9
                                      userInfo:@{NSLocalizedDescriptionKey: @"boom"}];
    __block NSInteger failCalls = 0;
    __block NSInteger okCalls = 0;
    NSMutableArray<NSString *> *observed = [NSMutableArray array];
    __block id observedValue = nil;
    __block NSError *observedError = nil;
    NSDictionary *proposal = PXRMessageAssistant(@"", @[
        PXRToolCallCreate(@"one", @"fail", @{}),
        PXRToolCallCreate(@"two", @"ok", @{}),
    ]);
    PXRModelGenerate model = executionSequence(@[
        PXRResponseCreate(proposal, PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"done", @[]), PXRUsageCreate(0, 0)),
    ], nil);
    PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:model];
    options.allowWithoutPolicy = YES;
    options.toolScope = @[@"fail", @"ok"];
    options.maxParallelTools = 2;
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    options.legacyOptions[@"tools"] = @[
        PXRToolCreate(@"fail", @"", ^id(NSDictionary *arguments, NSError **error) {
            failCalls++;
            if (error != NULL) {
                *error = native;
            }
            return nil;
        }),
        PXRToolCreate(@"ok", @"", ^id(NSDictionary *arguments, NSError **error) {
            okCalls++;
            return @"ok-result";
        }),
    ];
    options.onToolResult = ^(NSDictionary *call, id value, NSError *error) {
        [observed addObject:call[@"name"] ?: @""];
        if ([call[@"name"] isEqualToString:@"ok"]) {
            observedValue = value;
        }
        if ([call[@"name"] isEqualToString:@"fail"]) {
            observedError = error;
        }
    };
    NSError *error = nil;
    NSDictionary *result = executionRun(options, &error);
    executionCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"TOOL_INVOCATION_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"tool.invoke"],
                   @"EXEC-03 first error primary");
    executionCheck(error.userInfo[NSUnderlyingErrorKey] == native,
                   @"EXEC-03 first cause retained");
    executionCheck(failCalls == 1 && okCalls == 1,
                   @"EXEC-03 both started tools executed");
    executionCheck(observed.count == 2 &&
                       [observed[0] isEqualToString:@"fail"] &&
                       [observed[1] isEqualToString:@"ok"],
                   @"EXEC-03 every outcome observed");
    executionCheck([PXRCodeFromError(observedError) isEqualToString:@"TOOL_INVOCATION_FAILED"],
                   @"EXEC-03 failed outcome observed");
    executionCheck([observedValue isEqualToString:@"ok-result"],
                   @"EXEC-03 later outcome value observed");
}

static void exec04Cancellation(void) {
    __block BOOL cancelled = NO;
    NSMutableArray<NSString *> *preEvents = [NSMutableArray array];
    NSMutableArray<NSString *> *preOrder = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *preProjections = [NSMutableArray array];
    PXRCandidateOptions *pre = [PXRCandidateOptions optionsWithModel:executionStatic(@"done")];
    pre.allowWithoutPolicy = YES;
    pre.toolScope = @[];
    pre.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    pre.legacyOptions[@"events"] = ^(NSDictionary *event) {
        [preEvents addObject:event[@"type"] ?: @""];
        [preOrder addObject:event[@"type"] ?: @""];
    };
    pre.cancellation = ^BOOL {
        return cancelled;
    };
    pre.afterRun = ^(NSDictionary *result, NSError *error) {
        cancelled = YES;
    };
    pre.onStream = ^BOOL(NSDictionary *part, NSError **streamError) {
        if ([part[@"kind"] isEqualToString:@"values"] &&
            [part[@"data"] isKindOfClass:[NSDictionary class]] &&
            part[@"data"][@"status"] != nil) {
            [preProjections addObject:part[@"data"]];
            [preOrder addObject:@"stream:cancelled"];
        }
        return YES;
    };
    NSError *error = nil;
    NSDictionary *preResult = executionRun(pre, &error);
    executionCheck(preResult == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_CANCELLED"],
                   @"EXEC-04 pre-commit cancellation wins");
    executionCheck([preEvents componentsJoinedByString:@","]
                       .length > 0 &&
                       [[preEvents componentsJoinedByString:@","]
                           isEqualToString:@"run.started,run.failed"],
                   @"EXEC-04 pre-commit terminal");
    executionCheck(executionTerminalCount(preEvents) == 1,
                   @"EXEC-04 pre-commit single terminal event");
    executionCheck(preProjections.count == 1 &&
                       [preProjections[0][@"status"] isEqualToString:@"cancelled"] &&
                       [preProjections[0][@"reason"] isEqualToString:@"AGENT_CANCELLED"],
                   @"EXEC-04 cancellation stream projection");
    executionCheck([[preOrder componentsJoinedByString:@","]
                       isEqualToString:@"run.started,stream:cancelled,run.failed"],
                   @"EXEC-04 cancellation projection before run.failed");

    __block BOOL throwingCancelled = YES;
    NSMutableArray<NSString *> *throwingEvents = [NSMutableArray array];
    PXRCandidateOptions *throwing =
        [PXRCandidateOptions optionsWithModel:executionStatic(@"done")];
    throwing.allowWithoutPolicy = YES;
    throwing.toolScope = @[];
    throwing.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    throwing.legacyOptions[@"events"] = ^(NSDictionary *event) {
        [throwingEvents addObject:event[@"type"] ?: @""];
    };
    throwing.cancellation = ^BOOL {
        return throwingCancelled;
    };
    throwing.onStream = ^BOOL(NSDictionary *part, NSError **streamError) {
        if ([part[@"kind"] isEqualToString:@"values"] &&
            [part[@"data"] isKindOfClass:[NSDictionary class]] &&
            [part[@"data"][@"status"] isEqualToString:@"cancelled"]) {
            @throw [NSException exceptionWithName:@"stream"
                                           reason:@"stream failed"
                                         userInfo:nil];
        }
        return YES;
    };
    error = nil;
    NSDictionary *throwingResult = executionRun(throwing, &error);
    executionCheck(throwingResult == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_CANCELLED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"run.execute"],
                   @"EXEC-04 stream failure preserves cancellation");
    executionCheck([[throwingEvents componentsJoinedByString:@","]
                       isEqualToString:@"run.started,run.failed"],
                   @"EXEC-04 failing stream still emits terminal failure");
    executionCheck(executionTerminalCount(throwingEvents) == 1,
                   @"EXEC-04 failing stream single terminal event");

    __block BOOL committedCancelled = NO;
    NSMutableArray<NSString *> *committedEvents = [NSMutableArray array];
    PXRCandidateOptions *committed =
        [PXRCandidateOptions optionsWithModel:executionStatic(@"done")];
    committed.allowWithoutPolicy = YES;
    committed.toolScope = @[];
    committed.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    committed.legacyOptions[@"events"] = ^(NSDictionary *event) {
        [committedEvents addObject:event[@"type"] ?: @""];
        if ([event[@"type"] isEqualToString:@"run.completed"]) {
            committedCancelled = YES;
        }
    };
    committed.cancellation = ^BOOL {
        return committedCancelled;
    };
    error = nil;
    NSDictionary *committedResult = executionRun(committed, &error);
    executionCheck(committedResult != nil &&
                       [committedResult[@"output"] isEqualToString:@"done"],
                   @"EXEC-04 committed completion retained");
    executionCheck([[committedEvents componentsJoinedByString:@","]
                       isEqualToString:@"run.started,run.completed"],
                   @"EXEC-04 committed terminal");
    executionCheck(executionTerminalCount(committedEvents) == 1,
                   @"EXEC-04 committed single terminal event");
}

static void exec05PrimarySurvives(void) {
    NSError *native = [NSError errorWithDomain:@"tool.native"
                                          code:7
                                      userInfo:@{NSLocalizedDescriptionKey: @"primary"}];
    NSDictionary *proposal = PXRMessageAssistant(@"", @[
        PXRToolCallCreate(@"t", @"boom", @{}),
    ]);
    PXRModelGenerate model = executionSequence(@[
        PXRResponseCreate(proposal, PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"done", @[]), PXRUsageCreate(0, 0)),
    ], nil);
    PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:model];
    options.allowWithoutPolicy = YES;
    options.toolScope = @[@"boom"];
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    options.legacyOptions[@"tools"] = @[
        PXRToolCreate(@"boom", @"", ^id(NSDictionary *arguments, NSError **error) {
            if (error != NULL) {
                *error = native;
            }
            return nil;
        }),
    ];
    options.legacyOptions[@"events"] = ^(NSDictionary *event) {
        if ([event[@"type"] isEqualToString:@"run.failed"]) {
            @throw [NSException exceptionWithName:@"report" reason:@"failed" userInfo:nil];
        }
    };
    options.afterRun = ^(NSDictionary *result, NSError *error) {
        @throw [NSException exceptionWithName:@"cleanup" reason:@"failed" userInfo:nil];
    };
    NSError *error = nil;
    NSDictionary *result = executionRun(options, &error);
    executionCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"TOOL_INVOCATION_FAILED"] &&
                       error.userInfo[NSUnderlyingErrorKey] == native,
                   @"EXEC-05 primary survives cleanup and reporting");
}

static void exec06CompletionDelivery(void) {
    NSMutableArray<NSString *> *events = [NSMutableArray array];
    PXRCandidateOptions *options =
        [PXRCandidateOptions optionsWithModel:executionStatic(@"done")];
    options.allowWithoutPolicy = YES;
    options.toolScope = @[];
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    options.legacyOptions[@"events"] = ^(NSDictionary *event) {
        [events addObject:event[@"type"] ?: @""];
        if ([event[@"type"] isEqualToString:@"run.completed"]) {
            @throw [NSException exceptionWithName:@"delivery" reason:@"failed" userInfo:nil];
        }
    };
    NSError *error = nil;
    NSDictionary *result = executionRun(options, &error);
    executionCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"SINK_DELIVERY_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"sink.emit"],
                   @"EXEC-06 delivery failure reported");
    executionCheck([[events componentsJoinedByString:@","]
                       isEqualToString:@"run.started,run.completed"],
                   @"EXEC-06 no opposite terminal event");
    executionCheck(executionTerminalCount(events) == 1,
                   @"EXEC-06 single completed terminal event");
}

static void err03EffectCertainty(void) {
    NSError *error = nil;
    PXRCandidateEffectAssessment *cancellation =
        PXRCandidateAssessEffects(NO, NO, NO, &error);
    executionCheck(cancellation != nil &&
                       [cancellation.effectCertainty isEqualToString:@"unknown"] &&
                       !cancellation.retryAuthorized,
                   @"ERR-03 code does not establish effects");
    PXRCandidateEffectAssessment *committed =
        PXRCandidateAssessEffects(YES, NO, NO, &error);
    executionCheck(committed != nil &&
                       [committed.effectCertainty isEqualToString:@"committed"] &&
                       !committed.retryAuthorized,
                   @"ERR-03 verified effect committed without retry safety");
    PXRCandidateEffectAssessment *noEffect =
        PXRCandidateAssessEffects(NO, YES, NO, &error);
    executionCheck(noEffect != nil &&
                       [noEffect.effectCertainty isEqualToString:@"no-effect"] &&
                       !noEffect.retryAuthorized,
                   @"ERR-03 verified pre-effect no-effect");
    PXRCandidateEffectAssessment *retry =
        PXRCandidateAssessEffects(YES, NO, YES, &error);
    executionCheck(retry != nil && retry.retryAuthorized,
                   @"ERR-03 retry requires explicit safety");
    PXRCandidateEffectAssessment *retryWithoutEvidence =
        PXRCandidateAssessEffects(NO, NO, YES, &error);
    executionCheck(retryWithoutEvidence != nil &&
                       [retryWithoutEvidence.effectCertainty isEqualToString:@"unknown"] &&
                       !retryWithoutEvidence.retryAuthorized,
                   @"ERR-03 retry needs verified effect");
    error = nil;
    PXRCandidateEffectAssessment *contradictory =
        PXRCandidateAssessEffects(YES, YES, NO, &error);
    executionCheck(contradictory == nil && error != nil,
                   @"ERR-03 contradictory effect evidence rejected");

    error = nil;
    PXRCandidateExecutionOutcome *failed =
        PXRCandidateOutcomeCreate(@"failed", @"AGENT_CANCELLED", NO, NO, NO, &error);
    executionCheck(failed != nil &&
                       [failed.executionState isEqualToString:@"failed"] &&
                       [failed.reasonCode isEqualToString:@"AGENT_CANCELLED"] &&
                       [failed.effectCertainty isEqualToString:@"unknown"] &&
                       !failed.retryAuthorized,
                   @"ERR-03 outcome keeps state, reason and effects independent");
    PXRCandidateExecutionOutcome *verified =
        PXRCandidateOutcomeCreate(@"completed", @"TOOL_RESULT", YES, NO, YES, &error);
    executionCheck(verified != nil &&
                       [verified.effectCertainty isEqualToString:@"committed"] &&
                       verified.retryAuthorized,
                   @"ERR-03 outcome explicit verified effect");
    executionCheck(executionContains(PXRCandidateExecutionStateValues(), @"failed") &&
                       executionContains(PXRCandidateExecutionStateValues(), @"completed") &&
                       executionContains(PXRCandidateExecutionStateValues(), @"cancelled"),
                   @"ERR-03 execution states");
    executionCheck(executionContains(PXRCandidateEffectCertaintyValues(), @"committed") &&
                       executionContains(PXRCandidateEffectCertaintyValues(), @"no-effect") &&
                       executionContains(PXRCandidateEffectCertaintyValues(), @"unknown"),
                   @"ERR-03 effect certainty values");
    error = nil;
    PXRCandidateExecutionOutcome *invalidOutcome =
        PXRCandidateOutcomeCreate(@"unknown", @"X", NO, NO, NO, &error);
    executionCheck(invalidOutcome == nil, @"ERR-03 invalid execution state nil");
    executionCheck(error != nil, @"ERR-03 invalid execution state error");
    error = nil;
    executionCheck(PXRCandidateOutcomeCreate(@"failed", @"", NO, NO, NO, &error) == nil &&
                       error != nil,
                   @"ERR-03 missing reason code rejected");
}

static void obs01MetricLabels(void) {
    NSError *error = nil;
    NSDictionary<NSString *, NSString *> *labels = PXRCandidateMetricLabels(
        @{@"code": @"AGENT_MAX_STEPS",
          @"category": @"resource",
          @"operation": @"run.execute"}, &error);
    executionCheck(error == nil && labels.count == 3 &&
                       [labels[@"code"] isEqualToString:@"AGENT_MAX_STEPS"] &&
                       [labels[@"category"] isEqualToString:@"resource"] &&
                       [labels[@"operation"] isEqualToString:@"run.execute"],
                   @"OBS-01 bounded labels");
    NSArray<NSString *> *unbounded = @[@"run_id", @"session_id", @"message",
                                       @"tool_name", @"url", @"arguments", @"cause"];
    for (NSString *name in unbounded) {
        error = nil;
        NSMutableDictionary *invalid = [@{@"code": @"AGENT_MAX_STEPS",
                                          @"category": @"resource",
                                          @"operation": @"run.execute"} mutableCopy];
        invalid[name] = @"unbounded";
        executionCheck(PXRCandidateMetricLabels(invalid, &error) == nil && error != nil,
                       [@"OBS-01 rejected unbounded label " stringByAppendingString:name]);
    }
    error = nil;
    executionCheck(PXRCandidateMetricLabels(@{@"code": @"AGENT_MAX_STEPS",
                                              @"category": @"resource"}, &error) == nil &&
                       error != nil,
                   @"OBS-01 missing metric label rejected");
    error = nil;
    executionCheck(PXRCandidateMetricLabels(@{@"code": @"AGENT_MAX_STEPS",
                                              @"category": @"governance",
                                              @"operation": @"run.execute"}, &error) == nil &&
                       error != nil,
                   @"OBS-01 mismatched category rejected");
    error = nil;
    executionCheck(PXRCandidateMetricLabels(@{@"code": @"AGENT_MAX_STEPS",
                                              @"category": @"resource",
                                              @"operation": @"tool.invoke"}, &error) == nil &&
                       error != nil,
                   @"OBS-01 mismatched operation rejected");
    error = nil;
    executionCheck(PXRCandidateMetricLabels(@{@"code": @"NOT_A_CATALOG_CODE",
                                              @"category": @"internal",
                                              @"operation": @"run.execute"}, &error) == nil &&
                       error != nil,
                   @"OBS-01 unknown metric code rejected");
}

void runExecutionTests(void (*check)(BOOL, NSString *)) {
    executionCheck = check;
    exec01EffectiveHistory();
    exec01HitlHistory();
    exec02ModelMiddleware();
    exec03BatchOutcomes();
    exec04Cancellation();
    exec05PrimarySurvives();
    exec06CompletionDelivery();
    err03EffectCertainty();
    obs01MetricLabels();
}
