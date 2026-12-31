#import "PraxoCandidateInternal.h"
#import "PraxoCorrelationInternal.h"

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}
static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}
static NSInteger PXRInteger(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}
static NSError *PXRExceptionError(NSException *exception) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[NSLocalizedDescriptionKey] = exception.reason ?: exception.name ?: @"exception";
    userInfo[@"io.axisvela.praxo.exception"] = exception;
    return [NSError errorWithDomain:@"io.axisvela.praxo.candidate.native"
                               code:1
                           userInfo:userInfo];
}
static NSError *PXRCancelledError(void) {
    return PXRExecutionClassify(PXRCoreError(@"AGENT_CANCELLED",
                                             @"candidate: run cancelled"),
                                @"run.execute");
}
static NSError *PXRDeadlineError(void) {
    if (!PXRExecutionDeadlineExpired()) {
        return nil;
    }
    return PXRExecutionClassify(
        PXRCoreError(@"AGENT_DEADLINE_EXCEEDED",
                     @"agent: execution deadline exceeded"),
        @"run.execute");
}
static PXRModelHandler PXRModelChain(PXRCandidateConfig *config) {
    PXRModelHandler base = ^BOOL(NSString *kind,
                                 NSDictionary<NSString *, id> *request,
                                 id onDelta,
                                 NSDictionary<NSString *, id> * _Nullable * _Nullable response,
                                 NSError **error) {
        NSMutableDictionary<NSString *, id> *outbound = [request mutableCopy];
        if ([kind isEqualToString:@"stream"]) {
            outbound[@"onDelta"] = onDelta;
        }
        PXRModelGenerate model = config.model;
        NSString *attempt = [config.lifecycle begin:@"model.attempt" parent:config.modelAction];
        NSError *failure = nil;
        BOOL ok = NO;
        @try { ok = model(outbound, response, &failure); }
        @catch (NSException *exception) { failure = PXRExceptionError(exception); }
        if (!ok && !failure) failure = PXRCoreError(@"AGENT_MODEL_FAILED", @"model failed");
        if (PXRExecutionDeadlineExpired()) failure = PXRCoreError(@"AGENT_DEADLINE_EXCEEDED", @"deadline");
        [config.lifecycle end:attempt error:failure ? PXRExecutionClassify(failure, @"model.generate") : nil];
        if (error) *error = failure;
        return ok;
    };
    PXRModelHandler chain = base;
    NSArray<PXRModelMiddleware> *middleware = config.modelMiddleware ?: @[];
    for (NSInteger index = (NSInteger)middleware.count - 1; index >= 0; index--) {
        PXRModelMiddleware entry = middleware[(NSUInteger)index];
        PXRModelHandler next = chain;
        chain = ^BOOL(NSString *kind,
                      NSDictionary<NSString *, id> *request,
                      id onDelta,
                      NSDictionary<NSString *, id> * _Nullable * _Nullable response,
                      NSError **error) {
            return entry(kind, request, onDelta, next, response, error);
        };
    }
    return chain;
}

@implementation PXRCandidateRunner (Execution)

- (NSDictionary *)execute:(PXRCandidateConfig *)config
                  session:(NSDictionary<NSString *, id> *)session
                   prompt:(NSString *)prompt
                    error:(NSError **)error {
    BOOL enteredDeadline = NO;
    NSError *deadlineEntryError = nil;
    if (config.deadlineMs != nil) {
        if (!PXRExecutionDeadlineEnter(config.deadlineMs, &deadlineEntryError)) {
            if (error != NULL) {
                *error = deadlineEntryError;
            }
            return nil;
        }
        enteredDeadline = YES;
    }
    @try {
    NSString *sessionId = [PXRString(session[@"id"]) copy];
    NSString *runId = config.lifecycle.runId;
    PXRExecutionCorrelationEnter(runId, sessionId);
    NSError *initialDeadlineError = PXRDeadlineError();
    if (initialDeadlineError != nil) {
        return [self fail:config
                sessionId:sessionId
                    runId:runId
                    error:initialDeadlineError
                   target:error];
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *messages =
        [NSMutableArray arrayWithArray:PXRArray(session[@"messages"])];
    if (config.systemPrompt.length > 0) {
        [messages insertObject:PXRMessageCreate(@"system", config.systemPrompt) atIndex:0];
    }
    [messages addObject:PXRMessageCreate(@"user", prompt ?: @"")];
    NSInteger maxSteps = config.maxSteps > 0 ? config.maxSteps : 8;
    NSMutableDictionary<NSString *, id> *limit =
        PXRCallLimitCreate(config.modelCallLimit, config.toolCallLimit);
    config.limitRef = limit;
    NSDictionary<NSString *, id> *total = PXRUsageCreate(0, 0);

    NSError *valuesError = nil;
    if (![self emitStream:config
                    runId:runId
                sessionId:sessionId
                     kind:@"values"
                     step:0
                     data:@{@"prompt": prompt ?: @"", @"messages": @(messages.count)}
                    error:&valuesError]) {
        return [self fail:config
                sessionId:sessionId
                    runId:runId
                    error:valuesError
                   target:error];
    }
    NSError *emitError = nil;
    if (![self emit:config
              event:PXREventCreate(@"run.started", sessionId, runId, nil)
              error:&emitError]) {
        if (error != NULL) {
            *error = emitError;
        }
        return nil;
    }

    for (NSInteger step = 1; step <= maxSteps; step++) {
        NSError *deadlineCheck = PXRDeadlineError();
        if (deadlineCheck != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:deadlineCheck
                        target:error];
        }
        if ([self isCancelled:config]) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRCancelledError()
                        target:error];
        }
        NSError *limitError = nil;
        if (!PXRCallLimitModel(limit, &limitError)) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionClassify(limitError, @"model.generate")
                        target:error];
        }
        NSError *policyError = nil;
        if (![self authorize:config
                      action:@{@"kind": @"model.generate",
                               @"sessionId": sessionId,
                               @"arguments": @{}}
                       error:&policyError]) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:policyError
                        target:error];
        }

        NSMutableArray<NSDictionary<NSString *, id> *> *modelMessages =
            [NSMutableArray array];
        for (NSDictionary *item in messages) {
            NSMutableDictionary *copy = [item mutableCopy];
            if (config.pii && [copy[@"content"] isKindOfClass:[NSString class]]) {
                copy[@"content"] = PXRPIIRedact(copy[@"content"]);
            }
            if (config.pii && [copy[@"contentBlocks"] isKindOfClass:[NSArray class]]) {
                NSMutableArray *blocks = [NSMutableArray array];
                for (id block in copy[@"contentBlocks"]) {
                    if ([block isKindOfClass:[NSDictionary class]]) {
                        NSMutableDictionary *safe = [block mutableCopy];
                        if ([safe[@"text"] isKindOfClass:[NSString class]]) {
                            safe[@"text"] = PXRPIIRedact(safe[@"text"]);
                        }
                        [blocks addObject:safe];
                    } else {
                        [blocks addObject:block];
                    }
                }
                copy[@"contentBlocks"] = blocks;
            }
            if (config.pii && [copy[@"toolCalls"] isKindOfClass:[NSArray class]]) {
                NSMutableArray *calls = [NSMutableArray array];
                for (id call in copy[@"toolCalls"]) {
                    if ([call isKindOfClass:[NSDictionary class]]) {
                        NSMutableDictionary *safe = [call mutableCopy];
                        safe[@"arguments"] = PXRRedactValue(safe[@"arguments"]);
                        [calls addObject:safe];
                    } else {
                        [calls addObject:call];
                    }
                }
                copy[@"toolCalls"] = calls;
            }
            [modelMessages addObject:copy];
        }
        NSMutableDictionary *request =
            [PXRRequestCreate(modelMessages, config.specs) mutableCopy];
        BOOL streaming = config.onDelta != nil;
        if (streaming && !config.streamingSupported) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionFailureAtBoundary(@"model.unsupported", nil)
                        target:error];
        }
        __block NSError *deliveryError = nil;
        id delivery = nil;
        if (streaming) {
            void (^onDelta)(id) = config.onDelta;
            delivery = ^(id delta) {
                if (deliveryError != nil) {
                    return;
                }
                @try {
                    onDelta(delta);
                } @catch (NSException *exception) {
                    deliveryError = PXRExceptionError(exception);
                }
            };
        }
        NSDictionary *response = nil;
        NSError *modelError = nil;
        BOOL modelOk = NO;
        PXRModelHandler chain = PXRModelChain(config);
        @try {
            modelOk = chain(streaming ? @"stream" : @"generate",
                            request, delivery, &response, &modelError);
        } @catch (NSException *exception) {
            modelError = PXRExceptionError(exception);
            modelOk = NO;
        }
        deadlineCheck = PXRDeadlineError();
        if (deadlineCheck != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:deadlineCheck
                        target:error];
        }
        if (streaming && deliveryError != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionClassify(deliveryError, @"stream.deliver")
                        target:error];
        }
        if (!modelOk) {
            if (modelError == nil) {
                modelError = PXRCoreError(@"AGENT_MODEL_FAILED", @"candidate: model failed");
            }
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionClassify(modelError,
                                                   streaming ? @"model.stream"
                                                             : @"model.generate")
                        target:error];
        }
        deadlineCheck = PXRDeadlineError();
        if (deadlineCheck != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:deadlineCheck
                        target:error];
        }
        if ([self isCancelled:config]) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRCancelledError()
                        target:error];
        }
        if (![response isKindOfClass:[NSDictionary class]] ||
            ![response[@"message"] isKindOfClass:[NSDictionary class]]) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionClassify(
                                  PXRCoreError(@"MODEL_RESPONSE",
                                               @"candidate: invalid model response"),
                                  @"model.invalid-response")
                        target:error];
        }
        NSDictionary *message = response[@"message"];
        [config.lifecycle end:config.modelAction error:nil];
        config.modelAction = nil;
        NSError *messageError = nil;
        if (![self emitStream:config
                        runId:runId
                    sessionId:sessionId
                         kind:@"messages"
                         step:step
                         data:message
                        error:&messageError]) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:messageError
                       target:error];
        }
        total = PXRUsageAdd(total, response[@"usage"] ?: PXRUsageCreate(0, 0));
        if (config.maxTokens > 0 &&
            PXRInteger(total[@"inputTokens"]) + PXRInteger(total[@"outputTokens"]) >
                config.maxTokens) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:PXRExecutionClassify(
                                  PXRCoreError(@"AGENT_MAX_TOKENS",
                                               @"candidate: token budget exceeded"),
                                  @"run.execute")
                        target:error];
        }
        NSArray<NSDictionary<NSString *, id> *> *calls = PXRArray(message[@"toolCalls"]);
        if (calls.count == 0) {
            deadlineCheck = PXRDeadlineError();
            if (deadlineCheck != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:deadlineCheck
                            target:error];
            }
            [messages addObject:message];
            NSString *output = PXRString(message[@"content"]);
            if (config.structuredOutput != nil) {
                NSError *structuredError = nil;
                output = PXRStructuredApply(config.structuredOutput, output, &structuredError);
                if (output == nil) {
                    return [self fail:config
                            sessionId:sessionId
                                runId:runId
                                error:PXRExecutionClassify(structuredError,
                                                           @"run.execute")
                                target:error];
                }
            }
            deadlineCheck = PXRDeadlineError();
            if (deadlineCheck != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:deadlineCheck
                            target:error];
            }
            NSDictionary *result = PXRRunResultCreate(runId, output, step, total);
            NSError *cleanupError = [self invokeAfterRun:config result:result error:nil];
            if (cleanupError != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(cleanupError, @"run.cleanup")
                            target:error];
            }
            deadlineCheck = PXRDeadlineError();
            if (deadlineCheck != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:deadlineCheck
                            target:error];
            }
            if ([self isCancelled:config]) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRCancelledError()
                            target:error];
            }
            NSError *checkpointError = nil;
            if (![self emitStream:config
                            runId:runId
                        sessionId:sessionId
                             kind:@"checkpoint"
                             step:step
                             data:result
                            error:&checkpointError]) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:checkpointError
                           target:error];
            }
            deadlineCheck = PXRDeadlineError();
            if (deadlineCheck != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:deadlineCheck
                            target:error];
            }
            NSError *completionError = nil;
            if (![self emit:config
                      event:PXREventCreate(@"run.completed", sessionId, runId, nil)
                      error:&completionError]) {
                NSError *finalError = completionError ?:
                    PXRExecutionFailureAtBoundary(@"sink.emit", nil);
                NSString *reason = PXRCodeFromError(finalError);
                if (reason.length == 0) {
                    reason = @"SINK_DELIVERY_FAILED";
                }
                NSError *ledgerError = [self recordOutcome:config
                                                      runId:runId
                                                  sessionId:sessionId
                                                      state:@"failed"
                                                     reason:reason];
                if (ledgerError != nil) {
                    PXRCandidateAttachSecondary(finalError, ledgerError);
                }
                if (error != NULL) {
                    *error = finalError;
                }
                return nil;
            }
            [self recordOutcome:config
                           runId:runId
                       sessionId:sessionId
                           state:@"succeeded"
                          reason:@"OK"];
            return result;
        }
        deadlineCheck = PXRDeadlineError();
        if (deadlineCheck != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:deadlineCheck
                        target:error];
        }
        NSError *toolFailure = nil;
        NSDictionary *invoked = [self invokeTools:config
                                            calls:calls
                                            runId:runId
                                        sessionId:sessionId
                                             step:step
                                     baseMessages:(NSInteger)messages.count
                                            error:&toolFailure];
        if (invoked == nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:toolFailure
                        target:error];
        }
        deadlineCheck = PXRDeadlineError();
        if (deadlineCheck != nil) {
            return [self fail:config
                    sessionId:sessionId
                        runId:runId
                        error:deadlineCheck
                        target:error];
        }
        NSMutableDictionary *effectiveMessage = [message mutableCopy];
        effectiveMessage[@"toolCalls"] = invoked[@"calls"];
        [messages addObject:effectiveMessage];
        [messages addObjectsFromArray:invoked[@"messages"]];
    }
    NSError *finalDeadlineError = PXRDeadlineError();
    if (finalDeadlineError != nil) {
        return [self fail:config
                sessionId:sessionId
                    runId:runId
                    error:finalDeadlineError
                   target:error];
    }
    return [self fail:config
            sessionId:sessionId
                runId:runId
                error:PXRExecutionClassify(
                          PXRCoreError(@"AGENT_MAX_STEPS",
                                       @"candidate: maximum steps exceeded"),
                          @"run.execute")
                target:error];
    } @finally {
        PXRExecutionCorrelationLeave();
        if (enteredDeadline) {
            PXRExecutionDeadlineLeave();
        }
    }
}

@end
