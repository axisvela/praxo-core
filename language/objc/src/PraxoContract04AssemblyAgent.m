#import "PraxoContract04Internal.h"

@implementation PXRContract04Assembly (ObjCAgent)

- (nullable NSArray<NSString *> *)frozenToolNames {
    return [self.scopeNames copy];
}

- (nullable NSDictionary<NSString *, id> *)runObjcAgentSession:(NSString *)sessionId
                                                        prompt:(NSString *)prompt
                                                         error:(NSError **)error {
    if (self.cAssembly == nil) {
        if (error != NULL) {
            *error = PXRContract04MakeError(@"AGENT_INVALID_OPTIONS", @"assembly is not active");
        }
        return nil;
    }
    PXRContract04ModelBinding *modelBinding = self.objcModel;
    PXRModelGenerate model = ^BOOL(NSDictionary<NSString *, id> *request,
                                   NSDictionary<NSString *, id> **response,
                                   NSError **modelError) {
        if (modelBinding == nil || modelBinding.generate == nil) {
            if (modelError != NULL) {
                *modelError = PXRCoreError(@"MODEL_ERROR", @"assembled host model missing");
            }
            return NO;
        }
        NSArray *messages = [request[@"messages"] isKindOfClass:[NSArray class]] ? request[@"messages"] : @[];
        NSArray *tools = [request[@"tools"] isKindOfClass:[NSArray class]] ? request[@"tools"] : @[];
        NSDictionary *raw = nil;
        @try {
            raw = modelBinding.generate(messages, tools);
        } @catch (NSException *exception) {
            if (modelError != NULL) {
                *modelError = PXRCoreError(@"MODEL_ERROR", exception.reason ?: @"host model exception");
            }
            return NO;
        }
        if (![raw isKindOfClass:[NSDictionary class]]) {
            if (modelError != NULL) {
                *modelError = PXRCoreError(@"MODEL_ERROR", @"assembled model returned invalid response");
            }
            return NO;
        }
        NSString *content = [raw[@"content"] isKindOfClass:[NSString class]] ? raw[@"content"] : @"";
        NSMutableArray<NSDictionary *> *calls = [NSMutableArray array];
        if ([raw[@"toolCalls"] isKindOfClass:[NSArray class]]) {
            for (NSDictionary *call in raw[@"toolCalls"]) {
                if (![call isKindOfClass:[NSDictionary class]]) {
                    continue;
                }
                NSString *name = [call[@"name"] isKindOfClass:[NSString class]] ? call[@"name"] : @"";
                NSString *callId = [call[@"id"] isKindOfClass:[NSString class]] ? call[@"id"] : [[NSUUID UUID] UUIDString];
                NSDictionary *args = [call[@"arguments"] isKindOfClass:[NSDictionary class]] ? call[@"arguments"] : @{};
                [calls addObject:PXRToolCallCreate(callId, name, args)];
            }
        }
        if (response != NULL) {
            *response = PXRResponseCreate(PXRMessageAssistant(content, calls), PXRUsageCreate(0, 0));
        }
        return YES;
    };

    NSMutableArray<NSDictionary *> *tools = [NSMutableArray array];
    for (NSString *name in self.scopeNames) {
        PXRContract04ToolBinding *toolBinding = self.objcTools[name];
        if (toolBinding == nil) {
            continue;
        }
        PXRToolInvoke invoke = ^id(NSDictionary<NSString *, id> *arguments, NSError **toolError) {
            @try {
                id result = toolBinding.invoke(arguments ?: @{});
                if (result == nil) {
                    if (toolError != NULL) {
                        *toolError = PXRCoreError(@"TOOL_INVOCATION_FAILED", @"assembled tool failed");
                    }
                    return nil;
                }
                return result;
            } @catch (NSException *exception) {
                if (toolError != NULL) {
                    *toolError = PXRCoreError(@"TOOL_INVOCATION_FAILED", exception.reason ?: @"tool exception");
                }
                return nil;
            }
        };
        [tools addObject:PXRToolCreate(name, name, invoke)];
    }

    NSMutableDictionary *options = PXRAgentOptionsCreate(model);
    options[@"tools"] = tools;
    options[@"allowedTools"] = [self.scopeNames copy];
    options[@"toolSelection"] = PXRToolSelectionCreate(self.scopeNames);
    options[@"maxSteps"] = @(self.maxStepsBound > 0 ? self.maxStepsBound : 8);
    options[@"requirePolicy"] = @(self.policyRequired);
    options[@"requireToolScope"] = @NO;
    PXRContract04PolicyBinding *policyBinding = self.objcPolicy;
    if (policyBinding != nil && policyBinding.authorize != nil) {
        options[@"policy"] = ^id(NSDictionary<NSString *, id> *action) {
            NSString *code = policyBinding.authorize(
                action[@"kind"] ?: @"", action[@"sessionId"] ?: @"",
                action[@"toolName"], action[@"arguments"] ?: @{});
            if (code.length == 0) {
                return PXRDecisionCreate(YES, @"allowed");
            }
            if (![code isEqualToString:@"AGENT_POLICY_DENIED"]) {
                @throw [NSException exceptionWithName:@"PXRContract04PolicyBackendError"
                                               reason:code
                                             userInfo:@{PXRCodeKey: code}];
            }
            return PXRDecisionCreate(NO, code);
        };
    }
    return PXRAgentRun(options, PXRSessionCreate(sessionId ?: @"assembly", @[]),
                       prompt ?: @"", error);
}

@end
