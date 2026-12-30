#import <Foundation/Foundation.h>

#import "PraxoCandidate.h"

static void (*candidateCheck)(BOOL, NSString *);

static NSDictionary *candidateRun(PXRCandidateOptions *options, NSError **error) {
    return [[[PXRCandidateRunner alloc] initWithOptions:options]
        runSession:PXRSessionCreate(@"candidate", @[])
             prompt:@"go"
              error:error];
}

static PXRModelGenerate candidateDoneModel(NSString *text) {
    return ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        *response = PXRResponseCreate(PXRMessageAssistant(text, @[]), PXRUsageCreate(0, 0));
        return YES;
    };
}

static PXRModelGenerate candidateToolModel(NSString *name) {
    __block NSInteger step = 0;
    return ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        step++;
        NSArray *calls = step == 1 ? @[PXRToolCallCreate(@"c1", name, @{})] : @[];
        *response = PXRResponseCreate(
            PXRMessageAssistant(step == 1 ? @"" : @"done", calls),
            PXRUsageCreate(0, 0));
        return YES;
    };
}

static NSArray *candidateTools(NSString *name, PXRToolInvoke invoke) {
    return @[PXRToolCreate(name, @"", invoke)];
}

void runCandidateTests(void (*check)(BOOL, NSString *)) {
    candidateCheck = check;
    __block NSUInteger modelCalls = 0;
    __block NSUInteger middlewareCalls = 0;
    __block NSUInteger sinkCalls = 0;
    PXRModelGenerate guardedModel = ^BOOL(NSDictionary *request,
                                          NSDictionary **response,
                                          NSError **error) {
        modelCalls++;
        *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                      PXRUsageCreate(0, 0));
        return YES;
    };
    PXRCandidateOptions *guarded = [PXRCandidateOptions optionsWithModel:guardedModel];
    guarded.legacyOptions[@"events"] = ^(NSDictionary *event) { sinkCalls++; };
    guarded.legacyOptions[@"middleware"] =
        @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            middlewareCalls++;
        }];
    NSError *error = nil;
    NSDictionary *result = candidateRun(guarded, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_REQUIRED"],
                   @"candidate missing policy rejects");
    candidateCheck(modelCalls == 0 && sinkCalls == 0 && middlewareCalls == 0,
                   @"validation precedes model, sink and middleware");
    guarded.allowWithoutPolicy = YES;
    error = nil;
    result = candidateRun(guarded, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_SCOPE_REQUIRED"],
                   @"candidate omitted scope rejects");
    candidateCheck(modelCalls == 0 && sinkCalls == 0,
                   @"missing scope prevents access");
    guarded.allowWithoutPolicy = NO;
    guarded.allowAllRegisteredTools = YES;
    error = nil;
    result = candidateRun(guarded, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_REQUIRED"],
                   @"all-tools opt-out does not waive policy");
    guarded.allowWithoutPolicy = YES;
    error = nil;
    result = candidateRun(guarded, &error);
    candidateCheck(result != nil && [result[@"output"] isEqualToString:@"done"],
                   @"independent explicit opt-outs");
    candidateCheck(modelCalls == 1, @"model accessed after explicit opt-outs");

    NSMutableDictionary *missingModelOptions =
        PXRAgentOptionsCreate(candidateDoneModel(@"unused"));
    [missingModelOptions removeObjectForKey:@"model"];
    PXRCandidateOptions *missingModel =
        [PXRCandidateOptions optionsWithLegacyOptions:missingModelOptions];
    missingModel.allowWithoutPolicy = YES;
    missingModel.allowAllRegisteredTools = YES;
    error = nil;
    result = candidateRun(missingModel, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_MODEL_REQUIRED"],
                   @"candidate missing model rejects");

    guarded.allowWithoutPolicy = YES;
    guarded.allowAllRegisteredTools = NO;
    guarded.toolScope = @[@""];
    error = nil;
    result = candidateRun(guarded, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_INVALID_OPTIONS"],
                   @"candidate rejects empty scope names");
    guarded.toolScope = @[];
    guarded.allowAllRegisteredTools = YES;
    error = nil;
    result = candidateRun(guarded, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_INVALID_OPTIONS"],
                   @"candidate rejects scope and all-tools conflict");

    __block NSUInteger emptyToolCalls = 0;
    __block NSInteger emptyStep = 0;
    PXRModelGenerate emptyModel =
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            emptyStep++;
            NSArray *calls = emptyStep == 1
                ? @[PXRToolCallCreate(@"c1", @"echo", @{})] : @[];
            *response = PXRResponseCreate(
                PXRMessageAssistant(emptyStep == 1 ? @"" : @"done", calls),
                PXRUsageCreate(0, 0));
            return YES;
        };
    PXRCandidateOptions *empty = [PXRCandidateOptions optionsWithModel:emptyModel];
    empty.allowWithoutPolicy = YES;
    empty.toolScope = @[];
    empty.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            emptyToolCalls++;
            return @"ok";
        });
    error = nil;
    result = candidateRun(empty, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_NOT_ALLOWED"],
                   @"explicit empty scope permits zero tools");
    candidateCheck(emptyToolCalls == 0, @"explicit empty scope invokes no tools");
    __block NSArray *advertised = nil;
    empty.legacyOptions[@"model"] =
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            advertised = request[@"tools"];
            *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                          PXRUsageCreate(0, 0));
            return YES;
        };
    error = nil;
    result = candidateRun(empty, &error);
    candidateCheck(result != nil && advertised.count == 0,
                   @"explicit empty scope advertises zero tools");

    __block NSUInteger scopedToolCalls = 0;
    PXRCandidateOptions *scoped = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"echo")];
    scoped.allowWithoutPolicy = YES;
    scoped.toolScope = @[@"echo"];
    scoped.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            scopedToolCalls++;
            return @"ok";
        });
    error = nil;
    result = candidateRun(scoped, &error);
    candidateCheck(result != nil && scopedToolCalls == 1,
                   @"named scope permits the tool");

    __block NSUInteger lateCalls = 0;
    PXRCandidateOptions *snapshot = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"late")];
    snapshot.allowWithoutPolicy = YES;
    snapshot.allowAllRegisteredTools = YES;
    snapshot.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            return @"ok";
        });
    PXRCandidateRunner *snapshotRunner =
        [[PXRCandidateRunner alloc] initWithOptions:snapshot];
    snapshot.legacyOptions[@"tools"] = @[
        PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **toolError) {
            return @"ok";
        }),
        PXRToolCreate(@"late", @"", ^id(NSDictionary *arguments, NSError **toolError) {
            lateCalls++;
            return @"late";
        }),
    ];
    error = nil;
    result = [snapshotRunner runSession:PXRSessionCreate(@"candidate", @[])
                                 prompt:@"go"
                                  error:&error];
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_NOT_ALLOWED"],
                   @"assembly snapshot excludes later registration");
    candidateCheck(lateCalls == 0, @"late registration is not permitted");

    for (NSUInteger mode = 0; mode < 2; mode++) {
        __block NSUInteger originalCalls = 0;
        __block NSUInteger replacementCalls = 0;
        __block NSArray *capturedSpecs = nil;
        __block NSInteger bindingStep = 0;
        PXRCandidateOptions *binding = [PXRCandidateOptions
            optionsWithModel:^BOOL(NSDictionary *request,
                                   NSDictionary **response,
                                   NSError **error) {
                if (bindingStep++ == 0) {
                    capturedSpecs = request[@"tools"];
                    *response = PXRResponseCreate(
                        PXRMessageAssistant(@"", @[PXRToolCallCreate(@"c1", @"echo", @{})]),
                        PXRUsageCreate(0, 0));
                } else {
                    *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                                  PXRUsageCreate(0, 0));
                }
                return YES;
            }];
        binding.allowWithoutPolicy = YES;
        if (mode == 0) {
            binding.toolScope = @[@"echo"];
        } else {
            binding.allowAllRegisteredTools = YES;
        }
        binding.legacyOptions[@"tools"] = @[
            PXRToolCreate(@"echo", @"original",
                          ^id(NSDictionary *arguments, NSError **toolError) {
                              originalCalls++;
                              return @"original";
                          }),
        ];
        PXRCandidateRunner *bindingRunner =
            [[PXRCandidateRunner alloc] initWithOptions:binding];
        binding.legacyOptions[@"tools"] = @[
            PXRToolCreate(@"echo", @"replacement",
                          ^id(NSDictionary *arguments, NSError **toolError) {
                              replacementCalls++;
                              return @"replacement";
                          }),
        ];
        error = nil;
        result = [bindingRunner runSession:PXRSessionCreate(@"candidate", @[])
                                    prompt:@"go"
                                     error:&error];
        candidateCheck(result != nil &&
                       [result[@"output"] isEqualToString:@"done"],
                       @"same-name replacement run completes");
        candidateCheck(capturedSpecs.count == 1 &&
                       [capturedSpecs[0][@"description"] isEqualToString:@"original"],
                       @"bound tool spec stays original after same-name replacement");
        candidateCheck(originalCalls == 1 && replacementCalls == 0,
                       @"bound tool instance survives same-name replacement");
    }

    PXRCandidateOptions *named = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"ok")];
    named.allowWithoutPolicy = YES;
    named.legacyOptions[@"tools"] = candidateTools(
        @"echo", ^id(NSDictionary *arguments, NSError **toolError) { return @"ok"; });
    [named allRegisteredTools];
    candidateCheck([named.toolScope isEqualToArray:@[@"echo"]],
                   @"allRegisteredTools snapshots names at assembly");

    PXRCandidateOptions *direct = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"done")];
    direct.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    direct.toolScope = @[];
    PXRCandidateRunner *directRunner =
        [[PXRCandidateRunner alloc] initWithOptions:direct];
    [direct.legacyOptions removeObjectForKey:@"policy"];
    direct.toolScope = nil;
    error = nil;
    result = [directRunner runSession:PXRSessionCreate(@"candidate", @[])
                              prompt:@"go"
                               error:&error];
    candidateCheck(result != nil && [result[@"output"] isEqualToString:@"done"],
                   @"retained policy and scope survive source mutation");

    PXRCandidateOptions *latePolicy = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"done")];
    latePolicy.toolScope = @[];
    PXRCandidateRunner *latePolicyRunner =
        [[PXRCandidateRunner alloc] initWithOptions:latePolicy];
    latePolicy.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(YES, @"ok");
    };
    error = nil;
    result = [latePolicyRunner runSession:PXRSessionCreate(@"candidate", @[])
                                  prompt:@"go"
                                   error:&error];
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_REQUIRED"],
                   @"assembly without policy rejects later source policy");

    PXRCandidateOptions *lateScope = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"done")];
    lateScope.allowWithoutPolicy = YES;
    PXRCandidateRunner *lateScopeRunner =
        [[PXRCandidateRunner alloc] initWithOptions:lateScope];
    lateScope.toolScope = @[];
    error = nil;
    result = [lateScopeRunner runSession:PXRSessionCreate(@"candidate", @[])
                                 prompt:@"go"
                                  error:&error];
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_SCOPE_REQUIRED"],
                   @"assembly without scope rejects later source scope");

    __block NSUInteger retainedPolicyCalls = 0;
    PXRCandidateOptions *retainedPolicy = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"echo")];
    retainedPolicy.toolScope = @[@"echo"];
    retainedPolicy.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        if ([action[@"kind"] isEqualToString:@"tool.invoke"]) {
            return PXRDecisionCreate(NO, @"retained deny");
        }
        return PXRDecisionCreate(YES, @"ok");
    };
    retainedPolicy.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            retainedPolicyCalls++;
            return @"ok";
        });
    PXRCandidateRunner *retainedPolicyRunner =
        [[PXRCandidateRunner alloc] initWithOptions:retainedPolicy];
    [retainedPolicy.legacyOptions removeObjectForKey:@"policy"];
    error = nil;
    result = [retainedPolicyRunner runSession:PXRSessionCreate(@"candidate", @[])
                                      prompt:@"go"
                                       error:&error];
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_DENIED"],
                   @"retained policy blocks source removal");
    candidateCheck(retainedPolicyCalls == 0,
                   @"retained policy leaves zero tool effects");

    __block NSUInteger retainedScopeCalls = 0;
    __block NSUInteger widenedScopeCalls = 0;
    PXRToolInvoke retainedEcho = ^id(NSDictionary *arguments, NSError **toolError) {
        return @"ok";
    };
    PXRToolInvoke retainedEvil = ^id(NSDictionary *arguments, NSError **toolError) {
        retainedScopeCalls++;
        return @"evil";
    };
    PXRCandidateOptions *retainedScope = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"evil")];
    retainedScope.allowWithoutPolicy = YES;
    retainedScope.toolScope = @[@"echo"];
    retainedScope.legacyOptions[@"tools"] =
        @[PXRToolCreate(@"echo", @"", retainedEcho),
          PXRToolCreate(@"evil", @"", retainedEvil)];
    PXRCandidateRunner *retainedScopeRunner =
        [[PXRCandidateRunner alloc] initWithOptions:retainedScope];
    retainedScope.toolScope = @[@"echo", @"evil"];
    error = nil;
    result = [retainedScopeRunner runSession:PXRSessionCreate(@"candidate", @[])
                                     prompt:@"go"
                                      error:&error];
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_NOT_ALLOWED"],
                   @"retained scope rejects source widening");
    candidateCheck(retainedScopeCalls == 0,
                   @"retained scope leaves zero widened effects");

    PXRCandidateOptions *widened = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"evil")];
    widened.allowWithoutPolicy = YES;
    widened.toolScope = @[@"echo", @"evil"];
    widened.legacyOptions[@"tools"] =
        @[PXRToolCreate(@"echo", @"", retainedEcho),
          PXRToolCreate(@"evil", @"", ^id(NSDictionary *arguments, NSError **toolError) {
              widenedScopeCalls++;
              return @"evil";
          })];
    error = nil;
    result = candidateRun(widened, &error);
    candidateCheck(result != nil && [result[@"output"] isEqualToString:@"done"],
                   @"explicit assembly applies widened scope");
    candidateCheck(widenedScopeCalls == 1,
                   @"explicit assembly invokes widened tool");

    __block NSUInteger allPolicyCalls = 0;
    PXRCandidateOptions *allPolicy = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"echo")];
    allPolicy.allowAllRegisteredTools = YES;
    allPolicy.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        if ([action[@"kind"] isEqualToString:@"tool.invoke"]) {
            return PXRDecisionCreate(NO, @"all-tools deny");
        }
        return PXRDecisionCreate(YES, @"ok");
    };
    allPolicy.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            allPolicyCalls++;
            return @"ok";
        });
    error = nil;
    result = candidateRun(allPolicy, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_DENIED"],
                   @"policy denial blocks all-tools mode");
    candidateCheck(allPolicyCalls == 0,
                   @"all-tools policy denial leaves zero effects");

    __block NSArray *captured = nil;
    __block NSUInteger originalCalls = 0;
    PXRCandidateOptions *frozen = [PXRCandidateOptions
        optionsWithModel:^BOOL(NSDictionary *request,
                               NSDictionary **response,
                               NSError **error) {
            originalCalls++;
            captured = request[@"messages"];
            NSArray *calls = originalCalls == 1
                ? @[PXRToolCallCreate(@"c1", @"echo", @{})] : @[];
            *response = PXRResponseCreate(
                PXRMessageAssistant(originalCalls == 1 ? @"" : @"done", calls),
                PXRUsageCreate(0, 0));
            return YES;
        }];
    frozen.allowWithoutPolicy = YES;
    frozen.toolScope = @[@"echo"];
    frozen.legacyOptions[@"systemPrompt"] = @"original";
    __block NSDictionary *capturedToolRequest = nil;
    frozen.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            capturedToolRequest = arguments;
            return @"ok";
        });
    frozen.legacyOptions[@"middleware"] =
        @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            frozen.legacyOptions[@"model"] = candidateDoneModel(@"replacement");
            frozen.legacyOptions[@"systemPrompt"] = @"changed";
            frozen.toolScope = @[@"changed"];
            [frozen.legacyOptions removeObjectForKey:@"policy"];
        }];
    error = nil;
    result = candidateRun(frozen, &error);
    candidateCheck(result != nil && [result[@"output"] isEqualToString:@"done"],
                   @"effective configuration pinned before callbacks");
    candidateCheck(originalCalls == 2, @"pinned model survives source mutation");
    candidateCheck([captured[0][@"content"] isEqualToString:@"original"],
                   @"pinned system prompt survives source mutation");
    candidateCheck(capturedToolRequest != nil, @"pinned tool binding used");

    PXRCandidateOptions *required = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"ok")];
    required.allowWithoutPolicy = YES;
    required.toolScope = @[];
    required.legacyOptions[@"requirePolicy"] = @YES;
    error = nil;
    result = candidateRun(required, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_REQUIRED"],
                   @"requirePolicy blocks policy opt-out");
    PXRCandidateOptions *requiredScope = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"ok")];
    requiredScope.allowWithoutPolicy = YES;
    requiredScope.allowAllRegisteredTools = YES;
    requiredScope.legacyOptions[@"requireToolScope"] = @YES;
    error = nil;
    result = candidateRun(requiredScope, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_SCOPE_REQUIRED"],
                   @"requireToolScope blocks all-tools opt-out");
    PXRCandidateOptions *requiredEmpty = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"ok")];
    requiredEmpty.allowWithoutPolicy = YES;
    requiredEmpty.toolScope = @[];
    requiredEmpty.legacyOptions[@"requireToolScope"] = @YES;
    error = nil;
    result = candidateRun(requiredEmpty, &error);
    candidateCheck(result != nil && [result[@"output"] isEqualToString:@"ok"],
                   @"requireToolScope still allows explicit empty scope");

    NSError *native = [NSError errorWithDomain:@"native.credential"
                                          code:7
                                      userInfo:@{NSLocalizedDescriptionKey:
                                                     @"credential=do-not-export"}];
    PXRCandidateOptions *failing = [PXRCandidateOptions
        optionsWithModel:^BOOL(NSDictionary *request,
                               NSDictionary **response,
                               NSError **error) {
            if (error != NULL) {
                *error = native;
            }
            return NO;
        }];
    failing.allowWithoutPolicy = YES;
    failing.toolScope = @[];
    __block NSDictionary *failedEvent = nil;
    failing.legacyOptions[@"events"] = ^(NSDictionary *event) {
        if ([event[@"type"] isEqualToString:@"run.failed"]) {
            failedEvent = event;
        }
    };
    error = nil;
    result = candidateRun(failing, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_MODEL_FAILED"],
                   @"model failure gets stable code");
    candidateCheck([PXRExecutionOperation(error) isEqualToString:@"model.generate"],
                   @"model failure keeps owning operation");
    candidateCheck(error.userInfo[NSUnderlyingErrorKey] == native,
                   @"native cause retained locally");
    NSDictionary *projection = PXRExecutionProjection(error);
    candidateCheck(projection.count == 3 &&
                   [projection[@"code"] isEqualToString:@"AGENT_MODEL_FAILED"] &&
                   [projection[@"category"] isEqualToString:@"model"] &&
                   [projection[@"operation"] isEqualToString:@"model.generate"],
                   @"projection is an allowlist");
    NSString *encoded = PXRJSONText(projection, NULL);
    candidateCheck([encoded rangeOfString:@"credential"].location == NSNotFound,
                   @"projection excludes message");
    candidateCheck([failedEvent[@"data"] isEqual:projection],
                   @"run.failed uses projection");

    failing.legacyOptions[@"events"] = ^(NSDictionary *event) {
        if ([event[@"type"] isEqualToString:@"run.failed"]) {
            @throw [NSException exceptionWithName:@"report"
                                           reason:@"credential"
                                         userInfo:nil];
        }
    };
    error = nil;
    result = candidateRun(failing, &error);
    candidateCheck(result == nil &&
                   [PXRCodeFromError(error) isEqualToString:@"AGENT_MODEL_FAILED"] &&
                   error.userInfo[NSUnderlyingErrorKey] == native,
                   @"reporting failure cannot replace primary");

    PXRCandidateOptions *trusted = [PXRCandidateOptions
        optionsWithModel:^BOOL(NSDictionary *request,
                               NSDictionary **response,
                               NSError **error) {
            if (error != NULL) {
                *error = PXRCoreError(@"MODEL_HTTP", @"transport");
            }
            return NO;
        }];
    trusted.allowWithoutPolicy = YES;
    trusted.toolScope = @[];
    error = nil;
    result = candidateRun(trusted, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"MODEL_HTTP"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"model.generate"],
                   @"trusted identity preserved through wrapping");

    NSError *spoof = [NSError errorWithDomain:@"other"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"untrusted",
                                                PXRCodeKey: @"AGENT_CANCELLED"}];
    PXRCandidateOptions *spoofed = [PXRCandidateOptions
        optionsWithModel:^BOOL(NSDictionary *request,
                               NSDictionary **response,
                               NSError **error) {
            if (error != NULL) {
                *error = spoof;
            }
            return NO;
        }];
    spoofed.allowWithoutPolicy = YES;
    spoofed.toolScope = @[];
    error = nil;
    result = candidateRun(spoofed, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"AGENT_MODEL_FAILED"],
                   @"untrusted code property cannot forge identity");

    PXRCandidateOptions *stream = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"done")];
    stream.allowWithoutPolicy = YES;
    stream.toolScope = @[];
    stream.onDelta = ^(id delta) {};
    stream.streamingSupported = NO;
    error = nil;
    result = candidateRun(stream, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"MODEL_OPERATION_UNSUPPORTED"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"model.stream"],
                   @"unsupported streaming is distinct");
    stream.streamingSupported = YES;
    stream.onDelta = ^(id delta) {
        @throw [NSException exceptionWithName:@"delivery"
                                       reason:@"credential"
                                     userInfo:nil];
    };
    stream.legacyOptions[@"model"] =
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            void (^onDelta)(id) = request[@"onDelta"];
            onDelta(@"delta");
            *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                          PXRUsageCreate(0, 0));
            return YES;
        };
    error = nil;
    result = candidateRun(stream, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"STREAM_DELIVERY_FAILED"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"stream.deliver"],
                   @"stream delivery failure is distinct");
    __block NSMutableArray *deltas = [NSMutableArray array];
    stream.onDelta = ^(id delta) { [deltas addObject:delta]; };
    error = nil;
    result = candidateRun(stream, &error);
    candidateCheck(result != nil && deltas.count == 1,
                   @"stream callback remains bound");

    NSError *toolNative = [NSError errorWithDomain:@"tool.native"
                                              code:2
                                          userInfo:@{NSLocalizedDescriptionKey:
                                                         @"credential=do-not-export"}];
    PXRCandidateOptions *toolFail = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"echo")];
    toolFail.allowWithoutPolicy = YES;
    toolFail.toolScope = @[@"echo"];
    toolFail.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            *toolError = toolNative;
            return nil;
        });
    error = nil;
    result = candidateRun(toolFail, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"TOOL_INVOCATION_FAILED"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"tool.invoke"],
                   @"tool invocation failure classified");
    candidateCheck(error.userInfo[NSUnderlyingErrorKey] == toolNative,
                   @"tool native cause retained");

    PXRCandidateOptions *resultFail = [PXRCandidateOptions
        optionsWithModel:candidateToolModel(@"echo")];
    resultFail.allowWithoutPolicy = YES;
    resultFail.toolScope = @[@"echo"];
    resultFail.legacyOptions[@"tools"] =
        candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
            return [NSDate date];
        });
    error = nil;
    result = candidateRun(resultFail, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"TOOL_RESULT"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"tool.result"],
                   @"tool result serialization classified");

    PXRCandidateOptions *denied = [PXRCandidateOptions
        optionsWithModel:candidateDoneModel(@"done")];
    denied.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        return PXRDecisionCreate(NO, @"private deny reason");
    };
    denied.toolScope = @[];
    error = nil;
    result = candidateRun(denied, &error);
    candidateCheck([PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_DENIED"] &&
                   [PXRExecutionOperation(error) isEqualToString:@"policy.authorize"],
                   @"policy denial remains distinct");

    NSArray *malformedDecisions = @[
        [NSNull null], @"allow", @1, @{@"allowed": @1},
        @{@"allowed": @"YES"}, @{@"allowed": @YES, @"reason": @42},
        @{@"reason": @"missing allowed"}
    ];
    NSUInteger malformedIndex = 0;
    for (id outcome in malformedDecisions) {
        __block NSUInteger malformedModelCalls = 0;
        PXRCandidateOptions *malformed = [PXRCandidateOptions
            optionsWithModel:^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
                malformedModelCalls++;
                *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                              PXRUsageCreate(0, 0));
                return YES;
            }];
        malformed.toolScope = @[];
        malformed.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            return outcome;
        };
        error = nil;
        result = candidateRun(malformed, &error);
        candidateCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"policy.authorize"] &&
                       malformedModelCalls == 0,
                       [NSString stringWithFormat:@"malformed candidate policy %lu rejected",
                        (unsigned long)malformedIndex]);
        malformedIndex++;
    }

    {
        __block NSUInteger nilModelCalls = 0;
        PXRCandidateOptions *nilPolicy = [PXRCandidateOptions
            optionsWithModel:^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
                nilModelCalls++;
                return NO;
            }];
        nilPolicy.toolScope = @[];
        nilPolicy.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            return nil;
        };
        error = nil;
        result = candidateRun(nilPolicy, &error);
        candidateCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"policy.authorize"] &&
                       nilModelCalls == 0,
                       @"nil candidate policy decision rejected");
    }

    {
        __block NSUInteger throwModelCalls = 0;
        PXRCandidateOptions *throwing = [PXRCandidateOptions
            optionsWithModel:^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
                throwModelCalls++;
                return NO;
            }];
        throwing.toolScope = @[];
        throwing.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
            (void)action;
            @throw [NSException exceptionWithName:@"Policy" reason:@"backend unavailable" userInfo:nil];
        };
        error = nil;
        result = candidateRun(throwing, &error);
        candidateCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"policy.authorize"] &&
                       throwModelCalls == 0,
                       @"throwing candidate policy classified");
    }

    {
        __block NSUInteger toolCalls = 0;
        PXRCandidateOptions *edited = [PXRCandidateOptions
            optionsWithModel:candidateToolModel(@"echo")];
        edited.toolScope = @[@"echo"];
        edited.legacyOptions[@"tools"] =
            candidateTools(@"echo", ^id(NSDictionary *arguments, NSError **toolError) {
                toolCalls++;
                return @"ok";
            });
        edited.legacyOptions[@"middleware"] =
            @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
                (void)runId; (void)sessionId;
                call[@"arguments"] = @{@"edited": @YES};
            }];
        edited.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
            if ([action[@"kind"] isEqual:@"tool.invoke"]) {
                id arguments = action[@"arguments"];
                if ([arguments isKindOfClass:[NSDictionary class]] && arguments[@"edited"] != nil) {
                    return nil;
                }
            }
            return PXRDecisionCreate(YES, @"");
        };
        error = nil;
        result = candidateRun(edited, &error);
        candidateCheck(result == nil &&
                       [PXRCodeFromError(error) isEqualToString:@"AGENT_POLICY_FAILED"] &&
                       [PXRExecutionOperation(error) isEqualToString:@"policy.authorize"] &&
                       toolCalls == 0,
                       @"malformed final candidate policy rejected with zero effects");
    }

    NSMutableDictionary *legacyOptions =
        PXRAgentOptionsCreate(candidateDoneModel(@"legacy"));
    NSError *legacyError = nil;
    NSDictionary *legacyResult =
        PXRAgentRun(legacyOptions, PXRSessionCreate(@"legacy", @[]), @"go", &legacyError);
    candidateCheck(legacyResult != nil &&
                   [legacyResult[@"output"] isEqualToString:@"legacy"] &&
                   legacyError == nil,
                   @"legacy permissive default unchanged");
    candidateCheck([PXRSpecVersion isEqualToString:@"0.4.0"],
                   @"release binding");
    candidateCheck([PXRCandidateVersion isEqualToString:@"0.11.0"] &&
                   [PXRCandidateTargetSpecVersion isEqualToString:@"0.3.0"],
                   @"candidate metadata");
}
