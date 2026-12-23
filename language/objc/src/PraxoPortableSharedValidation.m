#import "PraxoPortableShared.h"

BOOL PXRPSIsDictionary(id value);
BOOL PXRPSIsArray(id value);
BOOL PXRPSNonEmptyString(id value);
BOOL PXRPSReadInteger(id value, long long * _Nullable result);
BOOL PXRPSOnlyKeys(NSDictionary *object, NSArray<NSString *> *keys);

static BOOL PXRPSSchemaFail(NSMutableArray<PXRPortableSharedDiagnostic *> *out,
                            NSString *path) {
    [out addObject:[PXRPortableSharedDiagnostic diagnosticWithStage:@"schema"
                                                                code:@"CONFIG_SCHEMA_INVALID"
                                                                path:path]];
    return NO;
}

static BOOL PXRPSIsSemver(NSString *text) {
    return PXRMatchesFull(@"[0-9]+\\.[0-9]+\\.[0-9]+", text);
}

static BOOL PXRPSIsEnvName(NSString *text) {
    return PXRMatchesFull(@"[A-Za-z_][A-Za-z0-9_]*", text);
}

static BOOL PXRPSIsRequirement(NSString *text) {
    return PXRMatchesFull(@"[a-z0-9][a-z0-9.-]*", text);
}

static BOOL PXRPSIsExtension(NSString *text) {
    return PXRMatchesFull(
        @"[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+", text);
}

static BOOL PXRPSCheckModel(id value,
                            NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsDictionary(value)
        || !PXRPSOnlyKeys(value, @[@"adapter", @"model", @"baseUrl",
                                   @"credentials", @"timeoutMs"])) {
        return PXRPSSchemaFail(out, @"agent.model");
    }
    NSDictionary *model = value;
    if (!PXRPSNonEmptyString(model[@"adapter"])
        || !PXRPSNonEmptyString(model[@"model"])) {
        return PXRPSSchemaFail(out, @"agent.model");
    }
    if (model[@"baseUrl"] != nil) {
        id baseUrl = model[@"baseUrl"];
        if (![baseUrl isKindOfClass:[NSString class]]
            || (!PXRStringHasPrefix(baseUrl, @"http://")
                && !PXRStringHasPrefix(baseUrl, @"https://"))) {
            return PXRPSSchemaFail(out, @"agent.model.baseUrl");
        }
    }
    if (model[@"credentials"] != nil) {
        id credentials = model[@"credentials"];
        if (!PXRPSIsDictionary(credentials)
            || !PXRPSOnlyKeys(credentials, @[@"apiKeyEnv"])) {
            return PXRPSSchemaFail(out, @"agent.model.credentials");
        }
        NSDictionary *credentialNode = credentials;
        id apiKeyEnv = credentialNode[@"apiKeyEnv"];
        if (!PXRPSNonEmptyString(apiKeyEnv)
            || !PXRPSIsEnvName(apiKeyEnv)) {
            return PXRPSSchemaFail(out,
                                   @"agent.model.credentials.apiKeyEnv");
        }
    }
    if (model[@"timeoutMs"] != nil) {
        long long timeout = 0;
        if (!PXRPSReadInteger(model[@"timeoutMs"], &timeout)
            || timeout < 1 || timeout > 2147483647LL) {
            return PXRPSSchemaFail(out, @"agent.model.timeoutMs");
        }
    }
    return YES;
}

static BOOL PXRPSCheckPolicy(id value,
                             NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsDictionary(value)
        || !PXRPSOnlyKeys(value, @[@"mode", @"binding"])) {
        return PXRPSSchemaFail(out, @"agent.governance.policy");
    }
    NSDictionary *policy = value;
    if (![policy[@"mode"] isKindOfClass:[NSString class]]) {
        return PXRPSSchemaFail(out, @"agent.governance.policy.mode");
    }
    NSString *mode = policy[@"mode"];
    if ([mode isEqualToString:@"required"]) {
        if (!PXRPSNonEmptyString(policy[@"binding"])) {
            return PXRPSSchemaFail(out,
                                   @"agent.governance.policy.binding");
        }
    } else if ([mode isEqualToString:@"none"]) {
        if (policy[@"binding"] != nil) {
            return PXRPSSchemaFail(out,
                                   @"agent.governance.policy.binding");
        }
    } else {
        return PXRPSSchemaFail(out, @"agent.governance.policy.mode");
    }
    return YES;
}

static BOOL PXRPSCheckToolScope(
    id value, NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsDictionary(value)
        || !PXRPSOnlyKeys(value, @[@"mode", @"names"])) {
        return PXRPSSchemaFail(out, @"agent.governance.toolScope");
    }
    NSDictionary *scope = value;
    if (![scope[@"mode"] isKindOfClass:[NSString class]]) {
        return PXRPSSchemaFail(out, @"agent.governance.toolScope.mode");
    }
    NSString *mode = scope[@"mode"];
    if ([mode isEqualToString:@"named"]) {
        id names = scope[@"names"];
        if (!PXRPSIsArray(names) || [names count] == 0) {
            return PXRPSSchemaFail(out,
                                   @"agent.governance.toolScope.names");
        }
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (id name in names) {
            if (!PXRPSNonEmptyString(name) || [seen containsObject:name]) {
                return PXRPSSchemaFail(out,
                                       @"agent.governance.toolScope.names");
            }
            [seen addObject:name];
        }
    } else if ([mode isEqualToString:@"none"]
               || [mode isEqualToString:@"all-registered"]) {
        if (scope[@"names"] != nil) {
            return PXRPSSchemaFail(out,
                                   @"agent.governance.toolScope.names");
        }
    } else {
        return PXRPSSchemaFail(out, @"agent.governance.toolScope.mode");
    }
    return YES;
}

static BOOL PXRPSCheckTools(id value,
                            NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsArray(value)) {
        return PXRPSSchemaFail(out, @"agent.tools");
    }
    for (id candidate in value) {
        if (!PXRPSIsDictionary(candidate)) {
            return PXRPSSchemaFail(out, @"agent.tools");
        }
        NSDictionary *tool = candidate;
        if (!PXRPSOnlyKeys(tool, @[@"name", @"binding"])
            || !PXRPSNonEmptyString(tool[@"name"])
            || !PXRPSNonEmptyString(tool[@"binding"])) {
            return PXRPSSchemaFail(out, @"agent.tools");
        }
    }
    return YES;
}

static BOOL PXRPSCheckLimits(id value,
                             NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsDictionary(value)
        || !PXRPSOnlyKeys(value, @[@"maxSteps"])) {
        return PXRPSSchemaFail(out, @"agent.limits");
    }
    NSDictionary *limits = value;
    if (limits[@"maxSteps"] != nil) {
        long long steps = 0;
        if (!PXRPSReadInteger(limits[@"maxSteps"], &steps)
            || steps < 1 || steps > 2147483647LL) {
            return PXRPSSchemaFail(out, @"agent.limits.maxSteps");
        }
    }
    return YES;
}

static BOOL PXRPSCheckRequirements(
    id value, NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsArray(value)) {
        return PXRPSSchemaFail(out, @"agent.requirements");
    }
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id item in value) {
        if (!PXRPSNonEmptyString(item) || !PXRPSIsRequirement(item)
            || [seen containsObject:item]) {
            return PXRPSSchemaFail(out, @"agent.requirements");
        }
        [seen addObject:item];
    }
    return YES;
}

static BOOL PXRPSCheckExtensions(
    id value, NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsArray(value)) {
        return PXRPSSchemaFail(out, @"extensions");
    }
    for (id candidate in value) {
        if (!PXRPSIsDictionary(candidate)) {
            return PXRPSSchemaFail(out, @"extensions");
        }
        NSDictionary *extension = candidate;
        if (!PXRPSOnlyKeys(extension, @[@"id", @"required", @"config"])) {
            return PXRPSSchemaFail(out, @"extensions");
        }
        id identifier = extension[@"id"];
        if (!PXRPSNonEmptyString(identifier)
            || !PXRPSIsExtension(identifier)) {
            return PXRPSSchemaFail(out, @"extensions[].id");
        }
        id required = extension[@"required"];
        if (required != nil && !PXRIsBooleanValue(required)) {
            return PXRPSSchemaFail(out, @"extensions[].required");
        }
        id config = extension[@"config"];
        if (config != nil && !PXRPSIsDictionary(config)) {
            return PXRPSSchemaFail(out, @"extensions[].config");
        }
    }
    return YES;
}

static BOOL PXRPSCheckMCPServers(
    id value, NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSIsArray(value)) return PXRPSSchemaFail(out, @"mcpServers");
    NSSet *allowedCaps = [NSSet setWithArray:@[@"tools.list", @"tools.call", @"tools.read"]];
    for (id candidate in value) {
        if (!PXRPSIsDictionary(candidate)) return PXRPSSchemaFail(out, @"mcpServers");
        NSDictionary *server = candidate;
        if (!PXRPSOnlyKeys(server, @[@"id", @"transport", @"required", @"capabilities", @"binding"]))
            return PXRPSSchemaFail(out, @"mcpServers");
        if (!PXRPSNonEmptyString(server[@"id"]) || !PXRPSIsExtension(server[@"id"]))
            return PXRPSSchemaFail(out, @"mcpServers[].id");
        if (![server[@"transport"] isKindOfClass:[NSString class]]
            || ![server[@"transport"] isEqualToString:@"host-bound"])
            return PXRPSSchemaFail(out, @"mcpServers[].transport");
        if (server[@"required"] != nil && !PXRIsBooleanValue(server[@"required"]))
            return PXRPSSchemaFail(out, @"mcpServers[].required");
        if (!PXRPSNonEmptyString(server[@"binding"]))
            return PXRPSSchemaFail(out, @"mcpServers[].binding");
        if (server[@"capabilities"] != nil) {
            if (!PXRPSIsArray(server[@"capabilities"]))
                return PXRPSSchemaFail(out, @"mcpServers[].capabilities");
            NSMutableSet *seen = [NSMutableSet set];
            for (id cap in server[@"capabilities"]) {
                if (![cap isKindOfClass:[NSString class]] || ![allowedCaps containsObject:cap]
                    || [seen containsObject:cap])
                    return PXRPSSchemaFail(out, @"mcpServers[].capabilities");
                [seen addObject:cap];
            }
        }
    }
    return YES;
}

BOOL PXRPSSchemaDocument(
    NSDictionary *root, NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    if (!PXRPSOnlyKeys(root, @[@"apiVersion", @"contractVersion",
                               @"agent", @"extensions", @"mcpServers"])) {
        return PXRPSSchemaFail(out, @"config");
    }
    id apiVersion = root[@"apiVersion"];
    if (![apiVersion isKindOfClass:[NSString class]]
        || ![apiVersion isEqualToString:PXRPortableSharedApiVersion]) {
        return PXRPSSchemaFail(out, @"apiVersion");
    }
    id contractVersion = root[@"contractVersion"];
    if (![contractVersion isKindOfClass:[NSString class]]
        || !PXRPSIsSemver(contractVersion)) {
        return PXRPSSchemaFail(out, @"contractVersion");
    }
    id agentValue = root[@"agent"];
    if (!PXRPSIsDictionary(agentValue)
        || !PXRPSOnlyKeys(agentValue, @[@"model", @"governance", @"tools",
                                        @"limits", @"requirements"])) {
        return PXRPSSchemaFail(out, @"agent");
    }
    NSDictionary *agent = agentValue;
    if (!PXRPSCheckModel(agent[@"model"], out)) {
        return NO;
    }
    id governanceValue = agent[@"governance"];
    if (!PXRPSIsDictionary(governanceValue)
        || !PXRPSOnlyKeys(governanceValue,
                          @[@"policy", @"toolScope"])) {
        return PXRPSSchemaFail(out, @"agent.governance");
    }
    NSDictionary *governance = governanceValue;
    if (governance[@"policy"] != nil
        && !PXRPSCheckPolicy(governance[@"policy"], out)) {
        return NO;
    }
    if (governance[@"toolScope"] == nil) {
        return PXRPSSchemaFail(out, @"agent.governance.toolScope");
    }
    if (!PXRPSCheckToolScope(governance[@"toolScope"], out)) {
        return NO;
    }
    if (agent[@"tools"] != nil && !PXRPSCheckTools(agent[@"tools"], out)) {
        return NO;
    }
    if (agent[@"limits"] != nil
        && !PXRPSCheckLimits(agent[@"limits"], out)) {
        return NO;
    }
    if (agent[@"requirements"] != nil
        && !PXRPSCheckRequirements(agent[@"requirements"], out)) {
        return NO;
    }
    if (root[@"extensions"] != nil
        && !PXRPSCheckExtensions(root[@"extensions"], out)) {
        return NO;
    }
    if (root[@"mcpServers"] != nil
        && !PXRPSCheckMCPServers(root[@"mcpServers"], out)) {
        return NO;
    }
    return YES;
}

static BOOL PXRPSValidBinding(id value) {
    if (!PXRPSNonEmptyString(value)) {
        return NO;
    }
    NSString *text = value;
    if ([text rangeOfString:@"://"].location != NSNotFound) {
        return NO;
    }
    unichar first = [text characterAtIndex:0];
    if (first == '/' || first == '\\' || first == '.') {
        return NO;
    }
    if ([text rangeOfString:@"\\"].location != NSNotFound) {
        return NO;
    }
    if (text.length >= 3) {
        unichar c0 = [text characterAtIndex:0];
        unichar c1 = [text characterAtIndex:1];
        unichar c2 = [text characterAtIndex:2];
        BOOL alpha = (c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z');
        if (alpha && c1 == ':' && (c2 == '/' || c2 == '\\')) {
            return NO;
        }
    }
    return YES;
}

static void PXRPSAddSemantic(
    NSMutableArray<PXRPortableSharedDiagnostic *> *out,
    NSString *code,
    NSString *path) {
    [out addObject:[PXRPortableSharedDiagnostic diagnosticWithStage:@"semantics"
                                                                code:code
                                                                path:path]];
}

void PXRPSSemanticsDocument(
    NSDictionary *root, BOOL hostAllowNoPolicy,
    NSMutableArray<PXRPortableSharedDiagnostic *> *out) {
    NSDictionary *agent = root[@"agent"];
    NSDictionary *governance = agent[@"governance"];
    id policy = governance[@"policy"];
    if (policy == nil) {
        PXRPSAddSemantic(out, @"CONFIG_POLICY_REQUIRED",
                         @"agent.governance.policy");
    } else {
        NSDictionary *policyNode = policy;
        if ([policyNode[@"mode"] isEqualToString:@"none"]
            && !hostAllowNoPolicy) {
            PXRPSAddSemantic(out, @"CONFIG_POLICY_NOT_PERMITTED",
                             @"agent.governance.policy");
        }
    }
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    id tools = agent[@"tools"];
    if (PXRPSIsArray(tools)) {
        for (NSDictionary *tool in tools) {
            NSString *name = tool[@"name"];
            if ([names containsObject:name]) {
                PXRPSAddSemantic(out, @"CONFIG_DUPLICATE_TOOL",
                                 @"agent.tools");
            }
            [names addObject:name];
        }
    }
    NSDictionary *scope = governance[@"toolScope"];
    if ([scope[@"mode"] isEqualToString:@"named"]) {
        for (NSString *name in scope[@"names"]) {
            if (![names containsObject:name]) {
                PXRPSAddSemantic(out, @"CONFIG_SCOPE_UNKNOWN_TOOL",
                                 @"agent.governance.toolScope.names");
            }
        }
    }
    if (policy != nil) {
        NSDictionary *policyNode = policy;
        if (policyNode[@"binding"] != nil
            && !PXRPSValidBinding(policyNode[@"binding"])) {
            PXRPSAddSemantic(out, @"CONFIG_BINDING_INVALID", @"binding");
        }
    }
    if (PXRPSIsArray(tools)) {
        for (NSDictionary *tool in tools) {
            if (!PXRPSValidBinding(tool[@"binding"])) {
                PXRPSAddSemantic(out, @"CONFIG_BINDING_INVALID", @"binding");
            }
        }
    }
    id extensions = root[@"extensions"];
    if (PXRPSIsArray(extensions)) {
        NSMutableSet<NSString *> *ids = [NSMutableSet set];
        for (NSDictionary *extension in extensions) {
            NSString *identifier = extension[@"id"];
            if ([ids containsObject:identifier]) {
                PXRPSAddSemantic(out, @"CONFIG_DUPLICATE_EXTENSION",
                                 @"extensions");
            }
            [ids addObject:identifier];
        }
    }
    id servers = root[@"mcpServers"];
    if (PXRPSIsArray(servers)) {
        NSMutableSet<NSString *> *ids = [NSMutableSet set];
        for (NSDictionary *server in servers) {
            NSString *identifier = server[@"id"];
            if ([ids containsObject:identifier])
                PXRPSAddSemantic(out, @"CONFIG_DUPLICATE_MCP_SERVER", @"mcpServers");
            [ids addObject:identifier];
            if (server[@"binding"] != nil && !PXRPSValidBinding(server[@"binding"]))
                PXRPSAddSemantic(out, @"CONFIG_BINDING_INVALID", @"mcpServers");
        }
    }
}
