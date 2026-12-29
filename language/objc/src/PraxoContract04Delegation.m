#import "PraxoContract04Internal.h"

#include <stdlib.h>
#include <string.h>

@interface PXRContract04DelegationPolicyContext : NSObject
@property (nonatomic, copy) id _Nullable (^policy)(NSDictionary<NSString *, id> *action);
@end

@implementation PXRContract04DelegationPolicyContext
@end

static id pxValueToObjCDeleg(PxValue *value) {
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

static PxValue *pxValueFromObjCDeleg(PxArena *arena, id value) {
    NSString *text = PXRContract04DeepJSONString(value ?: [NSNull null]);
    const char *utf8 = text.UTF8String;
    if (utf8 == NULL) {
        return NULL;
    }
    return px_parse(arena, utf8);
}

static NSArray<NSString *> *stringArrayValue(id value) {
    if (![value isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id item in (NSArray *)value) {
        if ([item isKindOfClass:[NSString class]]) {
            [out addObject:item];
        }
    }
    return [out copy];
}

static NSDictionary<NSString *, id> *normalizedResponse(id raw) {
    if (![raw isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *dict = (NSDictionary *)raw;
    id message = dict[@"message"];
    if ([message isKindOfClass:[NSDictionary class]]) {
        return message;
    }
    return dict;
}

static BOOL PXRDelegationDecisionBool(id value, BOOL *allowed) {
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    const char *type = [(NSNumber *)value objCType];
    if (type == NULL) return NO;
    if (strcmp(type, "c") != 0 && strcmp(type, "B") != 0) {
        return NO;
    }
    if (allowed != NULL) *allowed = [(NSNumber *)value boolValue];
    return YES;
}

static NSString *policyOutcomeForBlock(id _Nullable (^policy)(NSDictionary<NSString *, id> *),
                                       NSString *kind, NSString *tool, PxValue *arguments) {
    if (policy == nil) {
        return @"";
    }
    NSDictionary *argumentsObject = [pxValueToObjCDeleg(arguments) isKindOfClass:[NSDictionary class]]
        ? pxValueToObjCDeleg(arguments) : @{};
    NSMutableDictionary *action = [NSMutableDictionary dictionary];
    action[@"kind"] = kind ?: @"";
    if (tool != nil) {
        action[@"toolName"] = tool;
    }
    action[@"arguments"] = argumentsObject;
    id result = nil;
    @try {
        result = policy([action copy]);
    } @catch (NSException *exception) {
        return @"policy-error";
    }
    if (result == nil || result == [NSNull null]) {
        return @"policy-error";
    }
    if ([result isKindOfClass:[NSString class]]) {
        NSString *code = (NSString *)result;
        if (code.length == 0) {
            return @"policy-error";
        }
        if ([code isEqualToString:@"AGENT_POLICY_DENIED"] || [code isEqualToString:@"policy-denied"]) {
            return @"AGENT_POLICY_DENIED";
        }
        return @"policy-error";
    }
    if ([result isKindOfClass:[NSNumber class]]) {
        BOOL allowed = NO;
        if (!PXRDelegationDecisionBool(result, &allowed)) {
            return @"policy-error";
        }
        return allowed ? @"" : @"AGENT_POLICY_DENIED";
    }
    if ([result isKindOfClass:[NSDictionary class]]) {
        NSDictionary *decision = (NSDictionary *)result;
        BOOL allowed = NO;
        if (!PXRDelegationDecisionBool(decision[@"allowed"], &allowed)) {
            return @"policy-error";
        }
        id reason = decision[@"reason"];
        if (reason != nil && ![reason isKindOfClass:[NSString class]]) {
            return @"policy-error";
        }
        return allowed ? @"" : @"AGENT_POLICY_DENIED";
    }
    return @"policy-error";
}

static const char *staticPolicyCode(NSString *outcome) {
    if (outcome.length == 0) {
        return NULL;
    }
    if ([outcome isEqualToString:@"AGENT_POLICY_DENIED"] || [outcome isEqualToString:@"policy-denied"]) {
        return "policy-denied";
    }
    return "policy-error";
}

static PxValue *bridgeDelegModel(PxArena *arena, PxValue *messages, PxValue *tools, void *ctx) {
    @autoreleasepool {
        PXRContract04DelegationManager *manager = (__bridge PXRContract04DelegationManager *)ctx;
        PXRModelGenerate model = manager.model;
        if (model == nil) {
            return NULL;
        }
        id convertedMessages = pxValueToObjCDeleg(messages) ?: @[];
        id convertedTools = pxValueToObjCDeleg(tools) ?: @[];
        NSDictionary *request = PXRRequestCreate(
            [convertedMessages isKindOfClass:[NSArray class]] ? convertedMessages : @[],
            [convertedTools isKindOfClass:[NSArray class]] ? convertedTools : @[]);
        NSDictionary *response = nil;
        NSError *error = nil;
        @try {
            if (!model(request, &response, &error)) {
                return NULL;
            }
        } @catch (NSException *exception) {
            return NULL;
        }
        NSDictionary *normalized = normalizedResponse(response);
        if (normalized == nil) {
            return NULL;
        }
        return pxValueFromObjCDeleg(arena, normalized);
    }
}

static PxValue *bridgeDelegInvoke(PxArena *arena, const char *name, PxValue *arguments, void *ctx) {
    @autoreleasepool {
        PXRContract04DelegationManager *manager = (__bridge PXRContract04DelegationManager *)ctx;
        if (manager == nil || name == NULL) {
            return NULL;
        }
        NSString *toolName = [NSString stringWithUTF8String:name];
        [manager.lock lock];
        NSDictionary *tool = manager.registeredTools[toolName];
        [manager.lock unlock];
        if (![tool isKindOfClass:[NSDictionary class]]) {
            return NULL;
        }
        id invoke = tool[@"invoke"];
        if (invoke == nil) {
            return pxValueFromObjCDeleg(arena, arguments != NULL ? pxValueToObjCDeleg(arguments) : @{});
        }
        id converted = pxValueToObjCDeleg(arguments) ?: @{};
        id result = nil;
        NSError *error = nil;
        @try {
            result = ((PXRToolInvoke)invoke)([converted isKindOfClass:[NSDictionary class]] ? converted : @{}, &error);
        } @catch (NSException *exception) {
            return NULL;
        }
        if (result == nil) {
            return NULL;
        }
        [manager.lock lock];
        manager.invokedEffectCount += 1;
        [manager.lock unlock];
        return pxValueFromObjCDeleg(arena, result);
    }
}

static const char *bridgeDelegRootPolicy(const char *kind, const char *tool_name,
                                         PxValue *arguments, void *ctx) {
    @autoreleasepool {
        PXRContract04DelegationManager *manager = (__bridge PXRContract04DelegationManager *)ctx;
        if (manager == nil) {
            return "parent-denied";
        }
        NSString *kindString = kind != NULL ? [NSString stringWithUTF8String:kind] : @"";
        NSString *toolString = tool_name != NULL ? [NSString stringWithUTF8String:tool_name] : nil;
        if ([kindString isEqualToString:@"tool.invoke"] && toolString != nil) {
            [manager.lock lock];
            BOOL denied = [manager.rootDeniedTools indexOfObject:toolString] != NSNotFound;
            [manager.lock unlock];
            if (denied) {
                return "policy-denied";
            }
        }
        [manager.lock lock];
        id _Nullable (^policy)(NSDictionary<NSString *, id> *) = [manager.policy copy];
        [manager.lock unlock];
        NSString *outcome = policyOutcomeForBlock(policy, kindString, toolString, arguments);
        return staticPolicyCode(outcome);
    }
}

static const char *bridgeDelegAdditionalPolicy(const char *kind, const char *tool_name,
                                               PxValue *arguments, void *ctx) {
    @autoreleasepool {
        PXRContract04DelegationPolicyContext *context =
            (__bridge PXRContract04DelegationPolicyContext *)ctx;
        if (context == nil) {
            return NULL;
        }
        NSString *kindString = kind != NULL ? [NSString stringWithUTF8String:kind] : @"";
        NSString *toolString = tool_name != NULL ? [NSString stringWithUTF8String:tool_name] : nil;
        return staticPolicyCode(policyOutcomeForBlock(context.policy, kindString, toolString, arguments));
    }
}

static void bridgeDelegBeforeClaim(void *ctx) {
    @autoreleasepool {
        PXRContract04DelegationManager *manager = (__bridge PXRContract04DelegationManager *)ctx;
        if (manager == nil) {
            return;
        }
        for (;;) {
            [manager.lock lock];
            BOOL hold = manager.holdWorkers;
            [manager.lock unlock];
            if (!hold) {
                return;
            }
            [NSThread sleepForTimeInterval:0.001];
        }
    }
}

static void pxSyncCancelledNodes(PXRContract04DelegationManager *manager) {
    for (PXRContract04DelegationNode *node in manager.nodes.allValues) {
        if (node.cNode != NULL) {
            node.cancelled = px_deleg04_node_is_cancelled(node.cNode) ? YES : NO;
            if (node.cancelled) {
                [manager.unfinishedTaskIds removeObject:node.identifier ?: @""];
            }
        }
    }
}

static NSError *delegationError(NSString *outcome, NSString *message) {
    NSString *code = outcome.length > 0 ? outcome : @"AGENT_INVALID_OPTIONS";
    if ([code isEqualToString:@"cancelled"] || [code isEqualToString:@"canceled"] ||
        [code isEqualToString:@"AGENT_CANCELLED"]) {
        code = @"AGENT_CANCELLED";
    } else if ([code isEqualToString:@"reset-denied"] || [code isEqualToString:@"input-denied"] ||
               [code isEqualToString:@"parent-denied"] || [code isEqualToString:@"scope-denied"] ||
               [code isEqualToString:@"budget-denied"] || [code isEqualToString:@"depth-denied"] ||
               [code isEqualToString:@"queue-full"] || [code isEqualToString:@"parent-denied"]) {
        code = @"AGENT_INVALID_OPTIONS";
    }
    return PXRContract04MakeError(code, message.length > 0 ? message : outcome ?: @"delegation denied");
}

@implementation PXRContract04DelegationNode
@end

@implementation PXRContract04DelegationCall

- (NSString *)dispatchCall {
    if (self.cCall == NULL) {
        return @"reservation-denied";
    }
    const char *outcome = px_deleg04_call_dispatch(self.cCall);
    if (outcome == NULL) {
        self.finished = YES;
        return @"dispatched";
    }
    return [NSString stringWithUTF8String:outcome];
}

- (NSString *)releaseReservation {
    if (self.cCall == NULL) {
        return @"reservation-denied";
    }
    const char *outcome = px_deleg04_call_release(self.cCall);
    if (outcome == NULL) {
        self.finished = YES;
        return @"released";
    }
    return [NSString stringWithUTF8String:outcome];
}

@end

@implementation PXRContract04DelegationManager

- (instancetype)initWithRoot:(NSDictionary<NSString *, id> *)root
                      workers:(NSInteger)workers
                     capacity:(NSInteger)capacity
                        error:(NSError **)error {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _lock = [[NSRecursiveLock alloc] init];
    _nodes = [NSMutableDictionary dictionary];
    _limitsDict = [NSMutableDictionary dictionary];
    _consumedDict = [NSMutableDictionary dictionary];
    _reservations = [NSMutableDictionary dictionary];
    _reservationCalls = [NSMutableDictionary dictionary];
    _usedReservationKeys = [NSMutableSet set];
    _registeredTools = [NSMutableDictionary dictionary];
    _rootDeniedTools = @[];
    _taskQueue = [NSMutableArray array];
    _allTasks = [NSMutableArray array];
    _allTaskNodes = [NSMutableArray array];
    _unfinishedTaskIds = [NSMutableSet set];
    _policyContexts = [NSMutableArray array];
    _workerThreads = [NSMutableArray array];
    _workerThreads = [NSMutableArray array];
    _workersCount = workers > 0 ? workers : 1;
    _queueCapacity = capacity > 0 ? capacity : 64;
    _rootConfig = [root copy];
    _rootTools = stringArrayValue(root[@"tools"]);
    _rootDelegable = stringArrayValue(root[@"delegable"]);
    _rootDeniedTools = stringArrayValue(root[@"deniedTools"]);
    NSString *rootText = PXRJSONText(root ?: @{}, NULL) ?: @"";
    PxArena arena;
    px_arena_init(&arena);
    PxDeleg04RootConfig config;
    px_deleg04_root_config_init(&config);
    const char *parseError = NULL;
    BOOL parsed = px_deleg04_root_config_parse_json(&arena, rootText.UTF8String, &config, &parseError);
    if (!parsed) {
        px_arena_free(&arena);
        if (error != NULL) {
            *error = delegationError(parseError != NULL ? [NSString stringWithUTF8String:parseError] : @"input-denied",
                                     @"invalid delegation root configuration");
        }
        return nil;
    }
    _maxDepthValue = config.limits.max_depth;
    _limitsDict[@"childRuns"] = @(config.limits.child_runs);
    _limitsDict[@"modelCalls"] = @(config.limits.model_calls);
    _limitsDict[@"toolCalls"] = @(config.limits.tool_calls);
    _consumedDict[@"childRuns"] = @0;
    _consumedDict[@"modelCalls"] = @0;
    _consumedDict[@"toolCalls"] = @0;
    config.generate = bridgeDelegModel;
    config.model_ctx = (__bridge void *)self;
    config.invoke = bridgeDelegInvoke;
    config.tool_ctx = (__bridge void *)self;
    config.policy = bridgeDelegRootPolicy;
    config.policy_ctx = (__bridge void *)self;
    PxDeleg04Manager *manager = NULL;
    BOOL created = px_deleg04_manager_create(&manager, &config,
                                             (int)self.workersCount, (int)self.queueCapacity,
                                             bridgeDelegBeforeClaim, (__bridge void *)self);
    px_arena_free(&arena);
    if (!created || manager == NULL) {
        if (error != NULL) {
            *error = delegationError(@"AGENT_INVALID_OPTIONS", @"cannot create delegation manager");
        }
        return nil;
    }
    _cManager = manager;
    _cRoot = px_deleg04_manager_root(manager);
    PXRContract04DelegationNode *rootNode = [[PXRContract04DelegationNode alloc] init];
    rootNode.identifier = @"root";
    rootNode.depth = 0;
    rootNode.tools = self.rootTools;
    rootNode.delegable = self.rootDelegable;
    rootNode.parentIdentifier = nil;
    rootNode.cancelled = NO;
    rootNode.deniedTools = self.rootDeniedTools;
    rootNode.policyError = [root[@"policyError"] isKindOfClass:[NSNumber class]] &&
        [root[@"policyError"] boolValue];
    rootNode.managerRef = self;
    rootNode.cNode = self.cRoot;
    self.nodes[@"root"] = rootNode;
    _nextTaskId = 1;
    return self;
}

- (instancetype)initWithRoot:(NSDictionary<NSString *, id> *)root error:(NSError **)error {
    return [self initWithRoot:root workers:1 capacity:64 error:error];
}

- (void)dealloc {
    if (_cManager != NULL) {
        self.holdWorkers = NO;
        px_deleg04_manager_close(_cManager, 0);
        px_deleg04_manager_free(_cManager);
        _cManager = NULL;
        _cRoot = NULL;
    }
}

- (PXRContract04DelegationNode *)rootNode {
    return self.nodes[@"root"];
}

- (NSInteger)maxDepth {
    return self.maxDepthValue;
}

- (NSDictionary<NSString *, NSNumber *> *)limits {
    return [self.limitsDict copy];
}

- (NSDictionary<NSString *, NSNumber *> *)consumed {
    long long child = 0, model = 0, tool = 0, effects = 0;
    if (self.cRoot != NULL && px_deleg04_node_usage(self.cRoot, &child, &model, &tool, &effects)) {
        return @{@"childRuns": @(child), @"modelCalls": @(model), @"toolCalls": @(tool)};
    }
    return [self.consumedDict copy];
}

- (NSInteger)effects {
    long long child = 0, model = 0, tool = 0, effects = 0;
    if (self.cRoot != NULL && px_deleg04_node_usage(self.cRoot, &child, &model, &tool, &effects)) {
        return (NSInteger)effects;
    }
    return self.effectCount;
}

- (NSInteger)invokedEffects {
    [self.lock lock];
    NSInteger value = self.invokedEffectCount;
    [self.lock unlock];
    return value;
}

- (void)setTool:(nullable NSDictionary<NSString *, id> *)tool forName:(NSString *)name {
    if (name.length == 0) {
        return;
    }
    [self.lock lock];
    if (tool == nil) {
        [self.registeredTools removeObjectForKey:name];
    } else {
        self.registeredTools[name] = [tool copy];
    }
    [self.lock unlock];
}

- (void)setRootDeniedTools:(NSArray<NSString *> *)deniedTools {
    [self.lock lock];
    self.rootDeniedTools = [deniedTools copy] ?: @[];
    self.rootNode.deniedTools = self.rootDeniedTools;
    [self.lock unlock];
}

- (PXRContract04DelegationNode *)nodeForIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }
    [self.lock lock];
    PXRContract04DelegationNode *node = self.nodes[identifier];
    [self.lock unlock];
    return node;
}

- (PXRContract04DelegationNode *)createNodeWithId:(NSString *)identifier
                                           parent:(PXRContract04DelegationNode *)parent
                                            tools:(NSArray<NSString *> *)tools
                                      deniedTools:(NSArray<NSString *> *)deniedTools
                                         policyCtx:(PXRContract04DelegationPolicyContext *)context
                                           cNode:(PxDeleg04Node *)cNode {
    PXRContract04DelegationNode *node = [[PXRContract04DelegationNode alloc] init];
    node.identifier = identifier;
    node.depth = px_deleg04_node_depth(cNode);
    node.tools = [tools copy] ?: @[];
    node.delegable = [tools copy] ?: @[];
    node.parentIdentifier = parent.identifier;
    node.cancelled = px_deleg04_node_is_cancelled(cNode) ? YES : NO;
    node.deniedTools = [deniedTools copy] ?: @[];
    node.managerRef = self;
    node.cNode = cNode;
    [self.lock lock];
    self.nodes[identifier] = node;
    [self.allTaskNodes addObject:node];
    [self.unfinishedTaskIds addObject:identifier];
    [self.lock unlock];
    return node;
}

- (PxDeleg04Node *)cNodeFor:(PXRContract04DelegationNode *)node {
    if (node == nil || node.managerRef != self || node.cNode == NULL) {
        return NULL;
    }
    return node.cNode;
}

- (PXRContract04DelegationNode *)launchInternalParent:(PXRContract04DelegationNode *)parent
                                                  id:(nullable NSString *)identifier
                                              prompt:(NSString *)prompt
                                               tools:(nullable NSArray<NSString *> *)tools
                                         deniedTools:(nullable NSArray<NSString *> *)deniedTools
                                              policy:(nullable id _Nullable (^)(NSDictionary<NSString *, id> *action))policy
                                               error:(NSError **)error {
    if (self.cManager == NULL) {
        if (error != NULL) {
            *error = delegationError(@"AGENT_INVALID_OPTIONS", @"manager is closed");
        }
        return nil;
    }
    PxDeleg04Node *parentC = [self cNodeFor:parent];
    NSArray<NSString *> *toolList = [tools copy] ?: @[];
    NSArray<NSString *> *deniedList = [deniedTools copy] ?: @[];
    const char **toolCStrings = calloc(toolList.count == 0 ? 1 : toolList.count, sizeof(const char *));
    const char **deniedCStrings = calloc(deniedList.count == 0 ? 1 : deniedList.count, sizeof(const char *));
    for (NSUInteger i = 0; i < toolList.count; i++) {
        toolCStrings[i] = toolList[i].UTF8String;
    }
    for (NSUInteger i = 0; i < deniedList.count; i++) {
        deniedCStrings[i] = deniedList[i].UTF8String;
    }
    PXRContract04DelegationPolicyContext *context = nil;
    if (policy != nil) {
        context = [[PXRContract04DelegationPolicyContext alloc] init];
        context.policy = [policy copy];
        [self.lock lock];
        [self.policyContexts addObject:context];
        [self.lock unlock];
    }
    const char *outError = NULL;
    NSString *nodeId = identifier.length > 0 ? identifier :
        [NSString stringWithFormat:@"child-%lu", (unsigned long)self.nextTaskId++];
    PxDeleg04Node *cNode = px_deleg04_manager_launch(
        self.cManager, parentC, nodeId.UTF8String, prompt.UTF8String ?: "",
        toolCStrings, toolList.count, deniedCStrings, deniedList.count,
        context != nil ? bridgeDelegAdditionalPolicy : NULL,
        context != nil ? (__bridge void *)context : NULL,
        &outError);
    free(toolCStrings);
    free(deniedCStrings);
    if (cNode == NULL) {
        if (error != NULL) {
            *error = delegationError(outError != NULL ? [NSString stringWithUTF8String:outError] : @"parent-denied",
                                     @"delegation launch denied");
        }
        return nil;
    }
    return [self createNodeWithId:nodeId parent:parent tools:toolList deniedTools:deniedList
                        policyCtx:context cNode:cNode];
}

- (nullable PXRContract04DelegationNode *)launchTaskWithParent:(PXRContract04DelegationNode *)parent
                                                            id:(nullable NSString *)identifier
                                                        prompt:(NSString *)prompt
                                                         tools:(nullable NSArray<NSString *> *)tools
                                                   deniedTools:(nullable NSArray<NSString *> *)deniedTools
                                                        policy:(nullable id _Nullable (^)(NSDictionary<NSString *, id> *action))policy
                                                         error:(NSError **)error {
    return [self launchInternalParent:parent id:identifier prompt:prompt ?: @""
                                 tools:tools deniedTools:deniedTools policy:policy error:error];
}

- (nullable PXRContract04DelegationNode *)launchTaskFromPayload:(NSDictionary<NSString *, id> *)payload
                                                          parent:(PXRContract04DelegationNode *)parent
                                                           error:(NSError **)error {
    static NSArray<NSString *> *resetKeys = nil;
    if (resetKeys == nil) {
        resetKeys = @[@"depth", @"maxDepth", @"limits", @"ledger", @"allowNoPolicy",
                      @"parent", @"policy", @"registry"];
    }
    for (NSString *key in resetKeys) {
        if (payload[key] != nil) {
            if (error != NULL) {
                *error = delegationError(@"reset-denied", @"child cannot reset delegation controls");
            }
            return nil;
        }
    }
    if (![payload[@"prompt"] isKindOfClass:[NSString class]] ||
        ![payload[@"tools"] isKindOfClass:[NSArray class]]) {
        if (error != NULL) {
            *error = delegationError(@"input-denied", @"invalid launch payload");
        }
        return nil;
    }
    NSArray<NSString *> *tools = stringArrayValue(payload[@"tools"]);
    if (tools.count != ((NSArray *)payload[@"tools"]).count) {
        if (error != NULL) {
            *error = delegationError(@"input-denied", @"invalid launch tools");
        }
        return nil;
    }
    return [self launchInternalParent:parent id:nil prompt:payload[@"prompt"]
                                 tools:tools deniedTools:@[] policy:nil error:error];
}

- (NSString *)authorizeNodeId:(NSString *)identifier
                          unit:(NSString *)unit
                          tool:(nullable NSString *)tool
                     arguments:(nullable NSDictionary<NSString *, id> *)arguments {
    PXRContract04DelegationNode *node = [self nodeForIdentifier:identifier];
    if (node == nil || node.cNode == NULL) {
        return @"parent-denied";
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *args = pxValueFromObjCDeleg(&arena, arguments ?: @{});
    const char *outcome = px_deleg04_node_authorize(node.cNode, unit.UTF8String,
        tool != nil ? tool.UTF8String : NULL, args);
    px_arena_free(&arena);
    return outcome == NULL ? @"allowed" : [NSString stringWithUTF8String:outcome];
}

- (nullable PXRContract04DelegationCall *)reserveInternalNodeId:(NSString *)identifier
                                                            unit:(NSString *)unit
                                                            tool:(nullable NSString *)tool
                                                       arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                                             key:(nullable NSString *)key
                                                           error:(NSError **)error {
    PXRContract04DelegationNode *node = [self nodeForIdentifier:identifier];
    if (node == nil || node.cNode == NULL) {
        if (error != NULL) {
            *error = delegationError(@"parent-denied", @"unknown delegation node");
        }
        return nil;
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *args = pxValueFromObjCDeleg(&arena, arguments ?: @{});
    const char *outError = NULL;
    PxDeleg04Call *cCall = px_deleg04_node_reserve(node.cNode, unit.UTF8String,
        tool != nil ? tool.UTF8String : NULL, args,
        key.length > 0 ? key.UTF8String : NULL, &outError);
    px_arena_free(&arena);
    if (cCall == NULL) {
        if (error != NULL) {
            *error = delegationError(outError != NULL ? [NSString stringWithUTF8String:outError] : @"reservation-denied",
                                     @"delegation reservation denied");
        }
        return nil;
    }
    PXRContract04DelegationCall *call = [[PXRContract04DelegationCall alloc] init];
    call.managerRef = self;
    call.key = key;
    call.cCall = cCall;
    call.finished = NO;
    if (key.length > 0) {
        [self.lock lock];
        self.reservations[key] = @{@"node": identifier, @"unit": unit ?: @"", @"tool": tool ?: @""};
        self.reservationCalls[key] = call;
        [self.lock unlock];
    }
    return call;
}

- (nullable PXRContract04DelegationCall *)reserveNodeId:(NSString *)identifier
                                                   unit:(NSString *)unit
                                                   tool:(nullable NSString *)tool
                                         reservationKey:(nullable NSString *)key
                                                  error:(NSError **)error {
    return [self reserveInternalNodeId:identifier unit:unit tool:tool arguments:@{}
                                   key:key error:error];
}

- (NSString *)dispatchCallInternal:(PXRContract04DelegationCall *)call {
    return [call dispatchCall];
}

- (NSString *)releaseCallInternal:(PXRContract04DelegationCall *)call {
    return [call releaseReservation];
}

- (NSString *)applyStep:(NSDictionary<NSString *, id> *)step {
    NSString *op = [step[@"op"] isKindOfClass:[NSString class]] ? step[@"op"] : @"";
    if ([op isEqualToString:@"launch"]) {
        static NSArray<NSString *> *resetKeys = nil;
        if (resetKeys == nil) {
            resetKeys = @[@"depth", @"maxDepth", @"limits", @"ledger", @"allowNoPolicy",
                          @"policy", @"registry"];
        }
        for (NSString *key in resetKeys) {
            if (step[key] != nil) {
                return @"reset-denied";
            }
        }
        NSString *parentId = [step[@"parent"] isKindOfClass:[NSString class]] ? step[@"parent"] : @"";
        PXRContract04DelegationNode *parent = [self nodeForIdentifier:parentId];
        if (parent == nil) {
            return @"parent-denied";
        }
        NSArray<NSString *> *tools = stringArrayValue(step[@"tools"]);
        NSArray<NSString *> *denied = stringArrayValue(step[@"deniedTools"]);
        NSString *identifier = [step[@"id"] isKindOfClass:[NSString class]] ? step[@"id"] : nil;
        const char **toolCStrings = calloc(tools.count == 0 ? 1 : tools.count, sizeof(const char *));
        const char **deniedCStrings = calloc(denied.count == 0 ? 1 : denied.count, sizeof(const char *));
        for (NSUInteger i = 0; i < tools.count; i++) {
            toolCStrings[i] = tools[i].UTF8String;
        }
        for (NSUInteger i = 0; i < denied.count; i++) {
            deniedCStrings[i] = denied[i].UTF8String;
        }
        NSString *nodeId = identifier.length > 0 ? identifier :
            [NSString stringWithFormat:@"child-%lu", (unsigned long)self.nextTaskId++];
        const char *outError = NULL;
        PxDeleg04Node *cNode = px_deleg04_manager_launch(
            self.cManager, [self cNodeFor:parent], nodeId.UTF8String, "fixture",
            toolCStrings, tools.count, deniedCStrings, denied.count, NULL, NULL, &outError);
        free(toolCStrings);
        free(deniedCStrings);
        if (cNode == NULL) {
            return outError != NULL ? [NSString stringWithUTF8String:outError] : @"parent-denied";
        }
        [self createNodeWithId:nodeId parent:parent tools:tools deniedTools:denied
                     policyCtx:nil cNode:cNode];
        return @"admitted";
    }
    if ([op isEqualToString:@"cancel"]) {
        NSString *identifier = [step[@"id"] isKindOfClass:[NSString class]] ? step[@"id"] : @"";
        PXRContract04DelegationNode *node = [self nodeForIdentifier:identifier];
        if (node == nil) {
            return @"parent-denied";
        }
        const char *outcome = px_deleg04_manager_cancel(self.cManager, [self cNodeFor:node]);
        [self.lock lock];
        if (outcome == NULL) {
            [self.unfinishedTaskIds removeObject:identifier];
            pxSyncCancelledNodes(self);
            [self.unfinishedTaskIds removeObject:identifier];
        }
        [self.lock unlock];
        return outcome == NULL ? @"cancelled" : [NSString stringWithUTF8String:outcome];
    }
    if ([op isEqualToString:@"reserve"] || [op isEqualToString:@"call"]) {
        NSString *identifier = [step[@"id"] isKindOfClass:[NSString class]] ? step[@"id"] : @"";
        NSString *unit = [step[@"unit"] isKindOfClass:[NSString class]] ? step[@"unit"] : @"";
        NSString *tool = [step[@"tool"] isKindOfClass:[NSString class]] ? step[@"tool"] : nil;
        NSString *key = [step[@"reservation"] isKindOfClass:[NSString class]] ? step[@"reservation"] : nil;
        PXRContract04DelegationNode *node = [self nodeForIdentifier:identifier];
        if (node == nil) {
            return @"parent-denied";
        }
        PxArena arena;
        px_arena_init(&arena);
        PxValue *args = px_obj(&arena);
        const char *outError = NULL;
        PxDeleg04Call *cCall = px_deleg04_node_reserve(node.cNode, unit.UTF8String,
            tool != nil ? tool.UTF8String : NULL, args,
            [op isEqualToString:@"reserve"] && key.length > 0 ? key.UTF8String : NULL,
            &outError);
        px_arena_free(&arena);
        if (cCall == NULL) {
            return outError != NULL ? [NSString stringWithUTF8String:outError] : @"reservation-denied";
        }
        if ([op isEqualToString:@"reserve"]) {
            PXRContract04DelegationCall *call = [[PXRContract04DelegationCall alloc] init];
            call.managerRef = self;
            call.key = key;
            call.cCall = cCall;
            if (key.length > 0) {
                [self.lock lock];
                self.reservationCalls[key] = call;
                [self.lock unlock];
            }
            return @"reserved";
        }
        const char *dispatchError = px_deleg04_call_dispatch(cCall);
        return dispatchError == NULL ? @"dispatched" : [NSString stringWithUTF8String:dispatchError];
    }
    if ([op isEqualToString:@"dispatch"] || [op isEqualToString:@"release"]) {
        NSString *key = [step[@"reservation"] isKindOfClass:[NSString class]] ? step[@"reservation"] : @"";
        [self.lock lock];
        PXRContract04DelegationCall *call = self.reservationCalls[key];
        [self.lock unlock];
        if (call == nil) {
            return @"reservation-denied";
        }
        if ([op isEqualToString:@"dispatch"]) {
            return [call dispatchCall];
        }
        return [call releaseReservation];
    }
    return @"unknown";
}

- (NSDictionary<NSString *, id> *)waitForTask:(PXRContract04DelegationNode *)node
                                       timeout:(NSTimeInterval)timeout {
    if (node == nil || node.cNode == NULL || node.managerRef != self) {
        return @{@"status": @"parent-denied", @"error": @"parent-denied"};
    }
    int timeoutMs = timeout > 0 ? (int)(timeout * 1000.0) : 0;
    PxDeleg04TaskInfo info;
    memset(&info, 0, sizeof(info));
    const char *outcome = px_deleg04_manager_wait(self.cManager, node.cNode, timeoutMs, &info);
    if (outcome != NULL) {
        NSString *status = [NSString stringWithUTF8String:outcome];
        return @{@"id": node.identifier ?: @"", @"status": status, @"error": status};
    }
    NSString *status = info.status != NULL ? [NSString stringWithUTF8String:info.status] : @"";
    if ([status isEqualToString:@"canceled"]) {
        status = @"cancelled";
    }
    NSString *output = info.output != NULL ? [NSString stringWithUTF8String:info.output] : @"";
    NSString *failure = info.error != NULL ? [NSString stringWithUTF8String:info.error] : @"";
    [self.lock lock];
    [self.unfinishedTaskIds removeObject:node.identifier ?: @""];
    [self.lock unlock];
    return @{@"id": node.identifier ?: @"", @"status": status,
             @"output": output, @"error": failure};
}

- (NSString *)cancelNode:(nullable PXRContract04DelegationNode *)node {
    if (node == nil || node.managerRef != self || node.cNode == NULL) {
        return @"parent-denied";
    }
    const char *outcome = px_deleg04_manager_cancel(self.cManager, node.cNode);
    if (outcome == NULL) {
        [self.lock lock];
        [self.unfinishedTaskIds removeObject:node.identifier ?: @""];
        pxSyncCancelledNodes(self);
        [self.lock unlock];
        return @"cancelled";
    }
    return [NSString stringWithUTF8String:outcome];
}

- (NSString *)cancelNodeId:(NSString *)identifier {
    PXRContract04DelegationNode *node = [self nodeForIdentifier:identifier];
    if (node == nil) {
        return @"parent-denied";
    }
    return [self cancelNode:node];
}

- (BOOL)closeWithTimeout:(NSTimeInterval)timeout {
    if (self.cManager == NULL) {
        return YES;
    }
    [self.lock lock];
    self.holdWorkers = NO;
    [self.lock unlock];
    int timeoutMs = timeout > 0 ? (int)(timeout * 1000.0) : 0;
    BOOL ok = px_deleg04_manager_close(self.cManager, timeoutMs) ? YES : NO;
    if (ok) {
        [self.lock lock];
        self.closed = YES;
        [self.unfinishedTaskIds removeAllObjects];
        [self.lock unlock];
    }
    return ok;
}

- (NSInteger)queuedTaskCount {
    [self.lock lock];
    NSInteger count = (NSInteger)self.unfinishedTaskIds.count;
    [self.lock unlock];
    return count;
}

- (NSString *)taskSourceFileOrigin {
    return [NSString stringWithUTF8String:__FILE__];
}

+ (BOOL)parseStrictLimitsData:(NSData *)data
                       limits:(NSDictionary<NSString *, NSNumber *> * _Nullable * _Nullable)outLimits
                        error:(NSError **)error {
    if (data.length == 0) {
        if (error != NULL) {
            *error = delegationError(@"AGENT_INVALID_OPTIONS", @"empty limits");
        }
        return NO;
    }
    PxDeleg04Limits limits;
    BOOL ok = px_deleg04_limits_parse_json((const char *)data.bytes, data.length, &limits) ? YES : NO;
    if (!ok) {
        if (error != NULL) {
            *error = delegationError(@"AGENT_INVALID_OPTIONS", @"invalid limits");
        }
        return NO;
    }
    if (outLimits != NULL) {
        *outLimits = @{@"childRuns": @(limits.child_runs),
                       @"modelCalls": @(limits.model_calls),
                       @"toolCalls": @(limits.tool_calls),
                       @"maxDepth": @(limits.max_depth)};
    }
    return YES;
}

+ (nullable NSDictionary<NSString *, NSNumber *> *)parseStrictLimitsJSON:(NSData *)data
                                                                    error:(NSError **)error {
    NSDictionary<NSString *, NSNumber *> *limits = nil;
    return [self parseStrictLimitsData:data limits:&limits error:error] ? limits : nil;
}

+ (NSString *)sourceFileOrigin {
    return [NSString stringWithUTF8String:__FILE__];
}

@end
