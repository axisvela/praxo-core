#import "PraxoPortableShared.h"

BOOL PXRPSIsDictionary(id value);
BOOL PXRPSIsArray(id value);

static NSString *PXRPSString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSArray *PXRPSArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static PXRPortableSharedResult *PXRPSFailure(NSString *stage,
                                             NSString *code,
                                             NSString *path) {
    PXRPortableSharedResult *result = [[PXRPortableSharedResult alloc] init];
    result.diagnostics = @[[PXRPortableSharedDiagnostic diagnosticWithStage:stage
                                                                       code:code
                                                                       path:path]];
    return result;
}

static NSString *PXRPSBindingForTool(NSArray *tools, NSString *name) {
    for (id candidate in tools) {
        if (!PXRPSIsDictionary(candidate)) {
            continue;
        }
        NSDictionary *tool = candidate;
        if ([PXRPSString(tool[@"name"]) isEqualToString:name]) {
            return PXRPSString(tool[@"binding"]);
        }
    }
    return @"";
}

static void PXRPCleanupExtensions(
    PXRPortableSharedBindings *host,
    NSArray<PXRPortableSharedExtensionPlan *> *plans) {
    if (host.extensionCleanup == nil) {
        return;
    }
    for (PXRPortableSharedExtensionPlan *plan in [plans reverseObjectEnumerator]) {
        (void)host.extensionCleanup(plan);
    }
}

PXRPortableSharedResult *PXRPortableSharedLoadData(
    NSData *data,
    PXRPortableSharedBindings *bindings,
    PXRPortableSharedOptions *options) {
    PXRPortableSharedBindings *host =
        bindings != nil ? bindings : [[PXRPortableSharedBindings alloc] init];
    PXRPortableSharedOptions *settings =
        options != nil ? options : [[PXRPortableSharedOptions alloc] init];
    NSData *input = data ?: [NSData data];
    NSArray<PXRPortableSharedDiagnostic *> *diagnostics =
        PXRPortableSharedValidateData(input, settings.hostAllowNoPolicy);
    if (diagnostics.count > 0) {
        PXRPortableSharedResult *result =
            [[PXRPortableSharedResult alloc] init];
        result.diagnostics = diagnostics;
        return result;
    }
    NSString *text = [[NSString alloc] initWithData:input
                                           encoding:NSUTF8StringEncoding];
    id rootValue = nil;
    if (text == nil || !PXRParseJSONText(text, &rootValue, NULL)
        || !PXRPSIsDictionary(rootValue)) {
        return PXRPSFailure(@"parse", @"CONFIG_JSON_INVALID", @"config");
    }
    NSDictionary *root = rootValue;
    NSDictionary *agent = root[@"agent"];
    NSDictionary *governance = agent[@"governance"];
    if (![PXRPSString(root[@"contractVersion"])
            isEqualToString:PXRPortableSharedContractVersion]) {
        return PXRPSFailure(@"assembly", @"CONFIG_CONTRACT_UNSUPPORTED",
                            @"contractVersion");
    }

    long long steps = PXRPortableSharedDefaultMaxSteps;
    id limitsValue = agent[@"limits"];
    if (PXRPSIsDictionary(limitsValue)) {
        NSDictionary *limits = limitsValue;
        if (limits[@"maxSteps"] != nil) {
            steps = [limits[@"maxSteps"] longLongValue];
        }
    }
    if (settings.maxStepsCeiling > 0 && steps > settings.maxStepsCeiling) {
        return PXRPSFailure(@"assembly", @"CONFIG_MAX_STEPS_CEILING",
                            @"agent.limits.maxSteps");
    }

    NSArray *requirements = agent[@"requirements"];
    if (PXRPSIsArray(requirements)) {
        NSArray *capabilities = PXRPSArray(host.capabilities);
        for (id requirement in requirements) {
            BOOL supported = NO;
            for (id capability in capabilities) {
                if ([capability isEqual:requirement]) {
                    supported = YES;
                    break;
                }
            }
            if (!supported) {
                return PXRPSFailure(@"assembly",
                                    @"CONFIG_CAPABILITY_UNSUPPORTED",
                                    @"agent.requirements");
            }
        }
    }

    NSMutableArray<NSString *> *mcpServers = [NSMutableArray array];
    NSMutableArray<NSString *> *skippedMcp = [NSMutableArray array];
    NSArray *serverNodes = root[@"mcpServers"];
    if (PXRPSIsArray(serverNodes)) {
        for (NSDictionary *server in serverNodes) {
            NSString *identifier = PXRPSString(server[@"id"]);
            NSString *binding = PXRPSString(server[@"binding"]);
            BOOL required = server[@"required"] == nil || [server[@"required"] boolValue];
            PXRPortableSharedMCPServerBinding *instance =
                host.mcpServer != nil ? host.mcpServer(identifier, binding) : nil;
            BOOL matched = instance != nil
                && [instance.identifier isEqualToString:identifier]
                && [instance.binding isEqualToString:binding];
            if (!matched) {
                if (required) {
                    return PXRPSFailure(@"binding", @"CONFIG_BINDING_UNRESOLVED", @"mcpServers");
                }
                [skippedMcp addObject:identifier];
                continue;
            }
            BOOL missing = NO;
            for (id cap in PXRPSArray(server[@"capabilities"])) {
                if (![PXRPSArray(instance.capabilities) containsObject:cap]) {
                    missing = YES;
                    break;
                }
            }
            if (missing) {
                if (required) {
                    return PXRPSFailure(@"binding", @"CONFIG_BINDING_UNRESOLVED", @"mcpServers.capabilities");
                }
                [skippedMcp addObject:identifier];
                continue;
            }
            [mcpServers addObject:identifier];
        }
    }

    NSMutableArray<NSString *> *extensions = [NSMutableArray array];
    NSMutableArray<NSString *> *skipped = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *pendingExtensions = [NSMutableArray array];
    NSArray *extensionNodes = root[@"extensions"];
    if (PXRPSIsArray(extensionNodes)) {
        for (id candidate in extensionNodes) {
            NSDictionary *extension = candidate;
            NSString *identifier = PXRPSString(extension[@"id"]);
            BOOL required = extension[@"required"] == nil
                || [extension[@"required"] boolValue];
            id configValue = extension[@"config"];
            NSDictionary *config = PXRPSIsDictionary(configValue)
                ? configValue : @{};
            if (host.extensionPlan != nil) {
                PXRPortableSharedExtensionPlan *plan =
                    host.extensionPlan(identifier, config);
                if (plan == nil) {
                    if (required) {
                        return PXRPSFailure(@"semantics",
                                            @"CONFIG_EXTENSION_UNSUPPORTED",
                                            @"extensions");
                    }
                    [skipped addObject:identifier];
                    continue;
                }
                if (![plan.identifier isEqualToString:identifier]) {
                    return PXRPSFailure(@"assembly",
                                        @"CONFIG_EXTENSION_UNRESOLVED",
                                        @"extensions");
                }
                [pendingExtensions addObject:@{ @"id": identifier,
                                                @"plan": plan,
                                                @"config": config }];
                continue;
            }
            BOOL supported = host.extensionSupported != nil
                && host.extensionSupported(identifier);
            if (!supported) {
                if (required) {
                    return PXRPSFailure(@"semantics",
                                        @"CONFIG_EXTENSION_UNSUPPORTED",
                                        @"extensions");
                }
                [skipped addObject:identifier];
                continue;
            }
            [pendingExtensions addObject:@{ @"id": identifier,
                                            @"config": config }];
        }
    }

    NSDictionary *modelNode = agent[@"model"];
    PXRPortableSharedModelHints *hints =
        [[PXRPortableSharedModelHints alloc] init];
    id baseURL = modelNode[@"baseUrl"];
    if ([baseURL isKindOfClass:[NSString class]]) {
        hints.baseURL = baseURL;
    }
    id credentialsValue = modelNode[@"credentials"];
    if (PXRPSIsDictionary(credentialsValue)) {
        NSDictionary *credentials = credentialsValue;
        id apiKeyEnv = credentials[@"apiKeyEnv"];
        if ([apiKeyEnv isKindOfClass:[NSString class]]) {
            hints.credentialEnv = apiKeyEnv;
        }
    }
    id timeoutValue = modelNode[@"timeoutMs"];
    if (PXRIsNumberValue(timeoutValue)) {
        hints.timeoutMs = @([timeoutValue longLongValue]);
    }
    PXRModelGenerate model = nil;
    if (host.modelWithHints != nil) {
        model = host.modelWithHints(PXRPSString(modelNode[@"adapter"]),
                                    PXRPSString(modelNode[@"model"]), hints);
    } else if (host.model != nil) {
        model = host.model(PXRPSString(modelNode[@"adapter"]),
                           PXRPSString(modelNode[@"model"]));
    }
    if (model == nil) {
        return PXRPSFailure(@"assembly", @"CONFIG_BINDING_UNRESOLVED",
                            @"agent.model");
    }

    id policyValue = governance[@"policy"];
    NSDictionary *policyNode = PXRPSIsDictionary(policyValue)
        ? policyValue : nil;
    NSString *policyMode = PXRPSString(policyNode[@"mode"]);
    id policy = nil;
    if ([policyMode isEqualToString:@"required"]) {
        if (host.policy == nil) {
            return PXRPSFailure(@"assembly", @"CONFIG_BINDING_UNRESOLVED",
                                @"agent.governance.policy");
        }
        policy = host.policy(PXRPSString(policyNode[@"binding"]));
        if (policy == nil) {
            return PXRPSFailure(@"assembly", @"CONFIG_BINDING_UNRESOLVED",
                                @"agent.governance.policy");
        }
    } else if ([policyMode isEqualToString:@"none"]) {
        if (!settings.hostAllowNoPolicy) {
            return PXRPSFailure(@"semantics",
                                @"CONFIG_POLICY_NOT_PERMITTED",
                                @"agent.governance.policy");
        }
    } else {
        return PXRPSFailure(@"assembly", @"CONFIG_SCHEMA_INVALID",
                            @"agent.governance.policy");
    }

    NSArray *declaredTools = PXRPSArray(agent[@"tools"]);
    NSDictionary *scope = governance[@"toolScope"];
    NSString *scopeMode = PXRPSString(scope[@"mode"]);
    NSArray *allowed = @[];
    if ([scopeMode isEqualToString:@"named"]) {
        allowed = scope[@"names"];
    } else if ([scopeMode isEqualToString:@"all-registered"]) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (id candidate in declaredTools) {
            NSDictionary *tool = candidate;
            [names addObject:PXRPSString(tool[@"name"])];
        }
        allowed = names;
    } else if (![scopeMode isEqualToString:@"none"]) {
        return PXRPSFailure(@"assembly", @"CONFIG_SCHEMA_INVALID",
                            @"agent.governance.toolScope");
    }

    NSMutableArray<NSDictionary<NSString *, id> *> *registry =
        [NSMutableArray array];
    for (NSString *name in allowed) {
        if (host.tool == nil) {
            return PXRPSFailure(@"assembly", @"CONFIG_BINDING_UNRESOLVED",
                                @"agent.tools");
        }
        NSDictionary<NSString *, id> *tool =
            host.tool(name, PXRPSBindingForTool(declaredTools, name));
        if (!PXRPSIsDictionary(tool)
            || ![PXRPSString(tool[@"name"]) isEqualToString:name]) {
            return PXRPSFailure(@"assembly", @"CONFIG_BINDING_UNRESOLVED",
                                @"agent.tools");
        }
        [registry addObject:tool];
    }

    NSArray<NSString *> *scopeNames = allowed;
    if (scopeNames.count == 0) {
        scopeNames = @[PXRPortableSharedEmptyScopeSentinel];
    }

    NSMutableArray<PXRPortableSharedExtensionPlan *> *activated =
        [NSMutableArray array];
    for (NSDictionary *pending in pendingExtensions) {
        NSString *identifier = pending[@"id"];
        PXRPortableSharedExtensionPlan *plan = pending[@"plan"];
        if (plan != nil) {
            if (host.extensionInstall == nil || !host.extensionInstall(plan)) {
                PXRPCleanupExtensions(host, activated);
                return PXRPSFailure(@"assembly",
                                    @"CONFIG_EXTENSION_UNRESOLVED",
                                    @"extensions");
            }
            if (host.extensionActivate == nil || !host.extensionActivate(plan)) {
                [activated addObject:plan];
                PXRPCleanupExtensions(host, activated);
                return PXRPSFailure(@"assembly",
                                    @"CONFIG_EXTENSION_UNRESOLVED",
                                    @"extensions");
            }
            [activated addObject:plan];
        } else if (host.extensionResolve != nil) {
            if (!host.extensionResolve(identifier, pending[@"config"])) {
                return PXRPSFailure(@"assembly",
                                    @"CONFIG_EXTENSION_UNRESOLVED",
                                    @"extensions");
            }
        }
        [extensions addObject:identifier];
    }

    NSMutableDictionary<NSString *, id> *agentOptions =
        PXRAgentOptionsCreate(model);
    agentOptions[@"tools"] = registry;
    if (policy != nil) {
        agentOptions[@"policy"] = policy;
    }
    agentOptions[@"maxSteps"] = @(steps);
    agentOptions[@"allowedTools"] = scopeNames;
    agentOptions[@"toolSelection"] = PXRToolSelectionCreate(scopeNames);
    agentOptions[@"requirePolicy"] =
        @([policyMode isEqualToString:@"required"]);
    agentOptions[@"requireToolScope"] = @YES;

    PXRPortableSharedResult *result = [[PXRPortableSharedResult alloc] init];
    result.options = agentOptions;
    result.extensions = extensions;
    result.skippedExtensions = skipped;
    result.mcpServers = mcpServers;
    result.skippedMcpServers = skippedMcp;
    result.diagnostics = @[];
    return result;
}

PXRPortableSharedResult *PXRPortableSharedLoadText(
    NSString *text,
    PXRPortableSharedBindings *bindings,
    PXRPortableSharedOptions *options) {
    NSData *data = [(text ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return PXRPSFailure(@"parse", @"CONFIG_JSON_INVALID_UTF8", @"config");
    }
    return PXRPortableSharedLoadData(data, bindings, options);
}
