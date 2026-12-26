#import "PraxoContract04Internal.h"

#include <stdlib.h>
#include <string.h>

static NSRecursiveLock *gRegistryLock = nil;
static NSMutableDictionary<NSNumber *, PXRContract04BridgeState *> *gBridgeStates = nil;
static NSMutableDictionary<NSNumber *, NSDictionary *> *gToolTokens = nil;
static NSUInteger gNextRegistryToken = 1;

static void ensureRegistry(void) {
    @synchronized ([PXRContract04Host class]) {
        if (gRegistryLock == nil) {
            gRegistryLock = [[NSRecursiveLock alloc] init];
            gBridgeStates = [NSMutableDictionary dictionary];
            gToolTokens = [NSMutableDictionary dictionary];
        }
    }
}

static NSUInteger nextGlobalToken(void) {
    ensureRegistry();
    [gRegistryLock lock];
    NSUInteger value = gNextRegistryToken++;
    [gRegistryLock unlock];
    return value;
}

@implementation PXRContract04BridgeState
- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _lock = [[NSRecursiveLock alloc] init];
        _cStrings = [NSMutableArray array];
        _resources = [NSMutableDictionary dictionary];
        _installedExtensions = [NSMutableDictionary dictionary];
        _closeResults = [NSMutableDictionary dictionary];
        _boundTools = [NSMutableDictionary dictionary];
        _toolTokens = [NSMutableArray array];
        _nextToken = 1;
    }
    return self;
}

- (const char *)storeCString:(NSString *)text {
    NSString *safe = text ?: @"";
    const char *bytes = safe.UTF8String ?: "";
    char *copy = strdup(bytes);
    if (copy == NULL) {
        return NULL;
    }
    [self.lock lock];
    [self.cStrings addObject:[NSValue valueWithPointer:copy]];
    [self.lock unlock];
    return copy;
}

- (NSUInteger)storeResource:(id)resource {
    [self.lock lock];
    NSUInteger token = self.nextToken++;
    self.resources[@(token)] = resource;
    [self.lock unlock];
    return token;
}

- (id)resourceForToken:(void *)token {
    NSUInteger key = (NSUInteger)(uintptr_t)token;
    [self.lock lock];
    id value = self.resources[@(key)];
    [self.lock unlock];
    return value;
}

- (NSUInteger)storeExtensionResource:(id)resource {
    [self.lock lock];
    NSUInteger token = self.nextToken++;
    self.installedExtensions[@(token)] = resource;
    [self.lock unlock];
    return token;
}

- (id)extensionResourceForToken:(void *)token {
    NSUInteger key = (NSUInteger)(uintptr_t)token;
    [self.lock lock];
    id value = self.installedExtensions[@(key)];
    [self.lock unlock];
    return value;
}

- (void)freeCStringStorage {
    [self.lock lock];
    for (NSValue *entry in self.cStrings) {
        void *pointer = [entry pointerValue];
        if (pointer != NULL) {
            free(pointer);
        }
    }
    [self.cStrings removeAllObjects];
    [self.lock unlock];
}
@end

void *PXRContract04BridgeCreate(PXRContract04Host *host) {
    ensureRegistry();
    NSUInteger key = nextGlobalToken();
    PXRContract04BridgeState *state = [[PXRContract04BridgeState alloc] init];
    state.host = host ?: [[PXRContract04Host alloc] init];
    [gRegistryLock lock];
    gBridgeStates[@(key)] = state;
    [gRegistryLock unlock];
    NSUInteger *context = malloc(sizeof(NSUInteger));
    if (context == NULL) {
        return NULL;
    }
    *context = key;
    return context;
}

PXRContract04BridgeState *PXRContract04BridgeStateForContext(void *ctx) {
    if (ctx == NULL || gBridgeStates == nil) {
        return nil;
    }
    NSUInteger key = *(NSUInteger *)ctx;
    [gRegistryLock lock];
    PXRContract04BridgeState *state = gBridgeStates[@(key)];
    [gRegistryLock unlock];
    return state;
}

void PXRContract04BridgeClearCStringStorage(void *ctx) {
    PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
    if (state != nil) {
        [state freeCStringStorage];
    }
}

void PXRContract04BridgeDestroy(void *ctx) {
    if (ctx == NULL || gBridgeStates == nil) {
        return;
    }
    NSUInteger key = *(NSUInteger *)ctx;
    [gRegistryLock lock];
    PXRContract04BridgeState *state = gBridgeStates[@(key)];
    [gBridgeStates removeObjectForKey:@(key)];
    for (NSNumber *token in state.toolTokens) {
        [gToolTokens removeObjectForKey:token];
    }
    [gRegistryLock unlock];
    if (state != nil) {
        [state freeCStringStorage];
    }
}

static id pxValueToObjC(PxValue *value) {
    if (value == NULL) {
        return nil;
    }
    PxArena tmp;
    px_arena_init(&tmp);
    char *text = px_stringify(&tmp, value);
    NSString *string = text != NULL ? [NSString stringWithUTF8String:text] : nil;
    px_arena_free(&tmp);
    id object = nil;
    if (string != nil) {
        PXRParseJSONText(string, &object, NULL);
    }
    return object;
}

static PxValue *pxValueFromObjC(PxArena *arena, id value) {
    NSString *text = PXRContract04DeepJSONString(value ?: [NSNull null]);
    const char *utf8 = text.UTF8String;
    if (utf8 == NULL) {
        return NULL;
    }
    return px_parse(arena, utf8);
}

static PXRContract04ExtensionPlan *planFromC(const PxConfig04ExtensionPlan *plan) {
    NSString *identifier = plan != NULL && plan->id != NULL
        ? [NSString stringWithUTF8String:plan->id] : @"";
    NSString *version = plan != NULL && plan->version != NULL
        ? [NSString stringWithUTF8String:plan->version] : @"";
    NSString *digest = plan != NULL && plan->digest != NULL
        ? [NSString stringWithUTF8String:plan->digest] : @"";
    return [[PXRContract04ExtensionPlan alloc] initWithIdentifier:identifier
                                                           version:version
                                                            digest:digest];
}

static PxValue *bridgeModelGenerate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        PXRContract04ModelBinding *binding = state.modelBinding;
        if (binding == nil || binding.generate == nil) {
            return NULL;
        }
        @try {
            id m = pxValueToObjC(messages) ?: @[];
            id t = pxValueToObjC(tools) ?: @[];
            NSDictionary *response = binding.generate(
                [m isKindOfClass:[NSArray class]] ? m : @[],
                [t isKindOfClass:[NSArray class]] ? t : @[]);
            if (![response isKindOfClass:[NSDictionary class]]) {
                return NULL;
            }
            return pxValueFromObjC(arena, response);
        } @catch (NSException *exception) {
            (void)exception;
            return NULL;
        }
    }
}

static bool bridgeModelBind(const char *adapter, const char *modelName,
        const PxConfig04ModelHints *hints, PxConfig04Model *out, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.bindModel == nil) {
            return false;
        }
        NSMutableDictionary *hintDict = [NSMutableDictionary dictionary];
        if (hints != NULL) {
            if (hints->base_url != NULL) {
                hintDict[@"baseUrl"] = [NSString stringWithUTF8String:hints->base_url];
            }
            if (hints->credential_env != NULL) {
                hintDict[@"credentialEnv"] = [NSString stringWithUTF8String:hints->credential_env];
            }
            hintDict[@"timeoutMs"] = @(hints->timeout_ms);
        }
        PXRContract04ModelBinding *binding = nil;
        @try {
            binding = state.host.bindModel(
                adapter != NULL ? [NSString stringWithUTF8String:adapter] : @"",
                modelName != NULL ? [NSString stringWithUTF8String:modelName] : @"",
                hintDict);
        } @catch (NSException *exception) {
            (void)exception;
            return false;
        }
        if (binding == nil || binding.generate == nil) {
            return false;
        }
        state.modelBinding = binding;
        out->generate = bridgeModelGenerate;
        out->ctx = ctx;
        return true;
    }
}

static PxValue *bridgeToolInvoke(PxArena *arena, PxValue *arguments, void *ctx) {
    @autoreleasepool {
        NSUInteger token = (NSUInteger)(uintptr_t)ctx;
        [gRegistryLock lock];
        NSDictionary *entry = gToolTokens[@(token)];
        [gRegistryLock unlock];
        PXRContract04ToolBinding *binding = entry[@"binding"];
        if (binding == nil || binding.invoke == nil) {
            return NULL;
        }
        @try {
            id args = pxValueToObjC(arguments);
            id result = binding.invoke([args isKindOfClass:[NSDictionary class]] ? args : @{});
            if (result == nil) {
                return NULL;
            }
            return pxValueFromObjC(arena, result);
        } @catch (NSException *exception) {
            (void)exception;
            return NULL;
        }
    }
}

static bool bridgeToolBind(const char *name, const char *bindingId,
        PxConfig04Tool *out, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.bindTool == nil) {
            return false;
        }
        NSString *toolName = name != NULL ? [NSString stringWithUTF8String:name] : @"";
        NSString *bindId = bindingId != NULL ? [NSString stringWithUTF8String:bindingId] : @"";
        PXRContract04ToolBinding *binding = nil;
        @try {
            binding = state.host.bindTool(toolName, bindId);
        } @catch (NSException *exception) {
            (void)exception;
            return false;
        }
        if (binding == nil || binding.invoke == nil ||
                (binding.name.length > 0 && ![binding.name isEqualToString:toolName])) {
            return false;
        }
        state.boundTools[toolName] = binding;
        NSUInteger token = nextGlobalToken();
        [gRegistryLock lock];
        gToolTokens[@(token)] = @{@"binding": binding};
        [gRegistryLock unlock];
        [state.lock lock];
        [state.toolTokens addObject:@(token)];
        [state.lock unlock];
        out->name = [state storeCString:binding.name.length > 0 ? binding.name : toolName];
        out->invoke = bridgeToolInvoke;
        out->ctx = (void *)(uintptr_t)token;
        return true;
    }
}

static const char *bridgePolicyAuthorize(const char *kind, const char *sessionId,
        const char *toolName, PxValue *arguments, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        PXRContract04PolicyBinding *binding = state.policyBinding;
        if (binding == nil || binding.authorize == nil) {
            return "AGENT_INVALID_OPTIONS";
        }
        @try {
            NSString *kindString = kind != NULL ? [NSString stringWithUTF8String:kind] : @"";
            NSString *sessionString = sessionId != NULL ? [NSString stringWithUTF8String:sessionId] : @"";
            NSString *toolString = toolName != NULL ? [NSString stringWithUTF8String:toolName] : nil;
            id args = pxValueToObjC(arguments);
            NSString *code = binding.authorize(
                kindString, sessionString, toolString,
                [args isKindOfClass:[NSDictionary class]] ? args : @{});
            if (code.length == 0) {
                return NULL;
            }
            return [state storeCString:code];
        } @catch (NSException *exception) {
            (void)exception;
            return "POLICY_ERROR";
        }
    }
}

static bool bridgePolicyBind(const char *bindingId, PxConfig04Policy *out, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.bindPolicy == nil) {
            return false;
        }
        PXRContract04PolicyBinding *binding = nil;
        @try {
            binding = state.host.bindPolicy(
                bindingId != NULL ? [NSString stringWithUTF8String:bindingId] : @"");
        } @catch (NSException *exception) {
            (void)exception;
            return false;
        }
        if (binding == nil || binding.authorize == nil) {
            return false;
        }
        state.policyBinding = binding;
        out->authorize = bridgePolicyAuthorize;
        out->ctx = ctx;
        return true;
    }
}

static PxConfig04McpLookup bridgeMcpServer(const char *identifier,
        const char *bindingId, PxConfig04MCPBinding *out, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.mcpServer == nil) {
            return PX_CONFIG04_MCP_ABSENT;
        }
        PXRContract04MCPBinding *binding = nil;
        @try {
            binding = state.host.mcpServer(
                identifier != NULL ? [NSString stringWithUTF8String:identifier] : @"",
                bindingId != NULL ? [NSString stringWithUTF8String:bindingId] : @"");
        } @catch (NSException *exception) {
            (void)exception;
            return PX_CONFIG04_MCP_ERROR;
        }
        if (binding == nil) {
            return PX_CONFIG04_MCP_ABSENT;
        }
        size_t count = binding.capabilities.count;
        const char **caps = calloc(count == 0 ? 1 : count, sizeof(const char *));
        if (caps == NULL) {
            return PX_CONFIG04_MCP_ERROR;
        }
        [state.lock lock];
        [state.cStrings addObject:[NSValue valueWithPointer:caps]];
        [state.lock unlock];
        for (size_t i = 0; i < count; i++) {
            NSString *cap = binding.capabilities[i];
            const char *dup = strdup(cap.UTF8String ?: "");
            if (dup != NULL) {
                caps[i] = dup;
                [state.lock lock];
                [state.cStrings addObject:[NSValue valueWithPointer:dup]];
                [state.lock unlock];
            }
        }
        out->id = [state storeCString:binding.identifier];
        out->binding = [state storeCString:binding.binding];
        out->capabilities = caps;
        out->capability_count = count;
        out->owned = binding.owned;
        return PX_CONFIG04_MCP_FOUND;
    }
}

static void *bridgeOpenTransport(const char *identifier, const char *bindingId, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.openTransport == nil) {
            return NULL;
        }
        @try {
            id resource = state.host.openTransport(
                identifier != NULL ? [NSString stringWithUTF8String:identifier] : @"",
                bindingId != NULL ? [NSString stringWithUTF8String:bindingId] : @"");
            if (resource == nil) {
                return NULL;
            }
            NSUInteger token = [state storeResource:resource];
            return (void *)(uintptr_t)token;
        } @catch (NSException *exception) {
            (void)exception;
            return NULL;
        }
    }
}

static bool bridgeCloseTransport(void *transport, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil) {
            return true;
        }
        NSUInteger token = (NSUInteger)(uintptr_t)transport;
        [state.lock lock];
        NSNumber *cached = state.closeResults[@(token)];
        [state.lock unlock];
        if (cached != nil) {
            return cached.boolValue;
        }
        id resource = [state resourceForToken:transport];
        BOOL ok = YES;
        @try {
            if (state.host.closeTransport != nil) {
                ok = resource != nil ? state.host.closeTransport(resource) : YES;
            } else if ([resource respondsToSelector:@selector(close)]) {
                [(id)resource close];
                ok = YES;
            }
        } @catch (NSException *exception) {
            (void)exception;
            ok = NO;
        }
        [state.lock lock];
        state.closeResults[@(token)] = @(ok);
        [state.lock unlock];
        return ok;
    }
}

static bool bridgeExtSupported(const char *identifier, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionSupported == nil) {
            return false;
        }
        @try {
            return state.host.extensionSupported(identifier != NULL ? [NSString stringWithUTF8String:identifier] : @"");
        } @catch (NSException *exception) {
            return false;
        }
    }
}

static bool bridgeExtPlan(const char *identifier, const PxValue *config,
        PxConfig04ExtensionPlan *out, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionPlan == nil) {
            return false;
        }
        PXRContract04ExtensionPlan *plan = nil;
        @try {
            id cfg = pxValueToObjC((PxValue *)config);
            plan = state.host.extensionPlan(
                identifier != NULL ? [NSString stringWithUTF8String:identifier] : @"",
                [cfg isKindOfClass:[NSDictionary class]] ? cfg : @{});
        } @catch (NSException *exception) {
            return false;
        }
        if (plan == nil) {
            return false;
        }
        out->id = [state storeCString:plan.identifier];
        out->version = [state storeCString:plan.version.length > 0 ? plan.version : @"1.0.0"];
        out->digest = [state storeCString:plan.digest.length > 0 ? plan.digest : @"sha256:fixture"];
        return true;
    }
}

static bool bridgeExtVerify(const PxConfig04ExtensionPlan *plan, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionVerify == nil) {
            return false;
        }
        @try {
            return state.host.extensionVerify(planFromC(plan));
        } @catch (NSException *exception) {
            return false;
        }
    }
}

static void *bridgeExtInstall(const PxConfig04ExtensionPlan *plan, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionInstall == nil) {
            return NULL;
        }
        @try {
            id installed = state.host.extensionInstall(planFromC(plan));
            if (installed == nil) {
                return NULL;
            }
            NSUInteger token = [state storeExtensionResource:installed];
            return (void *)(uintptr_t)token;
        } @catch (NSException *exception) {
            return NULL;
        }
    }
}

static bool bridgeExtActivate(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionActivate == nil) {
            return false;
        }
        id object = [state extensionResourceForToken:installed];
        if (object == nil) {
            return false;
        }
        @try {
            return state.host.extensionActivate(planFromC(plan), object);
        } @catch (NSException *exception) {
            return false;
        }
    }
}

static bool bridgeExtCleanup(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx) {
    @autoreleasepool {
        PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(ctx);
        if (state == nil || state.host.extensionCleanup == nil) {
            return true;
        }
        id object = [state extensionResourceForToken:installed];
        @try {
            return state.host.extensionCleanup(planFromC(plan), object);
        } @catch (NSException *exception) {
            return false;
        }
    }
}

void PXRContract04FillCHost(PXRContract04Host *host, PxConfig04Host *out, void *ctx) {
    memset(out, 0, sizeof(*out));
    out->ctx = ctx;
    out->model = bridgeModelBind;
    out->tool = bridgeToolBind;
    out->policy = bridgePolicyBind;
    out->mcp_server = bridgeMcpServer;
    out->open_transport = host.openTransport != nil ? bridgeOpenTransport : NULL;
    out->close_transport = bridgeCloseTransport;
    out->extension_supported = host.extensionSupported != nil ? bridgeExtSupported : NULL;
    out->extension_plan = host.extensionPlan != nil ? bridgeExtPlan : NULL;
    out->extension_verify = host.extensionVerify != nil ? bridgeExtVerify : NULL;
    out->extension_install = host.extensionInstall != nil ? bridgeExtInstall : NULL;
    out->extension_activate = host.extensionActivate != nil ? bridgeExtActivate : NULL;
    out->extension_cleanup = host.extensionCleanup != nil ? bridgeExtCleanup : NULL;
}
