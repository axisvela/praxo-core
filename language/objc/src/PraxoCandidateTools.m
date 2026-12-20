#import "PraxoCandidateInternal.h"

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}
static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}
static BOOL PXRListContains(NSArray *values, NSString *value) {
    for (NSString *candidate in values) {
        if ([candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
}
static NSError *PXRDeadlineFailure(void) {
    if (!PXRExecutionDeadlineExpired()) {
        return nil;
    }
    return PXRExecutionClassify(
        PXRCoreError(@"AGENT_DEADLINE_EXCEEDED",
                     @"agent: execution deadline exceeded"),
        @"run.execute");
}
static NSError *PXRExceptionError(NSException *exception) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[NSLocalizedDescriptionKey] = exception.reason ?: exception.name ?: @"exception";
    userInfo[@"io.axisvela.praxo.exception"] = exception;
    return [NSError errorWithDomain:@"io.axisvela.praxo.candidate.native"
                               code:1
                           userInfo:userInfo];
}
static id PXRMutableValue(id value) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *copy = [NSMutableDictionary dictionary];
        for (id key in value) {
            copy[key] = PXRMutableValue(value[key]);
        }
        return copy;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *copy = [NSMutableArray array];
        for (id item in value) {
            [copy addObject:PXRMutableValue(item)];
        }
        return copy;
    }
    return value;
}
static id PXRDeepCopy(id value) {
    if (value == nil) {
        return [NSNull null];
    }
    NSString *text = PXRJSONText(value, NULL);
    id parsed = nil;
    if (text != nil && PXRParseJSONText(text, &parsed, NULL)) {
        return PXRMutableValue(parsed);
    }
    return PXRMutableValue(value);
}
static NSDictionary<NSString *, id> *PXRTaskEndData(
    NSDictionary<NSString *, id> *prepared,
    NSDictionary<NSString *, id> * _Nullable outcome,
    NSError * _Nullable executionError) {
    NSDictionary *call = [prepared[@"call"] isKindOfClass:[NSDictionary class]]
        ? prepared[@"call"] : @{};
    NSString *name = PXRString(call[@"name"]);
    id value = outcome != nil ? (outcome[@"value"] ?: [NSNull null]) : [NSNull null];
    NSMutableDictionary *data = [@{@"status": @"end",
                                   @"name": name,
                                   @"result": value} mutableCopy];
    if (executionError != nil) {
        NSString *code = PXRCodeFromError(executionError);
        NSString *message = executionError.localizedDescription;
        data[@"error"] = message.length > 0
            ? message : (code.length > 0 ? code : @"tool failed");
    }
    return data;
}

@implementation PXRCandidateRunner (Tools)

- (NSDictionary * _Nullable)prepareTool:(PXRCandidateConfig *)config
                                   call:(NSDictionary<NSString *, id> *)call
                                  runId:(NSString *)runId
                              sessionId:(NSString *)sessionId
                                   step:(NSInteger)step
                                  error:(NSError **)error {
    NSString *originalName = PXRString(call[@"name"]);
    NSDictionary *originalArguments =
        [call[@"arguments"] isKindOfClass:[NSDictionary class]]
            ? call[@"arguments"] : @{};
    if (!PXRListContains(config.scope, originalName)) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"AGENT_TOOL_NOT_ALLOWED", @"candidate: tool is not allowed"),
                @"tool.authorize");
        }
        return nil;
    }
    NSError *toolPolicyError = nil;
    if (![self authorize:config
                  action:@{@"kind": @"tool.invoke",
                           @"sessionId": sessionId,
                           @"toolName": originalName,
                           @"arguments": originalArguments}
                   error:&toolPolicyError]) {
        if (error != NULL) {
            *error = toolPolicyError;
        }
        return nil;
    }
    NSMutableDictionary *active = [call mutableCopy];
    active[@"arguments"] = PXRDeepCopy(originalArguments);
    for (id item in config.middleware) {
        @try {
            ((PXRToolMiddleware)item)(runId, sessionId, active);
        } @catch (NSException *exception) {
            if (error != NULL) {
                *error = PXRExecutionClassify(PXRExceptionError(exception),
                                              @"middleware.invoke");
            }
            return nil;
        }
    }
    NSString *activeName = PXRString(active[@"name"]);
    if (!PXRListContains(config.scope, activeName)) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"AGENT_TOOL_NOT_ALLOWED", @"candidate: tool is not allowed"),
                @"tool.authorize");
        }
        return nil;
    }
    BOOL skip = NO;
    id responseValue = [NSNull null];
    if (PXRListContains(config.interruptOn, activeName)) {
        id decisionHandler = config.onInterruptDecision;
        id approval = config.onInterrupt;
        if (decisionHandler == nil && approval == nil) {
            if (error != NULL) {
                *error = PXRExecutionClassify(
                    PXRCoreError(@"AGENT_INTERRUPT_UNHANDLED",
                                 @"candidate: approval handler missing"),
                    @"approval.decide");
            }
            return nil;
        }
        NSError *interruptEmitError = nil;
        if (![self emit:config
                  event:PXREventCreate(@"tool.interrupt", sessionId, runId,
                                       @{@"name": activeName,
                                         @"arguments": active[@"arguments"] ?: @{}})
                  error:&interruptEmitError]) {
            if (error != NULL) {
                *error = interruptEmitError;
            }
            return nil;
        }
        NSDictionary *interrupt = PXRInterruptCreate(runId, sessionId, active);
        if (decisionHandler != nil) {
            NSDictionary *decision = nil;
            @try {
                decision = ((PXRInterruptHandler)decisionHandler)(interrupt);
            } @catch (NSException *exception) {
                if (error != NULL) {
                    *error = PXRExecutionClassify(PXRExceptionError(exception),
                                                  @"hook.invoke");
                }
                return nil;
            }
            if (![decision isKindOfClass:[NSDictionary class]]) {
                if (error != NULL) {
                    *error = PXRExecutionClassify(
                        PXRCoreError(@"AGENT_INTERRUPT_DECISION_INVALID",
                                     @"candidate: invalid decision"),
                        @"approval.decide");
                }
                return nil;
            }
            NSString *action = PXRString(decision[@"action"]);
            if ([action isEqualToString:PXRInterruptApprove]) {
            } else if ([action isEqualToString:PXRInterruptEdit]) {
                NSDictionary *arguments = decision[@"arguments"];
                if (![arguments isKindOfClass:[NSDictionary class]]) {
                    if (error != NULL) {
                        *error = PXRExecutionClassify(
                            PXRCoreError(@"AGENT_INTERRUPT_DECISION_INVALID",
                                         @"candidate: edit requires arguments"),
                            @"approval.decide");
                    }
                    return nil;
                }
                active[@"arguments"] = PXRDeepCopy(arguments);
            } else if ([action isEqualToString:PXRInterruptReject]) {
                if (error != NULL) {
                    *error = PXRExecutionClassify(
                        PXRCoreError(@"AGENT_APPROVAL_DENIED",
                                     @"candidate: approval denied"),
                        @"approval.decide");
                }
                return nil;
            } else if ([action isEqualToString:PXRInterruptRespond]) {
                skip = YES;
                responseValue = decision[@"response"] ?: [NSNull null];
            } else {
                if (error != NULL) {
                    *error = PXRExecutionClassify(
                        PXRCoreError(@"AGENT_INTERRUPT_DECISION_INVALID",
                                     @"candidate: invalid decision"),
                        @"approval.decide");
                }
                return nil;
            }
        } else {
            BOOL approved = NO;
            @try {
                approved = ((PXRInterruptApproval)approval)(interrupt);
            } @catch (NSException *exception) {
                if (error != NULL) {
                    *error = PXRExecutionClassify(PXRExceptionError(exception),
                                                  @"hook.invoke");
                }
                return nil;
            }
            if (!approved) {
                if (error != NULL) {
                    *error = PXRExecutionClassify(
                        PXRCoreError(@"AGENT_APPROVAL_DENIED",
                                     @"candidate: approval denied"),
                        @"approval.decide");
                }
                return nil;
            }
        }
    }
    if (skip) {
        return @{@"call": active,
                 @"tool": [NSNull null],
                 @"skip": @YES,
                 @"value": responseValue};
    }
    NSDictionary *activeArguments =
        [active[@"arguments"] isKindOfClass:[NSDictionary class]]
            ? active[@"arguments"] : @{};
    if (![activeName isEqualToString:originalName] ||
        !PXRJSONEqual(activeArguments, originalArguments)) {
        NSError *editPolicyError = nil;
        if (![self authorize:config
                      action:@{@"kind": @"tool.invoke",
                               @"sessionId": sessionId,
                               @"toolName": activeName,
                               @"arguments": activeArguments}
                       error:&editPolicyError]) {
            if (error != NULL) {
                *error = editPolicyError;
            }
            return nil;
        }
    }
    if (config.selection != nil &&
        [config.selection member:activeName] == nil) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"AGENT_TOOL_NOT_SELECTED",
                             @"candidate: tool not selected"),
                @"tool.authorize");
        }
        return nil;
    }
    NSDictionary *tool = config.toolsByName[activeName];
    if (tool == nil) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"TOOL_NOT_FOUND",
                             @"candidate: tool not registered"),
                @"tool.resolve");
        }
        return nil;
    }
    NSError *toolLimitError = nil;
    if (!PXRCallLimitTool(config.limitRef, &toolLimitError)) {
        if (error != NULL) {
            *error = PXRExecutionClassify(toolLimitError, @"tool.invoke");
        }
        return nil;
    }
    NSError *toolEmitError = nil;
    if (![self emit:config
              event:PXREventCreate(@"tool.call", sessionId, runId,
                                   @{@"name": activeName,
                                     @"arguments": activeArguments})
              error:&toolEmitError]) {
        if (error != NULL) {
            *error = toolEmitError;
        }
        return nil;
    }
    NSError *startError = nil;
    if (![self emitStream:config
                    runId:runId
                sessionId:sessionId
                     kind:@"tasks"
                     step:step
                     data:@{@"status": @"start",
                            @"name": activeName,
                            @"arguments": activeArguments}
                    error:&startError]) {
        if (error != NULL) {
            *error = startError;
        }
        return nil;
    }
    return @{@"call": active,
             @"tool": tool,
             @"skip": @NO,
             @"value": [NSNull null]};
}

- (NSDictionary * _Nullable)runPreparedTool:(PXRCandidateConfig *)config
                                   prepared:(NSDictionary<NSString *, id> *)prepared
                                      error:(NSError **)error {
    id value = prepared[@"value"] ?: [NSNull null];
    if ([prepared[@"skip"] boolValue]) {
        NSString *content = PXRJSONText(value, NULL);
        if (content == nil) {
            content = @"null";
        }
        return @{@"value": value, @"content": content};
    }
    NSDictionary *tool = prepared[@"tool"];
    PXRToolInvoke invoke = [tool isKindOfClass:[NSDictionary class]]
        ? tool[@"invoke"] : nil;
    NSDictionary *arguments = prepared[@"call"][@"arguments"];
    NSError *deadlineError = PXRDeadlineFailure();
    if (deadlineError != nil) {
        if (error != NULL) {
            *error = deadlineError;
        }
        return nil;
    }
    NSError *toolError = nil;
    id result = nil;
    @try {
        result = invoke != nil ? invoke(arguments ?: @{}, &toolError)
                               : (arguments ?: @{});
    } @catch (NSException *exception) {
        toolError = PXRExceptionError(exception);
        result = nil;
    }
    deadlineError = PXRDeadlineFailure();
    if (deadlineError != nil) {
        if (error != NULL) {
            *error = deadlineError;
        }
        return nil;
    }
    if (toolError != nil) {
        if (error != NULL) {
            *error = PXRExecutionClassify(toolError, @"tool.invoke");
        }
        return nil;
    }
    id resultValue = result ?: [NSNull null];
    NSString *content = nil;
    if (resultValue == [NSNull null]) {
        content = @"null";
    } else {
        NSError *jsonError = nil;
        content = PXRJSONText(config.pii ? PXRRedactValue(resultValue) : resultValue,
                              &jsonError);
        if (content == nil) {
            if (error != NULL) {
                *error = PXRExecutionClassify(jsonError, @"tool.result");
            }
            return nil;
        }
    }
    return @{@"value": resultValue, @"content": content};
}

- (NSDictionary * _Nullable)invokeTools:(PXRCandidateConfig *)config
                                  calls:(NSArray<NSDictionary<NSString *, id> *> *)calls
                                  runId:(NSString *)runId
                              sessionId:(NSString *)sessionId
                                   step:(NSInteger)step
                           baseMessages:(NSInteger)baseMessages
                                  error:(NSError **)error {
    NSInteger parallel = config.maxParallelTools > 0 ? config.maxParallelTools : 1;
    if (parallel > 1 && calls.count > 1) {
        NSMutableArray<NSDictionary<NSString *, id> *> *preparedList =
            [NSMutableArray array];
        for (NSDictionary *call in calls) {
            NSError *deadlineError = PXRDeadlineFailure();
            if (deadlineError != nil) {
                if (error != NULL) {
                    *error = deadlineError;
                }
                return nil;
            }
            NSError *prepareError = nil;
            NSDictionary *prepared = [self prepareTool:config
                                                 call:call
                                                runId:runId
                                            sessionId:sessionId
                                                 step:step
                                                error:&prepareError];
            if (prepared == nil) {
                if (error != NULL) {
                    *error = prepareError;
                }
                return nil;
            }
            [preparedList addObject:prepared];
        }
        NSMutableArray<NSDictionary<NSString *, id> *> *effective =
            [NSMutableArray array];
        NSMutableArray<NSDictionary<NSString *, id> *> *toolMessages =
            [NSMutableArray array];
        NSError *firstError = nil;
        for (NSDictionary *prepared in preparedList) {
            NSError *deadlineError = PXRDeadlineFailure();
            if (deadlineError != nil) {
                if (error != NULL) {
                    *error = deadlineError;
                }
                return nil;
            }
            NSError *executionError = nil;
            NSDictionary *outcome = [self runPreparedTool:config
                                                prepared:prepared
                                                   error:&executionError];
            deadlineError = PXRDeadlineFailure();
            if (deadlineError != nil) {
                if (error != NULL) {
                    *error = deadlineError;
                }
                return nil;
            }
            if (outcome == nil && firstError == nil) {
                firstError = executionError;
            }
            NSError *streamError = nil;
            if (![self emitStream:config
                            runId:runId
                        sessionId:sessionId
                             kind:@"tasks"
                             step:step
                             data:PXRTaskEndData(prepared, outcome, executionError)
                            error:&streamError]) {
                if (firstError == nil) {
                    firstError = streamError;
                }
                if (error != NULL) {
                    *error = firstError;
                }
                return nil;
            }
            if (![prepared[@"skip"] boolValue] && config.onToolResult != nil) {
                @try {
                    config.onToolResult(prepared[@"call"],
                                        outcome ? outcome[@"value"] : nil,
                                        executionError);
                } @catch (NSException *exception) {
                }
            }
            if (outcome != nil && firstError == nil) {
                NSDictionary *call = prepared[@"call"];
                [effective addObject:call];
                [toolMessages addObject:PXRMessageTool(
                    outcome[@"content"],
                    PXRString(call[@"id"]))];
                if (![self emitStream:config
                                runId:runId
                            sessionId:sessionId
                                 kind:@"updates"
                                 step:step
                                 data:@{@"messages": @(baseMessages + 1 +
                                                      (NSInteger)toolMessages.count),
                                        @"tool": PXRString(call[@"name"])}
                                error:&streamError]) {
                    if (error != NULL) {
                        *error = streamError;
                    }
                    return nil;
                }
            }
        }
        if (firstError != nil) {
            if (error != NULL) {
                *error = firstError;
            }
            return nil;
        }
        return @{@"calls": effective, @"messages": toolMessages};
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *effective =
        [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *toolMessages =
        [NSMutableArray array];
    for (NSDictionary *call in calls) {
        NSError *deadlineError = PXRDeadlineFailure();
        if (deadlineError != nil) {
            if (error != NULL) {
                *error = deadlineError;
            }
            return nil;
        }
        NSError *prepareError = nil;
        NSDictionary *prepared = [self prepareTool:config
                                             call:call
                                            runId:runId
                                        sessionId:sessionId
                                             step:step
                                            error:&prepareError];
        if (prepared == nil) {
            if (error != NULL) {
                *error = prepareError;
            }
            return nil;
        }
        NSError *executionError = nil;
        NSDictionary *outcome = [self runPreparedTool:config
                                            prepared:prepared
                                               error:&executionError];
        deadlineError = PXRDeadlineFailure();
        if (deadlineError != nil) {
            if (error != NULL) {
                *error = deadlineError;
            }
            return nil;
        }
        NSError *streamError = nil;
        if (![self emitStream:config
                        runId:runId
                    sessionId:sessionId
                         kind:@"tasks"
                         step:step
                         data:PXRTaskEndData(prepared, outcome, executionError)
                        error:&streamError]) {
            if (error != NULL) {
                *error = outcome == nil ? executionError : streamError;
            }
            return nil;
        }
        if (![prepared[@"skip"] boolValue] && config.onToolResult != nil) {
            @try {
                config.onToolResult(prepared[@"call"],
                                    outcome ? outcome[@"value"] : nil,
                                    executionError);
            } @catch (NSException *exception) {
            }
        }
        if (outcome == nil) {
            if (error != NULL) {
                *error = executionError;
            }
            return nil;
        }
        NSDictionary *preparedCall = prepared[@"call"];
        [effective addObject:preparedCall];
        [toolMessages addObject:PXRMessageTool(
            outcome[@"content"],
            PXRString(preparedCall[@"id"]))];
        if (![self emitStream:config
                        runId:runId
                    sessionId:sessionId
                         kind:@"updates"
                         step:step
                         data:@{@"messages": @(baseMessages + 1 +
                                              (NSInteger)toolMessages.count),
                                @"tool": PXRString(preparedCall[@"name"])}
                        error:&streamError]) {
            if (error != NULL) {
                *error = streamError;
            }
            return nil;
        }
    }
    return @{@"calls": effective, @"messages": toolMessages};
}

@end
