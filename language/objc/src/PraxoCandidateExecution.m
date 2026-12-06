#import "PraxoCandidateInternal.h"

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}
static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}
static NSInteger PXRInteger(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}
static BOOL PXRListContains(NSArray *values, NSString *value) {
    for (NSString *candidate in values) {
        if ([candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
}
static NSError *PXRExceptionError(NSException *exception) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[NSLocalizedDescriptionKey] = exception.reason ?: exception.name ?: @"exception";
    userInfo[@"io.axisvela.praxo.exception"] = exception;
    return [NSError errorWithDomain:@"io.axisvela.praxo.candidate.native"
                               code:1
                           userInfo:userInfo];
}

@implementation PXRCandidateRunner (Execution)

- (NSDictionary *)execute:(PXRCandidateConfig *)config
                  session:(NSDictionary<NSString *, id> *)session
                   prompt:(NSString *)prompt
                    error:(NSError **)error {
    NSString *sessionId = [PXRString(session[@"id"]) copy];
    NSString *runId = [@"run-" stringByAppendingString:[[NSUUID UUID] UUIDString]];
    NSMutableArray<NSDictionary<NSString *, id> *> *messages =
        [NSMutableArray arrayWithArray:PXRArray(session[@"messages"])];
    if (config.systemPrompt.length > 0) {
        [messages insertObject:PXRMessageCreate(@"system", config.systemPrompt) atIndex:0];
    }
    [messages addObject:PXRMessageCreate(@"user", prompt ?: @"")];
    NSInteger maxSteps = config.maxSteps > 0 ? config.maxSteps : 8;
    NSMutableDictionary<NSString *, id> *limit =
        PXRCallLimitCreate(config.modelCallLimit, config.toolCallLimit);
    NSDictionary<NSString *, id> *total = PXRUsageCreate(0, 0);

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
        __block NSError *deliveryError = nil;
        if (streaming) {
            if (!config.streamingSupported) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionFailureAtBoundary(@"model.unsupported", nil)
                            target:error];
            }
            id delivery = config.onDelta;
            request[@"onDelta"] = ^(id delta) {
                if (deliveryError != nil) {
                    return;
                }
                @try {
                    ((void (^)(id))delivery)(delta);
                } @catch (NSException *exception) {
                    deliveryError = PXRExceptionError(exception);
                }
            };
        }
        NSDictionary *response = nil;
        NSError *modelError = nil;
        BOOL modelOk = NO;
        @try {
            modelOk = config.model(request, &response, &modelError);
        } @catch (NSException *exception) {
            modelError = PXRExceptionError(exception);
            modelOk = NO;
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
        NSDictionary *message = response[@"message"];
        [messages addObject:message];
        NSArray<NSDictionary<NSString *, id> *> *calls = PXRArray(message[@"toolCalls"]);
        if (calls.count == 0) {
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
            NSError *completionError = nil;
            if (![self emit:config
                      event:PXREventCreate(@"run.completed", sessionId, runId, nil)
                      error:&completionError]) {
                if (error != NULL) {
                    *error = completionError;
                }
                return nil;
            }
            return PXRRunResultCreate(runId, output, step, total);
        }
        for (NSDictionary *call in calls) {
            NSString *originalName = PXRString(call[@"name"]);
            NSDictionary *originalArguments =
                [call[@"arguments"] isKindOfClass:[NSDictionary class]]
                    ? call[@"arguments"] : @{};
            if (!PXRListContains(config.scope, originalName)) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(
                                      PXRCoreError(@"AGENT_TOOL_NOT_ALLOWED",
                                                   @"candidate: tool is not allowed"),
                                      @"tool.authorize")
                            target:error];
            }
            NSError *toolPolicyError = nil;
            if (![self authorize:config
                          action:@{@"kind": @"tool.invoke",
                                   @"sessionId": sessionId,
                                   @"toolName": originalName,
                                   @"arguments": originalArguments}
                           error:&toolPolicyError]) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:toolPolicyError
                            target:error];
            }
            NSMutableDictionary *active = [call mutableCopy];
            active[@"arguments"] = [originalArguments mutableCopy];
            for (id item in config.middleware) {
                @try {
                    ((PXRToolMiddleware)item)(runId, sessionId, active);
                } @catch (NSException *exception) {
                    return [self fail:config
                            sessionId:sessionId
                                runId:runId
                                error:PXRExecutionClassify(PXRExceptionError(exception),
                                                           @"middleware.invoke")
                                target:error];
                }
            }
            NSString *activeName = PXRString(active[@"name"]);
            if (!PXRListContains(config.scope, activeName)) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(
                                      PXRCoreError(@"AGENT_TOOL_NOT_ALLOWED",
                                                   @"candidate: tool is not allowed"),
                                      @"tool.authorize")
                            target:error];
            }
            BOOL skip = NO;
            id responseValue = nil;
            if (PXRListContains(config.interruptOn, activeName)) {
                id decisionHandler = config.onInterruptDecision;
                id approval = config.onInterrupt;
                if (decisionHandler == nil && approval == nil) {
                    return [self fail:config
                            sessionId:sessionId
                                runId:runId
                                error:PXRExecutionClassify(
                                          PXRCoreError(@"AGENT_INTERRUPT_UNHANDLED",
                                                       @"candidate: approval handler missing"),
                                          @"approval.decide")
                                target:error];
                }
                NSError *interruptEmitError = nil;
                if (![self emit:config
                          event:PXREventCreate(@"tool.interrupt", sessionId, runId,
                                               @{@"name": activeName,
                                                 @"arguments": active[@"arguments"] ?: @{}})
                          error:&interruptEmitError]) {
                    return [self fail:config
                            sessionId:sessionId
                                runId:runId
                                error:interruptEmitError
                                target:error];
                }
                NSDictionary *interrupt = PXRInterruptCreate(runId, sessionId, active);
                if (decisionHandler != nil) {
                    NSDictionary *decision = nil;
                    @try {
                        decision = ((PXRInterruptHandler)decisionHandler)(interrupt);
                    } @catch (NSException *exception) {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(PXRExceptionError(exception),
                                                               @"hook.invoke")
                                    target:error];
                    }
                    if (![decision isKindOfClass:[NSDictionary class]]) {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(
                                              PXRCoreError(@"AGENT_INTERRUPT_DECISION_INVALID",
                                                           @"candidate: invalid decision"),
                                              @"approval.decide")
                                    target:error];
                    }
                    NSString *action = PXRString(decision[@"action"]);
                    if ([action isEqualToString:PXRInterruptApprove]) {
                    } else if ([action isEqualToString:PXRInterruptEdit]) {
                        NSDictionary *arguments = decision[@"arguments"];
                        if (![arguments isKindOfClass:[NSDictionary class]]) {
                            return [self fail:config
                                    sessionId:sessionId
                                        runId:runId
                                        error:PXRExecutionClassify(
                                                  PXRCoreError(
                                                      @"AGENT_INTERRUPT_DECISION_INVALID",
                                                      @"candidate: edit requires arguments"),
                                                  @"approval.decide")
                                        target:error];
                        }
                        active[@"arguments"] = [arguments mutableCopy];
                    } else if ([action isEqualToString:PXRInterruptReject]) {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(
                                              PXRCoreError(@"AGENT_APPROVAL_DENIED",
                                                           @"candidate: approval denied"),
                                              @"approval.decide")
                                    target:error];
                    } else if ([action isEqualToString:PXRInterruptRespond]) {
                        skip = YES;
                        responseValue = decision[@"response"] ?: @"";
                    } else {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(
                                              PXRCoreError(@"AGENT_INTERRUPT_DECISION_INVALID",
                                                           @"candidate: invalid decision"),
                                              @"approval.decide")
                                    target:error];
                    }
                } else {
                    BOOL approved = NO;
                    @try {
                        approved = ((PXRInterruptApproval)approval)(interrupt);
                    } @catch (NSException *exception) {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(PXRExceptionError(exception),
                                                               @"hook.invoke")
                                    target:error];
                    }
                    if (!approved) {
                        return [self fail:config
                                sessionId:sessionId
                                    runId:runId
                                    error:PXRExecutionClassify(
                                              PXRCoreError(@"AGENT_APPROVAL_DENIED",
                                                           @"candidate: approval denied"),
                                              @"approval.decide")
                                    target:error];
                    }
                }
            }
            if (skip) {
                NSString *encoded = PXRJSONText(@[responseValue ?: [NSNull null]], NULL);
                NSString *responseContent = encoded.length >= 2
                    ? [encoded substringWithRange:NSMakeRange(1, encoded.length - 2)]
                    : @"\"\"";
                [messages addObject:PXRMessageTool(responseContent,
                                                    PXRString(active[@"id"]))];
                continue;
            }
            if (![activeName isEqualToString:originalName] ||
                !PXRJSONEqual(active[@"arguments"], originalArguments)) {
                NSError *editPolicyError = nil;
                if (![self authorize:config
                              action:@{@"kind": @"tool.invoke",
                                       @"sessionId": sessionId,
                                       @"toolName": activeName,
                                       @"arguments": active[@"arguments"] ?: @{}}
                               error:&editPolicyError]) {
                    return [self fail:config
                            sessionId:sessionId
                                runId:runId
                                error:editPolicyError
                                target:error];
                }
            }
            if (config.selection != nil &&
                [config.selection member:activeName] == nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(
                                      PXRCoreError(@"AGENT_TOOL_NOT_SELECTED",
                                                   @"candidate: tool not selected"),
                                      @"tool.authorize")
                            target:error];
            }
            NSDictionary *tool = config.toolsByName[activeName];
            if (tool == nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(
                                      PXRCoreError(@"TOOL_NOT_FOUND",
                                                   @"candidate: tool not registered"),
                                      @"tool.resolve")
                            target:error];
            }
            NSError *toolLimitError = nil;
            if (!PXRCallLimitTool(limit, &toolLimitError)) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(toolLimitError, @"tool.invoke")
                            target:error];
            }
            NSError *toolEmitError = nil;
            if (![self emit:config
                      event:PXREventCreate(@"tool.call", sessionId, runId,
                                           @{@"name": activeName,
                                             @"arguments": active[@"arguments"] ?: @{}})
                      error:&toolEmitError]) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:toolEmitError
                            target:error];
            }
            PXRToolInvoke invoke = tool[@"invoke"];
            NSError *toolError = nil;
            id value = nil;
            @try {
                value = invoke != nil ? invoke(active[@"arguments"] ?: @{}, &toolError)
                                      : active[@"arguments"];
            } @catch (NSException *exception) {
                toolError = PXRExceptionError(exception);
                value = nil;
            }
            if (toolError != nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(toolError, @"tool.invoke")
                            target:error];
            }
            id resultValue = value ?: [NSNull null];
            NSString *content = nil;
            NSError *jsonError = nil;
            if (resultValue == [NSNull null]) {
                content = @"null";
            } else {
                content = PXRJSONText(config.pii ? PXRRedactValue(resultValue) : resultValue,
                                      &jsonError);
            }
            if (content == nil) {
                return [self fail:config
                        sessionId:sessionId
                            runId:runId
                            error:PXRExecutionClassify(jsonError, @"tool.result")
                            target:error];
            }
            [messages addObject:PXRMessageTool(content, PXRString(active[@"id"]))];
        }
    }
    return [self fail:config
            sessionId:sessionId
                runId:runId
                error:PXRExecutionClassify(
                          PXRCoreError(@"AGENT_MAX_STEPS",
                                       @"candidate: maximum steps exceeded"),
                          @"run.execute")
                target:error];
}

@end
