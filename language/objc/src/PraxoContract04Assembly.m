#import "PraxoContract04Internal.h"

#include <stdlib.h>
#include <string.h>

static NSArray<PXRContract04Diagnostic *> *copyDiagnostics(const PxConfig04Diagnostics *source) {
    NSMutableArray<PXRContract04Diagnostic *> *items = [NSMutableArray array];
    if (source != NULL && source->items != NULL) {
        for (size_t i = 0; i < source->len; i++) {
            const char *stage = source->items[i].stage;
            const char *code = source->items[i].code;
            const char *path = source->items[i].path;
            [items addObject:[[PXRContract04Diagnostic alloc]
                initWithStage:stage != NULL ? [NSString stringWithUTF8String:stage] : @""
                         code:code != NULL ? [NSString stringWithUTF8String:code] : @""
                         path:path != NULL ? [NSString stringWithUTF8String:path] : @""]];
        }
    }
    return [items copy];
}

static const char **copyCapabilities(NSArray<NSString *> *capabilities, size_t *countOut) {
    size_t count = capabilities.count;
    *countOut = count;
    const char **items = calloc(count == 0 ? 1 : count, sizeof(const char *));
    if (items == NULL) {
        *countOut = 0;
        return NULL;
    }
    for (size_t i = 0; i < count; i++) {
        id value = capabilities[i];
        if ([value isKindOfClass:[NSString class]]) {
            items[i] = strdup([(NSString *)value UTF8String] ?: "");
        }
    }
    return items;
}

static void freeCapabilities(const char **items, size_t count) {
    if (items == NULL) {
        return;
    }
    for (size_t i = 0; i < count; i++) {
        free((void *)items[i]);
    }
    free((void *)items);
}

static NSArray<NSString *> *stringList(const char *const *items, size_t count) {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        if (items != NULL && items[i] != NULL) {
            [result addObject:[NSString stringWithUTF8String:items[i]] ?: @""];
        }
    }
    return [result copy];
}

@implementation PXRContract04Assembly

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _objcTools = [NSMutableDictionary dictionary];
        _scopeNames = @[];
    }
    return self;
}

- (BOOL)isReleased {
    return self.didRelease;
}

- (void)invalidateAndFreeCAssembly {
    if (self.cAssembly != NULL) {
        px_config04_assembly_free(self.cAssembly);
        self.cAssembly = NULL;
    }
    if (self.bridgeContext != NULL) {
        PXRContract04BridgeDestroy(self.bridgeContext);
        self.bridgeContext = NULL;
    }
    if (self.diagArena != NULL) {
        px_arena_free(self.diagArena);
        free(self.diagArena);
        self.diagArena = NULL;
    }
}

- (void)dealloc {
    [self invalidateAndFreeCAssembly];
}

- (PXRContract04Report *)report {
    PxConfig04Report raw;
    memset(&raw, 0, sizeof(raw));
    px_config04_assembly_report(self.cAssembly, &raw);
    NSString *revision = raw.revision != NULL ? [NSString stringWithUTF8String:raw.revision] : @"";
    return [[PXRContract04Report alloc]
        initWithRevision:revision ?: @""
               mcpServers:stringList(raw.mcp_servers, raw.mcp_server_count)
         skippedMcpServers:stringList(raw.skipped_mcp_servers, raw.skipped_mcp_server_count)
              extensions:stringList(raw.extensions, raw.extension_count)
        skippedExtensions:stringList(raw.skipped_extensions, raw.skipped_extension_count)];
}

- (BOOL)releaseWithDiagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics {
    if (self.cAssembly == NULL) {
        if (diagnostics != NULL) {
            *diagnostics = @[];
        }
        return self.didRelease;
    }
    PxConfig04Diagnostics raw = {0};
    BOOL ok = px_config04_assembly_release(self.cAssembly, &raw);
    self.didRelease = YES;
    if (diagnostics != NULL) {
        *diagnostics = copyDiagnostics(&raw);
    }
    return ok;
}

- (nullable NSString *)runSessionId:(NSString *)sessionId
                             prompt:(NSString *)prompt
                              error:(NSError **)error {
    if (self.cAssembly == NULL || self.didRelease) {
        if (error != NULL) {
            *error = PXRContract04MakeError(@"AGENT_INVALID_OPTIONS", @"assembly is not active");
        }
        return nil;
    }
    PxArena runArena;
    px_arena_init(&runArena);
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    const char *failure = px_config04_assembly_run(self.cAssembly, &runArena,
        (sessionId ?: @"assembly").UTF8String, (prompt ?: @"").UTF8String, &result);
    NSString *failureCopy = failure != NULL ? [NSString stringWithUTF8String:failure] : nil;
    NSString *output = result.output != NULL ? [NSString stringWithUTF8String:result.output] : @"";
    px_arena_free(&runArena);
    if (failureCopy != nil) {
        if (error != NULL) {
            *error = PXRContract04MakeError(failureCopy, failureCopy);
        }
        return nil;
    }
    return output ?: @"";
}

+ (NSString *)sourceFileOrigin {
    return [NSString stringWithUTF8String:__FILE__] ?: @"";
}

@end

@implementation PXRContract04Config

+ (NSString *)sourceFileOrigin {
    return [NSString stringWithUTF8String:__FILE__] ?: @"";
}

+ (BOOL)validateData:(NSData *)data
   hostAllowNoPolicy:(BOOL)hostAllowNoPolicy
         diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics {
    PxArena arena;
    px_arena_init(&arena);
    PxConfig04Diagnostics raw = {0};
    NSData *bytes = data ?: [NSData data];
    BOOL ok = px_config04_validate_n(&arena, (const char *)bytes.bytes, bytes.length,
        hostAllowNoPolicy, &raw);
    NSArray<PXRContract04Diagnostic *> *items = copyDiagnostics(&raw);
    px_arena_free(&arena);
    if (diagnostics != NULL) {
        *diagnostics = items;
    }
    return ok && raw.len == 0;
}

+ (BOOL)validateText:(NSString *)text
   hostAllowNoPolicy:(BOOL)hostAllowNoPolicy
         diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics {
    NSData *data = [(text ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    return [self validateData:data hostAllowNoPolicy:hostAllowNoPolicy diagnostics:diagnostics];
}

+ (nullable PXRContract04Assembly *)assembleData:(NSData *)data
                                            host:(PXRContract04Host *)host
                                         options:(nullable PXRContract04Options *)options
                                     diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics {
    PXRContract04Host *effectiveHost = host ?: [[PXRContract04Host alloc] init];
    PXRContract04Options *effectiveOptions = options ?: [PXRContract04Options options];
    void *bridgeContext = PXRContract04BridgeCreate(effectiveHost);
    if (bridgeContext == NULL) {
        if (diagnostics != NULL) {
            *diagnostics = @[[[PXRContract04Diagnostic alloc] initWithStage:@"binding" code:@"CONFIG_BINDING_UNRESOLVED" path:@""]];
        }
        return nil;
    }
    PxConfig04Host chost;
    PXRContract04FillCHost(effectiveHost, &chost, bridgeContext);
    size_t capCount = 0;
    const char **caps = copyCapabilities(effectiveHost.capabilities, &capCount);
    chost.capabilities = caps;
    chost.capability_count = capCount;

    PxConfig04LoadOptions loadOptions;
    px_config04_load_options_init(&loadOptions);
    loadOptions.host_allow_no_policy = effectiveOptions.hostAllowNoPolicy;
    loadOptions.max_steps_ceiling = (int)effectiveOptions.maxStepsCeiling;
    if (effectiveOptions.openTimeoutMs != 0) {
        loadOptions.open_timeout_ms = (int)effectiveOptions.openTimeoutMs;
    }
    if (effectiveOptions.cleanupTimeoutMs != 0) {
        loadOptions.cleanup_timeout_ms = (int)effectiveOptions.cleanupTimeoutMs;
    }

    PxArena *diagArena = malloc(sizeof(PxArena));
    if (diagArena == NULL) {
        freeCapabilities(caps, capCount);
        PXRContract04BridgeDestroy(bridgeContext);
        return nil;
    }
    px_arena_init(diagArena);
    PxConfig04Diagnostics raw = {0};
    NSData *bytes = data ?: [NSData data];
    PxConfig04Assembly *assembled = px_config04_assemble_n(
        (const char *)bytes.bytes, bytes.length, &chost, &loadOptions,
        diagArena, &raw);
    freeCapabilities(caps, capCount);
    NSArray<PXRContract04Diagnostic *> *items = copyDiagnostics(&raw);
    PXRContract04BridgeClearCStringStorage(bridgeContext);

    if (assembled == NULL) {
        px_arena_free(diagArena);
        free(diagArena);
        PXRContract04BridgeDestroy(bridgeContext);
        if (diagnostics != NULL) {
            *diagnostics = items;
        }
        return nil;
    }

    PXRContract04Assembly *assembly = [[PXRContract04Assembly alloc] init];
    assembly.cAssembly = assembled;
    assembly.diagArena = diagArena;
    assembly.bridgeContext = bridgeContext;
    PXRContract04BridgeState *state = PXRContract04BridgeStateForContext(bridgeContext);
    assembly.objcModel = state.modelBinding;
    assembly.objcPolicy = state.policyBinding;
    assembly.objcTools = [state.boundTools mutableCopy];

    const PxAgentOptions *optionsBound = px_config04_assembly_options(assembled);
    assembly.maxStepsBound = optionsBound != NULL ? optionsBound->max_steps : 8;
    assembly.policyRequired = optionsBound != NULL && optionsBound->require_policy;
    if (optionsBound != NULL) {
        NSArray<NSString *> *rawScope = stringList(optionsBound->allowed_tools,
            optionsBound->allowed_tools_count);
        NSMutableArray<NSString *> *cleanScope = [NSMutableArray array];
        for (NSString *name in rawScope) {
            if (name.length > 0 && [name characterAtIndex:0] == 1) {
                continue;
            }
            [cleanScope addObject:name];
        }
        assembly.scopeNames = [cleanScope copy];
    }
    if (diagnostics != NULL) {
        *diagnostics = items;
    }
    return assembly;
}

+ (nullable PXRContract04Assembly *)assembleText:(NSString *)text
                                             host:(PXRContract04Host *)host
                                          options:(nullable PXRContract04Options *)options
                                      diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics {
    NSData *data = [(text ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    return [self assembleData:data host:host options:options diagnostics:diagnostics];
}

@end
