#import <Foundation/Foundation.h>

#import "PraxoCore.h"
#import "PraxoJSON.h"
#import "PraxoPortableShared.h"
#import "PraxoContract04.h"
#import "PraxoContract04Internal.h"

static id deepCopyJSON(id value) {
    if (value == nil || value == [NSNull null]) {
        return [NSNull null];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)value) {
            out[key] = deepCopyJSON(((NSDictionary *)value)[key]);
        }
        return out;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in (NSArray *)value) {
            [out addObject:deepCopyJSON(item)];
        }
        return out;
    }
    return [value copy];
}

static void deepPatch(NSMutableDictionary *target, NSDictionary *patch) {
    if (![patch isKindOfClass:[NSDictionary class]]) {
        return;
    }
    for (NSString *key in patch) {
        id value = patch[key];
        if ([value isKindOfClass:[NSDictionary class]] &&
            [target[key] isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *nested = deepCopyJSON(target[key]);
            deepPatch(nested, value);
            target[key] = nested;
        } else {
            target[key] = deepCopyJSON(value);
        }
    }
}

static id valueForPath(id container, NSString *path) {
    id current = container;
    for (NSString *part in [path componentsSeparatedByString:@"."]) {
        if (![current isKindOfClass:[NSDictionary class]] || current[part] == nil) {
            return [NSNull null];
        }
        current = current[part];
    }
    return current;
}

static NSArray *arrayValue(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSDictionary *objectValue(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : @{};
}

static NSString *stringValue(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSData *promoteConfigData(NSData *data) {
    NSMutableData *mutable = [NSMutableData dataWithData:data ?: [NSData data]];
    NSData *from = [@"\"contractVersion\": \"0.3.0\"" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *to = [@"\"contractVersion\": \"0.4.0\"" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange range = [mutable rangeOfData:from options:0 range:NSMakeRange(0, mutable.length)];
    while (range.location != NSNotFound) {
        [mutable replaceBytesInRange:range withBytes:to.bytes length:to.length];
        NSUInteger start = range.location + to.length;
        if (start >= mutable.length) {
            break;
        }
        range = [mutable rangeOfData:from options:0 range:NSMakeRange(start, mutable.length - start)];
    }
    return [mutable copy];
}

static NSDictionary *loadSpecJSON(NSString *specRoot, NSString *relative) {
    NSString *path = [specRoot stringByAppendingPathComponent:relative];
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
    if (text == nil) {
        return nil;
    }
    id value = nil;
    if (!PXRParseJSONText(text, &value, &error) || ![value isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    return value;
}

static PXRContract04Host *defaultManifestHost(void) {
    PXRContract04Host *host = [[PXRContract04Host alloc] init];
    host.bindModel = ^PXRContract04ModelBinding *(NSString *adapter, NSString *model, NSDictionary *hints) {
        (void)adapter; (void)model; (void)hints;
        PXRContract04ModelBinding *binding = [[PXRContract04ModelBinding alloc] init];
        binding.generate = ^NSDictionary *(NSArray *messages, NSArray *tools) {
            (void)messages; (void)tools;
            return @{@"content": @"done", @"toolCalls": @[]};
        };
        return binding;
    };
    host.bindTool = ^PXRContract04ToolBinding *(NSString *name, NSString *bindingId) {
        (void)bindingId;
        PXRContract04ToolBinding *binding = [[PXRContract04ToolBinding alloc] init];
        binding.name = name ?: @"";
        binding.invoke = ^id(NSDictionary *arguments) {
            return arguments ?: @{};
        };
        return binding;
    };
    host.bindPolicy = ^PXRContract04PolicyBinding *(NSString *bindingId) {
        (void)bindingId;
        PXRContract04PolicyBinding *binding = [[PXRContract04PolicyBinding alloc] init];
        binding.authorize = ^NSString *(NSString *kind, NSString *sessionId, NSString *toolName, NSDictionary *arguments) {
            (void)kind; (void)sessionId; (void)toolName; (void)arguments;
            return @"";
        };
        return binding;
    };
    host.mcpServer = ^PXRContract04MCPBinding *(NSString *identifier, NSString *bindingId) {
        PXRContract04MCPBinding *binding = [[PXRContract04MCPBinding alloc] init];
        binding.identifier = identifier ?: @"";
        binding.binding = bindingId ?: @"";
        binding.capabilities = @[@"tools.list", @"tools.call", @"tools.read"];
        binding.owned = NO;
        return binding;
    };
    return host;
}

static BOOL outcomeMatches(NSDictionary *expect, NSError *error, NSDictionary *result,
                           NSArray *toolArgs, NSArray *toolNames, NSArray *events,
                           NSString *lastAuthorized) {
    BOOL expectError = [expect[@"error"] boolValue];
    if (expectError != (error != nil)) {
        return NO;
    }
    if (expect[@"errorCode"] != nil) {
        NSString *code = error != nil ? stringValue(error.userInfo[PXRCodeKey]) : @"";
        if (![code isEqualToString:expect[@"errorCode"]]) {
            return NO;
        }
    }
    if (expect[@"errorContains"] != nil) {
        if (error == nil || [error.localizedDescription rangeOfString:expect[@"errorContains"]].location == NSNotFound) {
            return NO;
        }
    }
    if (expect[@"output"] != nil) {
        if (![stringValue(result[@"output"]) isEqualToString:expect[@"output"]]) {
            return NO;
        }
    }
    if (expect[@"toolInvocations"] != nil) {
        if ((NSInteger)toolArgs.count != [expect[@"toolInvocations"] integerValue]) {
            return NO;
        }
    }
    if (expect[@"events"] != nil && !PXRJSONEqual(events, expect[@"events"])) {
        return NO;
    }
    if (expect[@"invokedArguments"] != nil && !PXRJSONEqual(toolArgs, expect[@"invokedArguments"])) {
        return NO;
    }
    if (expect[@"invokedToolNames"] != nil && !PXRJSONEqual(toolNames, expect[@"invokedToolNames"])) {
        return NO;
    }
    if (expect[@"lastAuthorizedToolName"] != nil) {
        if (![lastAuthorized isEqualToString:expect[@"lastAuthorizedToolName"]]) {
            return NO;
        }
    }
    return YES;
}

static void runGovernanceSuite(NSString *specRoot, void (*check)(BOOL, NSString *),
                               NSUInteger *passedOut, NSUInteger *skippedOut) {
    NSDictionary *fixture = loadSpecJSON(specRoot, @"contract-0.4.0/governance.json");
    check(fixture != nil, @"governance fixture loaded");
    NSUInteger common = 0;
    NSUInteger skipped = 0;
    for (NSDictionary *vector in arrayValue(fixture[@"vectors"])) {
        if ([stringValue(vector[@"scope"]) isEqualToString:@"seam"]) {
            check(objectValue(fixture[@"seams"])[stringValue(vector[@"requiresSeam"])] != nil,
                  @"seam skip declared");
            skipped++;
            continue;
        }
        NSArray<NSString *> *names = arrayValue(vector[@"tools"]);
        NSMutableArray *invokedArgs = [NSMutableArray array];
        NSMutableArray *invokedNames = [NSMutableArray array];
        NSMutableArray *tools = [NSMutableArray array];
        for (NSString *name in names) {
            [tools addObject:PXRToolCreate(name, name, ^id(NSDictionary *arguments, NSError **error) {
                (void)error;
                [invokedArgs addObject:deepCopyJSON(arguments ?: @{})];
                [invokedNames addObject:name];
                return @"recorded";
            })];
        }
        NSMutableArray *script = [NSMutableArray array];
        for (NSDictionary *item in arrayValue(vector[@"script"])) {
            NSMutableArray *calls = [NSMutableArray array];
            for (NSDictionary *call in arrayValue(item[@"toolCalls"])) {
                [calls addObject:PXRToolCallCreate(stringValue(call[@"id"]),
                                                   stringValue(call[@"name"]),
                                                   objectValue(call[@"arguments"]))];
            }
            [script addObject:PXRResponseCreate(PXRMessageAssistant(stringValue(item[@"content"]), calls),
                                                 PXRUsageCreate(0, 0))];
        }
        NSMutableArray *events = [NSMutableArray array];
        NSMutableDictionary *options = PXRAgentOptionsCreate(PXRModelCreateScripted(script));
        options[@"tools"] = tools;
        options[@"allowedTools"] = names;
        options[@"requirePolicy"] = @YES;
        options[@"requireToolScope"] = @YES;
        options[@"maxSteps"] = vector[@"maxSteps"] ?: @8;
        options[@"events"] = ^(NSDictionary *event) {
            [events addObject:stringValue(event[@"type"])];
        };
        NSDictionary *policyDef = objectValue(vector[@"policy"]);
        NSString *policyErrorOnTool = stringValue(vector[@"policyErrorOnTool"]);
        __block NSString *lastAuthorized = @"";
        options[@"policy"] = ^id(NSDictionary *action) {
            if (![stringValue(action[@"kind"]) isEqualToString:@"tool.invoke"]) {
                return PXRDecisionCreate(YES, @"");
            }
            NSString *toolName = stringValue(action[@"toolName"]);
            lastAuthorized = toolName;
            if (policyErrorOnTool.length > 0 && [toolName isEqualToString:policyErrorOnTool]) {
                @throw [NSException exceptionWithName:@"PolicyBackend"
                                               reason:@"backend failed"
                                             userInfo:@{PXRCodeKey: @"AGENT_POLICY_FAILED"}];
            }
            NSDictionary *args = objectValue(action[@"arguments"]);
            if ([arrayValue(policyDef[@"denyTools"]) indexOfObject:toolName] != NSNotFound) {
                return PXRDecisionCreate(NO, @"denied");
            }
            NSString *path = stringValue(policyDef[@"allowNestedPath"]);
            if (path.length == 0) {
                path = stringValue(policyDef[@"allowArgument"]);
            }
            if (path.length > 0) {
                id actual = valueForPath(args, path);
                BOOL allowed = NO;
                for (id candidate in arrayValue(policyDef[@"allowValues"])) {
                    if (PXRJSONEqual(actual, candidate)) {
                        allowed = YES;
                    }
                }
                return PXRDecisionCreate(allowed, allowed ? @"" : @"denied");
            }
            return PXRDecisionCreate(YES, @"");
        };
        NSDictionary *beforePatch = objectValue(vector[@"beforeToolPatch"]);
        NSDictionary *beforeDeep = objectValue(vector[@"beforeToolDeepPatch"]);
        NSString *rename = stringValue(vector[@"beforeToolRename"]);
        if (beforePatch.count > 0 || beforeDeep.count > 0 || rename.length > 0) {
            options[@"middleware"] = @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
                (void)runId; (void)sessionId;
                if (beforePatch.count > 0) {
                    deepPatch(call[@"arguments"], beforePatch);
                }
                if (beforeDeep.count > 0) {
                    deepPatch(call[@"arguments"], beforeDeep);
                }
                if (rename.length > 0) {
                    call[@"name"] = rename;
                }
            }];
        }
        NSString *interruptTool = stringValue(vector[@"interruptTool"]);
        if (interruptTool.length > 0) {
            options[@"interruptOn"] = @[interruptTool];
            NSString *mode = stringValue(vector[@"interrupt"]);
            NSDictionary *callbackPatch = objectValue(vector[@"approvalCallbackPatch"]);
            NSDictionary *interruptArguments = objectValue(vector[@"interruptArguments"]);
            options[@"onInterruptDecision"] = ^NSDictionary *(NSDictionary *interrupt) {
                if (callbackPatch.count > 0) {
                    id call = interrupt[@"call"];
                    if ([call isKindOfClass:[NSMutableDictionary class]]) {
                        id args = ((NSMutableDictionary *)call)[@"arguments"];
                        if ([args isKindOfClass:[NSMutableDictionary class]]) {
                            deepPatch(args, callbackPatch);
                        }
                    }
                }
                if ([mode isEqualToString:@"edit"]) {
                    return PXRInterruptDecisionCreate(PXRInterruptEdit, interruptArguments, nil, nil);
                }
                if ([mode isEqualToString:@"reject"]) {
                    return PXRInterruptDecisionCreate(PXRInterruptReject, nil, nil, @"fixture rejected");
                }
                return PXRInterruptDecisionCreate(PXRInterruptApprove, nil, nil, nil);
            };
        }
        NSError *error = nil;
        NSDictionary *result = PXRAgentRun(options, PXRSessionCreate(@"gov04", @[]), @"go", &error);
        NSDictionary *expect = objectValue(vector[@"expect"]);
        NSArray *outcomes = arrayValue(expect[@"acceptedOutcomes"]);
        if (outcomes.count == 0) {
            outcomes = @[expect];
        }
        BOOL matched = NO;
        for (NSDictionary *candidate in outcomes) {
            if (outcomeMatches(candidate, error, objectValue(result), invokedArgs, invokedNames,
                               events, lastAuthorized)) {
                matched = YES;
            }
        }
        check(matched, [NSString stringWithFormat:@"governance %@ error=%@ args=%@ names=%@ events=%@",
                        stringValue(vector[@"id"]), error.localizedDescription ?: @"none",
                        invokedArgs, invokedNames, events]);
        common++;
    }
    check(common == 11 && skipped == 1, @"governance inventory");
    printf("SPEC04 governance common=%lu passed; skipped=%lu Go-only seam\n",
           (unsigned long)common, (unsigned long)skipped);
    *passedOut = common;
    *skippedOut = skipped;
}

static void runConfigurationSuite(NSString *specRoot, void (*check)(BOOL, NSString *),
                                  NSUInteger *manifestOut, NSUInteger *scenariosOut) {
    NSDictionary *manifest = loadSpecJSON(specRoot, @"contract-0.4.0/config-manifest.json");
    check(manifest != nil, @"config-manifest fixture loaded");
    NSUInteger cases = 0;
    NSUInteger behavioural = 0;
    for (NSDictionary *item in arrayValue(manifest[@"cases"])) {
        NSString *file = stringValue(item[@"file"]);
        NSString *source = [specRoot stringByAppendingPathComponent:
            [@"portable-config" stringByAppendingPathComponent:file]];
        NSData *rawData = [NSData dataWithContentsOfFile:source];
        check(rawData != nil, [NSString stringWithFormat:@"manifest read %@", file]);
        if (rawData == nil) {
            continue;
        }
        NSData *promotedData = promoteConfigData(rawData);
        NSString *promoted = [[NSString alloc] initWithData:promotedData encoding:NSUTF8StringEncoding] ?: @"";
        BOOL valid = [item[@"valid"] boolValue];
        PXRContract04Host *host = defaultManifestHost();
        PXRContract04Options *options = [PXRContract04Options options];
        options.hostAllowNoPolicy = [item[@"hostAllowNoPolicy"] boolValue];
        NSArray<PXRContract04Diagnostic *> *diagnostics = nil;
        PXRContract04Assembly *assembly = [PXRContract04Config assembleData:promotedData host:host
                                                                    options:options diagnostics:&diagnostics];
        check((assembly != nil) == valid,
              [NSString stringWithFormat:@"manifest %@ validity diagnostics=%@", file, diagnostics]);
        NSMutableArray<NSString *> *codes = [NSMutableArray array];
        for (PXRContract04Diagnostic *diag in diagnostics ?: @[]) {
            [codes addObject:[NSString stringWithFormat:@"%@/%@", diag.stage, diag.code]];
        }
        for (NSDictionary *expect in arrayValue(item[@"expect"])) {
            NSString *key = [NSString stringWithFormat:@"%@/%@", stringValue(expect[@"stage"]),
                             stringValue(expect[@"code"])];
            check([codes containsObject:key], [NSString stringWithFormat:@"manifest %@ missing %@", file, key]);
        }
        if (assembly != nil) {
            NSError *runError = nil;
            NSString *output = [assembly runSessionId:@"manifest" prompt:@"go" error:&runError];
            check([output isEqualToString:@"done"], [NSString stringWithFormat:@"manifest run %@ error=%@", file, runError]);
            NSArray<PXRContract04Diagnostic *> *releaseDiags = nil;
            check([assembly releaseWithDiagnostics:&releaseDiags], [NSString stringWithFormat:@"manifest release %@", file]);
            id document = nil;
            PXRParseJSONText(promoted, &document, NULL);
            NSDictionary *agentSpec = objectValue(objectValue(document)[@"agent"]);
            NSMutableArray<NSString *> *declared = [NSMutableArray array];
            for (NSDictionary *toolDef in arrayValue(agentSpec[@"tools"])) {
                [declared addObject:stringValue(toolDef[@"name"])];
            }
            NSDictionary *scopeNode = objectValue(objectValue(agentSpec[@"governance"])[@"toolScope"]);
            NSString *mode = stringValue(scopeNode[@"mode"]);
            NSArray<NSString *> *allowed = [mode isEqualToString:@"named"] ? arrayValue(scopeNode[@"names"]) :
                ([mode isEqualToString:@"none"] ? @[] : declared);
            if (allowed.count > 0) {
                for (NSNumber *denyNumber in @[@NO, @YES]) {
                    BOOL deny = denyNumber.boolValue;
                    NSMutableDictionary *docCopy = deepCopyJSON(document);
                    docCopy[@"agent"][@"governance"][@"policy"] = @{@"mode": @"required",
                        @"binding": @"policy.read.v1"};
                    __block NSInteger effects = 0;
                    PXRContract04Host *testHost = defaultManifestHost();
                    testHost.bindModel = ^PXRContract04ModelBinding *(NSString *adapter, NSString *model, NSDictionary *hints) {
                        (void)adapter; (void)model; (void)hints;
                        PXRContract04ModelBinding *binding = [[PXRContract04ModelBinding alloc] init];
                        __block NSInteger step = 0;
                        binding.generate = ^NSDictionary *(NSArray *messages, NSArray *tools) {
                            (void)tools;
                            NSDictionary *last = [messages.lastObject isKindOfClass:[NSDictionary class]]
                                ? messages.lastObject : @{};
                            if (step == 0) {
                                step = 1;
                                return @{@"content": @"", @"toolCalls": @[
                                    @{@"id": @"c1", @"name": allowed.firstObject,
                                      @"arguments": @{@"text": @"hello"}}]};
                            }
                            (void)last;
                            return @{@"content": @"done", @"toolCalls": @[]};
                        };
                        return binding;
                    };
                    testHost.bindTool = ^PXRContract04ToolBinding *(NSString *name, NSString *bindingId) {
                        (void)bindingId;
                        PXRContract04ToolBinding *binding = [[PXRContract04ToolBinding alloc] init];
                        binding.name = name ?: @"";
                        binding.invoke = ^id(NSDictionary *arguments) {
                            (void)arguments;
                            effects++;
                            return @"ok";
                        };
                        return binding;
                    };
                    testHost.bindPolicy = ^PXRContract04PolicyBinding *(NSString *bindingId) {
                        (void)bindingId;
                        PXRContract04PolicyBinding *binding = [[PXRContract04PolicyBinding alloc] init];
                        binding.authorize = ^NSString *(NSString *kind, NSString *sessionId, NSString *toolName, NSDictionary *arguments) {
                            (void)sessionId; (void)toolName; (void)arguments;
                            if ([kind isEqualToString:@"tool.invoke"] && deny) {
                                return @"AGENT_POLICY_DENIED";
                            }
                            return @"";
                        };
                        return binding;
                    };
                    NSError *encodeError = nil;
                    NSString *encoded = PXRJSONText(docCopy, &encodeError);
                    NSArray<PXRContract04Diagnostic *> *loadDiags = nil;
                    PXRContract04Assembly *loaded = [PXRContract04Config assembleText:encoded host:testHost
                                                                               options:[PXRContract04Options options]
                                                                           diagnostics:&loadDiags];
                    check(loaded != nil, [NSString stringWithFormat:@"manifest allow/deny assemble %@ %@", file, loadDiags]);
                    NSError *behaviorError = nil;
                    if (loaded != nil) {
                        [loaded runSessionId:@"allow-deny" prompt:@"go" error:&behaviorError];
                    }
                    NSString *behaviorCode = behaviorError != nil ? stringValue(behaviorError.userInfo[PXRCodeKey]) : @"";
                    check(effects == (deny ? 0 : 1) &&
                          (deny ? [behaviorCode isEqualToString:@"AGENT_POLICY_DENIED"] : behaviorError == nil),
                          [NSString stringWithFormat:@"manifest real allow/deny %@ deny=%@ effects=%ld code=%@",
                           file, denyNumber, (long)effects, behaviorCode]);
                    if (loaded != nil) {
                        [loaded releaseWithDiagnostics:nil];
                    }
                    behavioural++;
                }
            }
        }
        cases++;
    }
    check(cases == 40, @"manifest case count");

    NSDictionary *shared = loadSpecJSON(specRoot, @"contract-0.4.0/configuration.json");
    NSDictionary *sharedBinding = objectValue(shared[@"binding"]);
    NSUInteger scenarios = 0;
    for (NSDictionary *item in arrayValue(shared[@"cases"])) {
        NSMutableDictionary *document = deepCopyJSON(objectValue(shared[@"document"]));
        NSMutableDictionary *server = [document[@"mcpServers"] firstObject];
        if (item[@"required"] != nil) {
            server[@"required"] = item[@"required"];
        }
        if (item[@"inlineCommand"] != nil) {
            server[@"command"] = item[@"inlineCommand"];
        }
        if ([stringValue(item[@"installedContract"]) isEqualToString:@"0.3.0"]) {
            document[@"contractVersion"] = @"0.3.0";
        }
        NSString *mode = stringValue(item[@"bindings"]);
        PXRContract04Host *host = defaultManifestHost();
        if (item[@"hostCapabilities"] != nil) {
            host.capabilities = arrayValue(item[@"hostCapabilities"]);
        }
        host.mcpServer = ^PXRContract04MCPBinding *(NSString *identifier, NSString *bindingId) {
            if ([mode isEqualToString:@"absent"]) {
                return nil;
            }
            PXRContract04MCPBinding *binding = [[PXRContract04MCPBinding alloc] init];
            binding.identifier = stringValue(sharedBinding[@"id"]);
            binding.binding = [mode isEqualToString:@"mismatched"] ? @"mcp.other.v1" : stringValue(sharedBinding[@"binding"]);
            binding.capabilities = [mode isEqualToString:@"missing-capability"] ? @[@"tools.list"] : arrayValue(sharedBinding[@"capabilities"]);
            binding.owned = NO;
            (void)identifier; (void)bindingId;
            return binding;
        };
        NSArray<PXRContract04Diagnostic *> *diagnostics = nil;
        PXRContract04Assembly *assembly = [PXRContract04Config assembleText:PXRJSONText(document, NULL)
                                                                       host:host
                                                                    options:[PXRContract04Options options]
                                                                diagnostics:&diagnostics];
        NSString *decision = @"accepted";
        NSArray<NSString *> *skipped = @[];
        if (assembly != nil) {
            skipped = assembly.report.skippedMcpServers ?: @[];
            [assembly releaseWithDiagnostics:nil];
        } else {
            NSString *code = diagnostics.firstObject != nil ? diagnostics.firstObject.code : @"";
            if ([code isEqualToString:@"CONFIG_SCHEMA_INVALID"] || [code isEqualToString:@"CONFIG_JSON_INVALID"]) {
                decision = @"schema-denied";
            } else if ([code isEqualToString:@"CONFIG_CONTRACT_UNSUPPORTED"]) {
                decision = @"contract-denied";
            } else if ([code isEqualToString:@"CONFIG_CAPABILITY_UNSUPPORTED"]) {
                decision = @"capability-denied";
            } else {
                decision = @"binding-denied";
            }
        }
        NSDictionary *observed = @{@"decision": decision, @"skipped": skipped};
        check(PXRJSONEqual(observed, objectValue(item[@"expect"])),
              [NSString stringWithFormat:@"configuration %@ observed=%@", stringValue(item[@"id"]), observed]);
        scenarios++;
    }
    check(scenarios == 8, @"configuration scenario count");

    NSString *minimal040 = @"{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\",\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.read.v1\"},\"toolScope\":{\"mode\":\"all-registered\"}},\"tools\":[]}}";
    NSString *minimal030 = [minimal040 stringByReplacingOccurrencesOfString:@"0.4.0" withString:@"0.3.0"];
    check(PXRPortableSharedValidateText(minimal030, NO).count == 0, @"legacy validates 0.3.0");
    PXRPortableSharedBindings *legacyBindings = [[PXRPortableSharedBindings alloc] init];
    __block NSInteger legacyModelCalls = 0;
    legacyBindings.capabilities = @[@"final-tool-reauthorization"];
    legacyBindings.model = ^PXRModelGenerate(NSString *adapter, NSString *model) {
        (void)adapter; (void)model;
        legacyModelCalls++;
        return PXRModelCreateStatic(@"done");
    };
    legacyBindings.tool = ^NSDictionary<NSString *, id> *(NSString *name, NSString *binding) {
        (void)binding;
        return PXRToolCreate(name, name, ^id(NSDictionary *arguments, NSError **error) {
            (void)error;
            return arguments;
        });
    };
    legacyBindings.policy = ^PXRPortablePolicy(NSString *binding) {
        (void)binding;
        return ^id(NSDictionary *action) {
            (void)action;
            return PXRDecisionCreate(YES, @"");
        };
    };
    PXRPortableSharedResult *legacyLoaded = PXRPortableSharedLoadText(minimal030, legacyBindings,
                                                                     [[PXRPortableSharedOptions alloc] init]);
    check(legacyLoaded.ok && legacyLoaded.options != nil && legacyModelCalls == 1, @"legacy loads 0.3.0");
    legacyModelCalls = 0;
    PXRPortableSharedResult *legacyRejected = PXRPortableSharedLoadText(minimal040, legacyBindings,
                                                                       [[PXRPortableSharedOptions alloc] init]);
    BOOL sawLegacyCode = NO;
    for (PXRPortableSharedDiagnostic *diag in legacyRejected.diagnostics ?: @[]) {
        if ([diag.code isEqualToString:@"CONFIG_CONTRACT_UNSUPPORTED"]) {
            sawLegacyCode = YES;
        }
    }
    check(!legacyRejected.ok && sawLegacyCode && legacyModelCalls == 0, @"legacy rejects 0.4.0 before model");
    NSArray<PXRContract04Diagnostic *> *newLegacyDiags = nil;
    PXRContract04Assembly *newRejected = [PXRContract04Config assembleText:minimal030
                                                                       host:defaultManifestHost()
                                                                    options:[PXRContract04Options options]
                                                                diagnostics:&newLegacyDiags];
    check(newRejected == nil && [newLegacyDiags.firstObject.code isEqualToString:@"CONFIG_CONTRACT_UNSUPPORTED"],
          @"0.4.0 loader rejects legacy contract");

    printf("SPEC04 config manifest=%lu scenarios=%lu manifest allow/deny runs=%lu legacy-isolation=1 passed\n",
           (unsigned long)cases, (unsigned long)scenarios, (unsigned long)behavioural);
    *manifestOut = cases;
    *scenariosOut = scenarios;
}

static void runLifecycleSuite(NSString *specRoot, void (*check)(BOOL, NSString *),
                              NSUInteger *testsOut) {
    (void)specRoot;
    NSUInteger tests = 0;
    NSString *baseDoc = @"{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\",\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\"},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.read.v1\"},\"toolScope\":{\"mode\":\"all-registered\"}},\"tools\":[]},\"mcpServers\":[{\"id\":\"a.v1\",\"binding\":\"mcp.a.v1\",\"transport\":\"host-bound\",\"capabilities\":[\"tools.list\",\"tools.call\"]},{\"id\":\"b.v1\",\"binding\":\"mcp.b.v1\",\"transport\":\"host-bound\",\"capabilities\":[\"tools.list\",\"tools.call\"]}]}";

    NSMutableArray<NSString *> *events = [NSMutableArray array];
    PXRContract04Host *rollbackHost = defaultManifestHost();
    rollbackHost.mcpServer = ^PXRContract04MCPBinding *(NSString *identifier, NSString *binding) {
        PXRContract04MCPBinding *bindingObj = [[PXRContract04MCPBinding alloc] init];
        bindingObj.identifier = identifier ?: @"";
        bindingObj.binding = binding ?: @"";
        bindingObj.capabilities = @[@"tools.list", @"tools.call"];
        bindingObj.owned = YES;
        (void)binding;
        return bindingObj;
    };
    rollbackHost.openTransport = ^id(NSString *identifier, NSString *binding) {
        (void)binding;
        [events addObject:[@"open:" stringByAppendingString:identifier ?: @""]];
        if ([identifier isEqualToString:@"b.v1"]) {
            return nil;
        }
        return identifier ?: @"";
    };
    rollbackHost.closeTransport = ^BOOL(id resource) {
        [events addObject:[@"close:" stringByAppendingString:stringValue(resource)]];
        return YES;
    };
    NSArray<PXRContract04Diagnostic *> *diags = nil;
    PXRContract04Assembly *failed = [PXRContract04Config assembleText:baseDoc host:rollbackHost
                                                              options:[PXRContract04Options options]
                                                          diagnostics:&diags];
    check(failed == nil && events.count == 3 && [events[0] isEqualToString:@"open:a.v1"] &&
          [events[1] isEqualToString:@"open:b.v1"] && [events[2] isEqualToString:@"close:a.v1"],
          [NSString stringWithFormat:@"partial open failure rollback diagnostics %@", events]);
    tests++;

    events = [NSMutableArray array];
    PXRContract04Host *borrowHost = defaultManifestHost();
    __block NSInteger closeCount = 0;
    borrowHost.mcpServer = ^PXRContract04MCPBinding *(NSString *identifier, NSString *binding) {
        PXRContract04MCPBinding *bindingObj = [[PXRContract04MCPBinding alloc] init];
        bindingObj.identifier = identifier ?: @"";
        bindingObj.binding = binding ?: @"";
        bindingObj.capabilities = @[@"tools.list", @"tools.call"];
        bindingObj.owned = NO;
        return bindingObj;
    };
    borrowHost.closeTransport = ^BOOL(id resource) {
        (void)resource;
        closeCount++;
        return YES;
    };
    PXRContract04Assembly *borrowed = [PXRContract04Config assembleText:baseDoc host:borrowHost
                                                                options:[PXRContract04Options options]
                                                            diagnostics:&diags];
    check(borrowed != nil && borrowed.report.revision.length == 64, @"borrowed assembly revision pin");
    NSError *runError = nil;
    check([borrowed runSessionId:@"rev" prompt:@"go" error:&runError] != nil, @"assembly runs");
    [borrowed releaseWithDiagnostics:nil];
    [borrowed releaseWithDiagnostics:nil];
    check(closeCount == 0 && borrowed.isReleased, @"borrowed resources never closed");
    NSError *closedError = nil;
    check([borrowed runSessionId:@"closed" prompt:@"go" error:&closedError] == nil, @"released handle cannot run");
    tests++;

    id baseParsed = nil;
    PXRParseJSONText(baseDoc, &baseParsed, NULL);
    NSMutableDictionary *extDocDict = deepCopyJSON(baseParsed);
    extDocDict[@"extensions"] = @[@{@"id": @"middleware.test.v1"}];
    NSString *extDoc = PXRJSONText(extDocDict, NULL);
    events = [NSMutableArray array];
    PXRContract04Host *extHost = defaultManifestHost();
    extHost.mcpServer = rollbackHost.mcpServer;
    extHost.openTransport = ^id(NSString *identifier, NSString *binding) {
        (void)binding;
        [events addObject:[@"open:" stringByAppendingString:identifier ?: @""]];
        return identifier ?: @"";
    };
    extHost.closeTransport = ^BOOL(id resource) {
        (void)resource;
        return YES;
    };
    extHost.extensionInstall = ^id(PXRContract04ExtensionPlan *plan) {
        [events addObject:[@"install:" stringByAppendingString:plan.identifier ?: @""]];
        return plan.identifier ?: @"ext";
    };
    extHost.extensionActivate = ^BOOL(PXRContract04ExtensionPlan *plan, id installed) {
        (void)installed;
        [events addObject:[@"activate:" stringByAppendingString:plan.identifier ?: @""]];
        return NO;
    };
    extHost.extensionCleanup = ^BOOL(PXRContract04ExtensionPlan *plan, id installed) {
        (void)plan; (void)installed;
        [events addObject:@"cleanup"];
        return YES;
    };
    PXRContract04Assembly *extFailed = [PXRContract04Config assembleText:extDoc host:extHost
                                                                 options:[PXRContract04Options options]
                                                             diagnostics:&diags];
    check(extFailed == nil && events.count == 5 &&
          [events[0] isEqualToString:@"open:a.v1"] && [events[1] isEqualToString:@"open:b.v1"] &&
          [events[2] isEqualToString:@"install:middleware.test.v1"] &&
          [events[3] isEqualToString:@"activate:middleware.test.v1"] &&
          [events[4] isEqualToString:@"cleanup"],
          [NSString stringWithFormat:@"extension activation failure cleanup %@", events]);
    tests++;

    PXRContract04Host *unsupportedHost = defaultManifestHost();
    unsupportedHost.extensionSupported = ^BOOL(NSString *identifier) {
        (void)identifier;
        return NO;
    };
    unsupportedHost.extensionPlan = nil;
    unsupportedHost.extensionVerify = nil;
    unsupportedHost.extensionInstall = nil;
    unsupportedHost.extensionActivate = nil;
    unsupportedHost.extensionCleanup = nil;
    PXRContract04Assembly *unsupported = [PXRContract04Config assembleText:extDoc host:unsupportedHost
                                                                   options:[PXRContract04Options options]
                                                               diagnostics:&diags];
    check(unsupported == nil && [diags.firstObject.code isEqualToString:@"CONFIG_EXTENSION_UNSUPPORTED"],
          [NSString stringWithFormat:@"extension preflight before opens diags=%@", diags]);
    tests++;

    for (NSString *field in @[@"maxSteps", @"timeoutMs"]) {
        for (NSString *token in @[@"true", @"0", @"-1", @"1.5", @"2147483648"]) {
            NSString *base = @"{\"apiVersion\":\"praxo.config/v1\",\"contractVersion\":\"0.4.0\",\"agent\":{\"model\":{\"adapter\":\"fixture\",\"model\":\"fixture\",\"timeoutMs\":0},\"governance\":{\"policy\":{\"mode\":\"required\",\"binding\":\"policy.read.v1\"},\"toolScope\":{\"mode\":\"none\"}},\"tools\":[]}}";
            NSString *raw = nil;
            if ([field isEqualToString:@"maxSteps"]) {
                raw = [base stringByReplacingOccurrencesOfString:@"\"governance\":"
                    withString:[NSString stringWithFormat:@"\"limits\":{\"maxSteps\":%@},\"governance\":", token]];
            } else {
                raw = [base stringByReplacingOccurrencesOfString:@"\"timeoutMs\":0"
                    withString:[NSString stringWithFormat:@"\"timeoutMs\":%@", token]];
            }
            NSArray<PXRContract04Diagnostic *> *strictDiags = nil;
            [PXRContract04Config validateText:raw hostAllowNoPolicy:NO diagnostics:&strictDiags];
            BOOL saw = NO;
            for (PXRContract04Diagnostic *diag in strictDiags ?: @[]) {
                if ([diag.code isEqualToString:@"CONFIG_SCHEMA_INVALID"]) {
                    saw = YES;
                }
            }
            check(saw, [NSString stringWithFormat:@"strict numeric %@/%@", field, token]);
        }
    }
    tests++;

    printf("SPEC04 config lifecycle/strictness tests=%lu passed\n", (unsigned long)tests);
    *testsOut = tests;
}

static void runDelegationSuite(NSString *specRoot, void (*check)(BOOL, NSString *),
                               NSUInteger *tracesOut, NSUInteger *stepsOut) {
    NSDictionary *fixture = loadSpecJSON(specRoot, @"contract-0.4.0/delegation.json");
    check(fixture != nil, @"delegation fixture loaded");
    NSUInteger traces = 0;
    NSUInteger steps = 0;
    for (NSDictionary *item in arrayValue(fixture[@"cases"])) {
        NSMutableDictionary *root = deepCopyJSON(objectValue(fixture[@"root"]));
        if (item[@"root"] != nil) {
            deepPatch(root, objectValue(item[@"root"]));
        }
        NSError *initError = nil;
        PXRContract04DelegationManager *manager = [[PXRContract04DelegationManager alloc]
            initWithRoot:root error:&initError];
        check(manager != nil, [NSString stringWithFormat:@"delegation init %@ %@",
                               stringValue(item[@"id"]), initError]);
        if (manager == nil) {
            continue;
        }
        manager.holdWorkers = YES;
        for (NSDictionary *step in arrayValue(item[@"steps"])) {
            NSString *outcome = [manager applyStep:step];
            check([outcome isEqualToString:stringValue(step[@"expect"])],
                  [NSString stringWithFormat:@"%@ step %lu op=%@ got=%@ want=%@",
                   stringValue(item[@"id"]), (unsigned long)steps,
                   stringValue(step[@"op"]), outcome, stringValue(step[@"expect"])]);
            steps++;
        }
        NSDictionary *actual = @{@"effects": @(manager.effects), @"consumed": manager.consumed};
        check(PXRJSONEqual(actual, objectValue(item[@"expect"])),
              [NSString stringWithFormat:@"%@ totals actual=%@", stringValue(item[@"id"]), actual]);
        [manager closeWithTimeout:1.0];
        traces++;
    }
    check(traces == 17, @"17 delegation traces");
    printf("SPEC04 delegation traces=%lu steps=%lu passed\n",
           (unsigned long)traces, (unsigned long)steps);
    *tracesOut = traces;
    *stepsOut = steps;
}

static BOOL waitFlag04(NSCondition *condition, BOOL (^ready)(void), NSTimeInterval timeout) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    [condition lock];
    while (!ready()) {
        if (![condition waitUntilDate:deadline]) {
            [condition unlock];
            return NO;
        }
    }
    [condition unlock];
    return YES;
}

static void runDelegationAgentSuite(NSString *specRoot, void (*check)(BOOL, NSString *),
                                    NSUInteger *testsOut) {
    (void)specRoot;
    NSUInteger tests = 0;
    NSDictionary *root = @{@"tools": @[@"read", @"write"], @"delegable": @[@"read"],
                           @"ceiling": @[@"read", @"write"],
                           @"limits": @{@"childRuns": @2, @"modelCalls": @4, @"toolCalls": @2},
                           @"maxDepth": @2};
    PXRContract04DelegationManager *manager = [[PXRContract04DelegationManager alloc]
        initWithRoot:root workers:2 capacity:8 error:nil];
    check(manager != nil, @"delegation manager created");
    __block NSInteger effects = 0;
    [manager setTool:PXRToolCreate(@"read", @"read", ^id(NSDictionary *arguments, NSError **error) {
        (void)arguments; (void)error;
        effects++;
        return @"read";
    }) forName:@"read"];
    __block NSInteger modelCalls = 0;
    manager.model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        (void)error;
        modelCalls++;
        NSArray *messages = arrayValue(request[@"messages"]);
        NSDictionary *last = [messages.lastObject isKindOfClass:[NSDictionary class]] ? messages.lastObject : @{};
        if ([stringValue(last[@"role"]) isEqualToString:@"tool"]) {
            *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]), PXRUsageCreate(0, 0));
        } else {
            *response = PXRResponseCreate(PXRMessageAssistant(@"", @[
                PXRToolCallCreate(@"c1", @"read", @{@"text": @"hello"})]), PXRUsageCreate(0, 0));
        }
        return YES;
    };
    NSError *launchError = nil;
    PXRContract04DelegationNode *child = [manager launchTaskWithParent:manager.rootNode id:@"a"
                                                                  prompt:@"go" tools:@[@"read"]
                                                              deniedTools:@[] policy:nil error:&launchError];
    check(child != nil, [NSString stringWithFormat:@"real Agent child launch %@", launchError]);
    if (child != nil) {
        NSDictionary *result = [manager waitForTask:child timeout:5.0];
        check([stringValue(result[@"status"]) isEqualToString:@"completed"] && effects == 1,
              [NSString stringWithFormat:@"real Agent child completed %@", result]);
        check([manager.consumed[@"childRuns"] integerValue] == 1 &&
              [manager.consumed[@"modelCalls"] integerValue] == 2 &&
              [manager.consumed[@"toolCalls"] integerValue] == 1, @"real Agent budgets charged");
        PXRContract04DelegationNode *descendant = [manager launchTaskWithParent:child id:@"b"
            prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:&launchError];
        check(descendant != nil, @"real descendant launch");
        if (descendant != nil) {
            NSDictionary *descResult = [manager waitForTask:descendant timeout:5.0];
            check([stringValue(descResult[@"status"]) isEqualToString:@"completed"] && effects == 2,
                  [NSString stringWithFormat:@"real descendant shares budget %@", descResult]);
        }
        NSError *overflow = nil;
        PXRContract04DelegationNode *denied = [manager launchTaskWithParent:manager.rootNode id:@"c"
            prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:&overflow];
        check(denied == nil && overflow != nil && effects == 2, @"exhausted admission has no effects");
    }
    check([manager closeWithTimeout:1.0], @"manager close");
    tests++;

    PXRContract04DelegationManager *policyManager = [[PXRContract04DelegationManager alloc]
        initWithRoot:root workers:1 capacity:4 error:nil];
    [policyManager setTool:PXRToolCreate(@"read", @"read", ^id(NSDictionary *arguments, NSError **error) {
        (void)arguments; (void)error;
        effects++;
        return @"read";
    }) forName:@"read"];
    policyManager.model = manager.model;
    policyManager.policy = ^id(NSDictionary *action) {
        if ([stringValue(action[@"kind"]) isEqualToString:@"tool.invoke"]) {
            return PXRDecisionCreate(NO, @"parent denied");
        }
        return PXRDecisionCreate(YES, @"");
    };
    NSInteger effectsBefore = effects;
    PXRContract04DelegationNode *narrowed = [policyManager launchTaskWithParent:policyManager.rootNode
        id:@"p1" prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:nil];
    check(narrowed != nil, @"policy child launch");
    if (narrowed != nil) {
        NSDictionary *result = [policyManager waitForTask:narrowed timeout:5.0];
        check([stringValue(result[@"status"]) isEqualToString:@"failed"] && effects == effectsBefore &&
              [stringValue(result[@"error"]) isEqualToString:@"policy-denied"],
              [NSString stringWithFormat:@"inherited parent policy enforced %@", result]);
    }
    [policyManager closeWithTimeout:1.0];
    tests++;

    NSArray *malformedOutcomes = @[
        [NSNull null], @"", @1, @{@"allowed": @1},
        @{@"allowed": @"YES"}, @{@"allowed": @YES, @"reason": @42},
        @{@"reason": @"missing allowed"}
    ];
    NSUInteger malformedIndex = 0;
    for (id outcome in malformedOutcomes) {
        PXRContract04DelegationManager *malformedManager = [[PXRContract04DelegationManager alloc]
            initWithRoot:root workers:1 capacity:4 error:nil];
        NSInteger before = effects;
        [malformedManager setTool:PXRToolCreate(@"read", @"read", ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments; (void)error;
            effects++;
            return @"read";
        }) forName:@"read"];
        malformedManager.model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            (void)error;
            NSArray *messages = arrayValue(request[@"messages"]);
            NSDictionary *last = [messages.lastObject isKindOfClass:[NSDictionary class]] ? messages.lastObject : @{};
            if ([stringValue(last[@"role"]) isEqualToString:@"tool"]) {
                *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]), PXRUsageCreate(0, 0));
            } else {
                *response = PXRResponseCreate(PXRMessageAssistant(@"", @[
                    PXRToolCallCreate(@"c1", @"read", @{@"text": @"hello"})]), PXRUsageCreate(0, 0));
            }
            return YES;
        };
        malformedManager.policy = ^id(NSDictionary *action) {
            (void)action;
            return outcome;
        };
        PXRContract04DelegationNode *task = [malformedManager launchTaskWithParent:malformedManager.rootNode
            id:@"m" prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:nil];
        check(task != nil, @"malformed policy child launch");
        if (task != nil) {
            NSDictionary *taskResult = [malformedManager waitForTask:task timeout:5.0];
            check([stringValue(taskResult[@"status"]) isEqualToString:@"failed"] &&
                  [stringValue(taskResult[@"error"]) isEqualToString:@"policy-error"] &&
                  effects == before,
                  [NSString stringWithFormat:@"malformed delegation policy %lu %@",
                   (unsigned long)malformedIndex, taskResult]);
        }
        [malformedManager closeWithTimeout:1.0];
        malformedIndex++;
    }
    tests++;

    {
        PXRContract04DelegationManager *nilManager = [[PXRContract04DelegationManager alloc]
            initWithRoot:root workers:1 capacity:4 error:nil];
        NSInteger before = effects;
        [nilManager setTool:PXRToolCreate(@"read", @"read", ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments; (void)error;
            effects++;
            return @"read";
        }) forName:@"read"];
        nilManager.model = manager.model;
        nilManager.policy = ^id(NSDictionary *action) {
            (void)action;
            return nil;
        };
        PXRContract04DelegationNode *task = [nilManager launchTaskWithParent:nilManager.rootNode
            id:@"n" prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:nil];
        check(task != nil, @"nil policy child launch");
        if (task != nil) {
            NSDictionary *taskResult = [nilManager waitForTask:task timeout:5.0];
            check([stringValue(taskResult[@"status"]) isEqualToString:@"failed"] &&
                  [stringValue(taskResult[@"error"]) isEqualToString:@"policy-error"] &&
                  effects == before,
                  [NSString stringWithFormat:@"nil delegation policy %@", taskResult]);
        }
        [nilManager closeWithTimeout:1.0];
    }
    tests++;

    {
        PXRContract04DelegationManager *throwingManager = [[PXRContract04DelegationManager alloc]
            initWithRoot:root workers:1 capacity:4 error:nil];
        NSInteger before = effects;
        [throwingManager setTool:PXRToolCreate(@"read", @"read", ^id(NSDictionary *arguments, NSError **error) {
            (void)arguments; (void)error;
            effects++;
            return @"read";
        }) forName:@"read"];
        throwingManager.model = manager.model;
        throwingManager.policy = ^id(NSDictionary *action) {
            (void)action;
            @throw [NSException exceptionWithName:@"Policy" reason:@"backend unavailable" userInfo:nil];
        };
        PXRContract04DelegationNode *task = [throwingManager launchTaskWithParent:throwingManager.rootNode
            id:@"t" prompt:@"go" tools:@[@"read"] deniedTools:@[] policy:nil error:nil];
        check(task != nil, @"throwing policy child launch");
        if (task != nil) {
            NSDictionary *taskResult = [throwingManager waitForTask:task timeout:5.0];
            check([stringValue(taskResult[@"status"]) isEqualToString:@"failed"] &&
                  [stringValue(taskResult[@"error"]) isEqualToString:@"policy-error"] &&
                  effects == before,
                  [NSString stringWithFormat:@"throwing delegation policy %@", taskResult]);
        }
        [throwingManager closeWithTimeout:1.0];
    }
    tests++;

    PXRContract04DelegationManager *scopeManager = [[PXRContract04DelegationManager alloc]
        initWithRoot:root workers:1 capacity:4 error:nil];
    NSError *scopeError = nil;
    PXRContract04DelegationNode *widened = [scopeManager launchTaskWithParent:scopeManager.rootNode
        id:@"w1" prompt:@"go" tools:@[@"write"] deniedTools:@[] policy:nil error:&scopeError];
    check(widened == nil && scopeError != nil, @"widening scope rejected");
    PXRContract04DelegationNode *emptyScope = [scopeManager launchTaskWithParent:scopeManager.rootNode
        id:@"e1" prompt:@"go" tools:@[] deniedTools:@[] policy:nil error:nil];
    check(emptyScope != nil, @"empty scope admitted");
    [scopeManager closeWithTimeout:1.0];
    tests++;

    NSDictionary *budgetRoot = @{@"tools": @[@"read"], @"delegable": @[@"read"],
                                 @"ceiling": @[@"read"],
                                 @"limits": @{@"childRuns": @4, @"modelCalls": @4, @"toolCalls": @0},
                                 @"maxDepth": @1};
    PXRContract04DelegationManager *budgetManager = [[PXRContract04DelegationManager alloc]
        initWithRoot:budgetRoot workers:4 capacity:16 error:nil];
    __block NSInteger concurrentEntered = 0;
    NSLock *modelLock = [[NSLock alloc] init];
    budgetManager.model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        (void)request; (void)error;
        [modelLock lock];
        concurrentEntered++;
        [modelLock unlock];
        *response = PXRResponseCreate(PXRMessageAssistant(@"ok", @[]), PXRUsageCreate(0, 0));
        return YES;
    };
    NSMutableArray<PXRContract04DelegationNode *> *accepted = [NSMutableArray array];
    NSInteger refused = 0;
    for (NSInteger index = 0; index < 24; index++) {
        NSError *err = nil;
        PXRContract04DelegationNode *node = [budgetManager launchTaskWithParent:budgetManager.rootNode
            id:[NSString stringWithFormat:@"par-%ld", (long)index] prompt:@"go" tools:@[]
            deniedTools:@[] policy:nil error:&err];
        if (node != nil) {
            [accepted addObject:node];
        } else if ([[stringValue(err.userInfo[PXRCodeKey]) copy] isEqualToString:@"AGENT_INVALID_OPTIONS"]) {
            refused++;
        }
    }
    for (PXRContract04DelegationNode *node in accepted) {
        NSDictionary *result = [budgetManager waitForTask:node timeout:5.0];
        check([stringValue(result[@"status"]) isEqualToString:@"completed"], @"concurrent task completed");
    }
    check(accepted.count == 4 && refused == 20 && concurrentEntered == 4 &&
          [budgetManager.consumed[@"childRuns"] integerValue] == 4,
          [NSString stringWithFormat:@"atomic concurrent admission accepted=%lu refused=%ld entered=%ld",
           (unsigned long)accepted.count, (long)refused, (long)concurrentEntered]);
    [budgetManager closeWithTimeout:1.0];
    tests++;

    NSDictionary *cancelRoot = @{@"tools": @[], @"delegable": @[], @"ceiling": @[],
                                 @"limits": @{@"childRuns": @4, @"modelCalls": @4, @"toolCalls": @0},
                                 @"maxDepth": @1};
    PXRContract04DelegationManager *deferred = [[PXRContract04DelegationManager alloc]
        initWithRoot:cancelRoot workers:1 capacity:2 error:nil];
    NSCondition *deferredGate = [[NSCondition alloc] init];
    __block BOOL deferredStarted = NO;
    __block BOOL deferredRelease = NO;
    deferred.model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        (void)request; (void)error;
        [deferredGate lock];
        deferredStarted = YES;
        [deferredGate broadcast];
        while (!deferredRelease) { [deferredGate wait]; }
        [deferredGate unlock];
        *response = PXRResponseCreate(PXRMessageAssistant(@"late", @[]), PXRUsageCreate(0, 0));
        return YES;
    };
    PXRContract04DelegationNode *deferredNode = [deferred launchTaskWithParent:deferred.rootNode
        id:@"deferred" prompt:@"go" tools:@[] deniedTools:@[] policy:nil error:nil];
    check(deferredNode != nil, @"deferred launch");
    check(waitFlag04(deferredGate, ^BOOL { return deferredStarted; }, 3.0),
          @"deferred runner started");
    check([[deferred cancelNode:deferredNode] isEqualToString:@"cancelled"],
          @"deferred cancel accepted");
    check(deferredNode.isCancelled, @"delegation node exposes cancellation");
    NSDictionary *deferredEarly = [deferred waitForTask:deferredNode timeout:0.15];
    check([stringValue(deferredEarly[@"status"]) isEqualToString:@"timeout"],
          [NSString stringWithFormat:@"running cancel not terminal before runner exit %@", deferredEarly]);
    [deferredGate lock];
    deferredRelease = YES;
    [deferredGate broadcast];
    [deferredGate unlock];
    NSDictionary *deferredFinal = [deferred waitForTask:deferredNode timeout:5.0];
    check([stringValue(deferredFinal[@"status"]) isEqualToString:@"cancelled"] &&
          [stringValue(deferredFinal[@"output"]) isEqualToString:@""] &&
          [stringValue(deferredFinal[@"error"]) isEqualToString:@""] &&
          [deferred.consumed[@"modelCalls"] integerValue] == 1,
          [NSString stringWithFormat:@"running cancel suppresses late result %@", deferredFinal]);
    [deferred closeWithTimeout:1.0];
    tests++;

    PXRContract04DelegationManager *capacityManager = [[PXRContract04DelegationManager alloc]
        initWithRoot:cancelRoot workers:1 capacity:1 error:nil];
    NSCondition *capacityGate = [[NSCondition alloc] init];
    __block BOOL capacityStarted = NO;
    __block BOOL capacityRelease = NO;
    __block NSInteger capacityModelCalls = 0;
    capacityManager.model = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
        (void)request; (void)error;
        [capacityGate lock];
        NSInteger index = capacityModelCalls++;
        if (index == 0) {
            capacityStarted = YES;
            [capacityGate broadcast];
            while (!capacityRelease) { [capacityGate wait]; }
        }
        [capacityGate unlock];
        NSString *content = index == 0 ? @"first" : @"third";
        *response = PXRResponseCreate(PXRMessageAssistant(content, @[]), PXRUsageCreate(0, 0));
        return YES;
    };
    NSError *capacityError = nil;
    PXRContract04DelegationNode *capacityFirst = [capacityManager launchTaskWithParent:capacityManager.rootNode
        id:@"cap-first" prompt:@"go" tools:@[] deniedTools:@[] policy:nil error:&capacityError];
    check(capacityFirst != nil, [NSString stringWithFormat:@"capacity first launch %@", capacityError]);
    check(waitFlag04(capacityGate, ^BOOL { return capacityStarted; }, 3.0),
          @"capacity first runner started");
    PXRContract04DelegationNode *capacitySecond = [capacityManager launchTaskWithParent:capacityManager.rootNode
        id:@"cap-second" prompt:@"go" tools:@[] deniedTools:@[] policy:nil error:&capacityError];
    check(capacitySecond != nil, [NSString stringWithFormat:@"capacity second launch %@", capacityError]);
    check([[capacityManager cancelNode:capacitySecond] isEqualToString:@"cancelled"],
          @"capacity second cancel");
    NSDictionary *capacitySecondResult = [capacityManager waitForTask:capacitySecond timeout:2.0];
    check([stringValue(capacitySecondResult[@"status"]) isEqualToString:@"cancelled"],
          [NSString stringWithFormat:@"capacity second canceled %@", capacitySecondResult]);
    PXRContract04DelegationNode *capacityThird = [capacityManager launchTaskWithParent:capacityManager.rootNode
        id:@"cap-third" prompt:@"go" tools:@[] deniedTools:@[] policy:nil error:&capacityError];
    check(capacityThird != nil,
          [NSString stringWithFormat:@"queued cancel releases capacity %@", capacityError]);
    [capacityGate lock];
    capacityRelease = YES;
    [capacityGate broadcast];
    [capacityGate unlock];
    NSDictionary *capacityFirstResult = [capacityManager waitForTask:capacityFirst timeout:5.0];
    NSDictionary *capacityThirdResult = capacityThird != nil
        ? [capacityManager waitForTask:capacityThird timeout:5.0]
        : @{@"status": @"missing"};
    check([stringValue(capacityFirstResult[@"status"]) isEqualToString:@"completed"] &&
          [stringValue(capacityFirstResult[@"output"]) isEqualToString:@"first"] &&
          [stringValue(capacityThirdResult[@"status"]) isEqualToString:@"completed"] &&
          [stringValue(capacityThirdResult[@"output"]) isEqualToString:@"third"] &&
          capacityModelCalls == 2 &&
          [capacityManager.consumed[@"childRuns"] integerValue] == 3 &&
          [capacityManager.consumed[@"modelCalls"] integerValue] == 2,
          [NSString stringWithFormat:@"queued cancel capacity reuse first=%@ third=%@ calls=%ld",
           capacityFirstResult, capacityThirdResult, (long)capacityModelCalls]);
    check([[capacityManager cancelNode:capacityFirst] isEqualToString:@"cancelled"],
          @"completed node cancel accepted");
    NSDictionary *capacityPreserved = [capacityManager waitForTask:capacityFirst timeout:1.0];
    check([stringValue(capacityPreserved[@"status"]) isEqualToString:@"completed"] &&
          [stringValue(capacityPreserved[@"output"]) isEqualToString:@"first"],
          [NSString stringWithFormat:@"completed terminal snapshot preserved %@", capacityPreserved]);
    [capacityManager closeWithTimeout:1.0];
    tests++;

    NSData *badLimits = [@"{\"childRuns\":1.0,\"modelCalls\":1,\"toolCalls\":1,\"maxDepth\":1}" dataUsingEncoding:NSUTF8StringEncoding];
    NSError *limitError = nil;
    check(![PXRContract04DelegationManager parseStrictLimitsData:badLimits limits:nil error:&limitError],
          @"strict limits reject float");
    tests++;

    printf("SPEC04 real Agent tests=%lu concurrency=1 admitted=%lu denied=%ld passed\n",
           (unsigned long)tests, (unsigned long)accepted.count, (long)refused);
    *testsOut = tests;
}

void runSpec04Tests(NSString *specRoot, void (*check)(BOOL, NSString *)) {
    printf("SPEC04 ObjC module=%s specRoot=%s\n",
           [PXRContract04Config sourceFileOrigin].UTF8String ?: "", specRoot.UTF8String ?: "");
    NSString *version = PXRContract04SpecVersion;
    check([version isEqualToString:@"0.4.0"], @"contract04 spec version");
    check([PXRContract04SDKVersion isEqualToString:@"0.22.0"], @"contract04 sdk version");
    NSUInteger governance = 0, skipped = 0, manifest = 0, scenarios = 0;
    NSUInteger lifecycle = 0, traces = 0, steps = 0, agentTests = 0;
    runGovernanceSuite(specRoot, check, &governance, &skipped);
    runConfigurationSuite(specRoot, check, &manifest, &scenarios);
    runLifecycleSuite(specRoot, check, &lifecycle);
    runDelegationSuite(specRoot, check, &traces, &steps);
    runDelegationAgentSuite(specRoot, check, &agentTests);
    printf("SPEC04-OBJC-PASS governance=%lu manifest=%lu scenarios=%lu traces=%lu realAgent=%lu lifecycle=%lu token=spec04-objc-all-suites-passed\n",
           (unsigned long)governance, (unsigned long)manifest, (unsigned long)scenarios,
           (unsigned long)traces, (unsigned long)agentTests, (unsigned long)lifecycle);
}
