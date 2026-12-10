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
        if ([candidate isKindOfClass:[NSString class]] &&
            [candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
}

static BOOL PXRValidScope(NSArray *scope) {
    for (id name in scope) {
        if (![name isKindOfClass:[NSString class]] || [(NSString *)name length] == 0) {
            return NO;
        }
    }
    return YES;
}

static NSError *PXRExceptionError(NSException *exception) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[NSLocalizedDescriptionKey] = exception.reason ?: exception.name ?: @"exception";
    userInfo[@"io.axisvela.praxo.exception"] = exception;
    return [NSError errorWithDomain:@"io.axisvela.praxo.candidate.native"
                               code:1
                           userInfo:userInfo];
}

@implementation PXRCandidateConfig
@end

@interface PXRCandidateRunner ()
@property (nonatomic, strong) PXRCandidateOptions *options;
@property (nonatomic, strong, nullable) id frozenPolicy;
@property (nonatomic, copy, nullable) NSArray<NSString *> *frozenScope;
@property (nonatomic, copy, nullable) NSString *frozenPolicyBoundary;
@property (nonatomic, copy, nullable) NSString *frozenScopeBoundary;
- (void)freezeGovernanceWithOptions:(PXRCandidateOptions *)options;
@end

@implementation PXRCandidateRunner

- (instancetype)initWithOptions:(PXRCandidateOptions *)options {
    self = [super init];
    if (self != nil) {
        if (![options isKindOfClass:[PXRCandidateOptions class]]) {
            _options = nil;
            return self;
        }
        _options = options;
        [self freezeGovernanceWithOptions:options];
    }
    return self;
}

- (void)freezeGovernanceWithOptions:(PXRCandidateOptions *)options {
    NSDictionary<NSString *, id> *legacy =
        [options.legacyOptions isKindOfClass:[NSDictionary class]]
            ? options.legacyOptions : nil;
    if (legacy == nil) {
        self.frozenPolicyBoundary = @"run.validate.options";
        self.frozenScopeBoundary = @"run.validate.options";
        return;
    }
    id policy = legacy[@"policy"];
    if (policy == nil &&
        (!options.allowWithoutPolicy || [legacy[@"requirePolicy"] boolValue])) {
        self.frozenPolicyBoundary = @"run.validate.policy";
    } else {
        self.frozenPolicy = policy;
    }
    NSArray<NSString *> *scope = nil;
    if (options.allowAllRegisteredTools && options.toolScope != nil) {
        self.frozenScopeBoundary = @"run.validate.options";
        return;
    } else if (options.toolScope != nil) {
        if (![options.toolScope isKindOfClass:[NSArray class]] ||
            !PXRValidScope(options.toolScope)) {
            self.frozenScopeBoundary = @"run.validate.options";
            return;
        }
        scope = [options.toolScope copy];
    } else if (options.allowAllRegisteredTools &&
               ![legacy[@"requireToolScope"] boolValue]) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSDictionary *tool in PXRArray(legacy[@"tools"])) {
            [names addObject:PXRString(tool[@"name"])];
        }
        if (!PXRValidScope(names)) {
            self.frozenScopeBoundary = @"run.validate.options";
            return;
        }
        scope = [names copy];
    } else {
        self.frozenScopeBoundary = @"run.validate.scope";
        return;
    }
    NSArray *legacyAllowed = PXRArray(legacy[@"allowedTools"]);
    if (legacyAllowed.count > 0) {
        NSMutableArray<NSString *> *restricted = [NSMutableArray array];
        for (NSString *name in scope) {
            if (PXRListContains(legacyAllowed, name)) {
                [restricted addObject:name];
            }
        }
        scope = [restricted copy];
    }
    self.frozenScope = scope;
}

- (NSDictionary<NSString *, id> *)runSession:(NSDictionary<NSString *, id> *)session
                                       prompt:(NSString *)prompt
                                        error:(NSError **)error {
    NSError *validationError = nil;
    PXRCandidateConfig *config = [self configWithError:&validationError];
    if (config == nil) {
        if (error != NULL) {
            *error = validationError;
        }
        return nil;
    }
    return [self execute:config
                 session:session
                  prompt:prompt
                   error:error];
}

- (PXRCandidateConfig *)configWithError:(NSError **)error {
    PXRCandidateOptions *source = self.options;
    if (source == nil || ![source.legacyOptions isKindOfClass:[NSDictionary class]]) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(@"run.validate.options", nil);
        }
        return nil;
    }
    NSMutableDictionary<NSString *, id> *legacy = source.legacyOptions;
    id modelValue = legacy[@"model"];
    if (modelValue == nil) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(@"run.validate.model", nil);
        }
        return nil;
    }
    if (self.frozenPolicyBoundary != nil) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(self.frozenPolicyBoundary, nil);
        }
        return nil;
    }
    if (self.frozenScopeBoundary != nil) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(self.frozenScopeBoundary, nil);
        }
        return nil;
    }
    NSArray<NSString *> *scope = self.frozenScope ?: @[];

    NSMutableSet<NSString *> *selection = nil;
    id selectionValue = legacy[@"toolSelection"];
    if ([selectionValue isKindOfClass:[NSSet class]]) {
        selection = [selectionValue mutableCopy];
    }
    NSArray<NSDictionary<NSString *, id> *> *tools = PXRArray(legacy[@"tools"]);
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *byName =
        [NSMutableDictionary dictionary];
    for (NSDictionary *tool in tools) {
        NSString *name = PXRString(tool[@"name"]);
        if (name.length > 0) {
            byName[name] = tool;
        }
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *specs = [NSMutableArray array];
    for (NSDictionary *tool in tools) {
        NSString *name = PXRString(tool[@"name"]);
        if (!PXRListContains(scope, name)) {
            continue;
        }
        if (selection != nil && [selection member:name] == nil) {
            continue;
        }
        [specs addObject:PXRToolSpecCreate(name, PXRString(tool[@"description"]))];
    }

    PXRCandidateConfig *config = [[PXRCandidateConfig alloc] init];
    config.model = modelValue;
    config.policy = self.frozenPolicy;
    config.events = legacy[@"events"];
    config.toolsByName = byName;
    config.specs = specs;
    config.scope = [scope copy];
    config.systemPrompt = [PXRString(legacy[@"systemPrompt"]) copy];
    config.maxSteps = PXRInteger(legacy[@"maxSteps"]);
    config.maxTokens = PXRInteger(legacy[@"maxTokens"]);
    config.modelCallLimit = PXRInteger(legacy[@"modelCallLimit"]);
    config.toolCallLimit = PXRInteger(legacy[@"toolCallLimit"]);
    config.pii = [legacy[@"pii"] boolValue];
    config.structuredOutput = legacy[@"structuredOutput"];
    config.interruptOn = [PXRArray(legacy[@"interruptOn"]) copy];
    config.middleware = [PXRArray(legacy[@"middleware"]) copy];
    config.onInterruptDecision = legacy[@"onInterruptDecision"];
    config.onInterrupt = legacy[@"onInterrupt"];
    config.selection = selection;
    config.onDelta = source.onDelta ?: (void (^)(id))legacy[@"onDelta"];
    config.streamingSupported = source.streamingSupported;
    config.modelMiddleware = source.modelMiddleware ?: (NSArray<PXRModelMiddleware> *)PXRArray(legacy[@"modelMiddleware"]);
    config.maxParallelTools = source.maxParallelTools > 0
        ? source.maxParallelTools : PXRInteger(legacy[@"maxParallelTools"]);
    config.cancellation = source.cancellation ?: (BOOL (^)(void))legacy[@"cancellation"];
    config.afterRun = source.afterRun ?: (PXRExecutionAfterRun)legacy[@"afterRun"];
    config.onToolResult = source.onToolResult ?: (PXRToolResultObserver)legacy[@"onToolResult"];
    config.afterRunInvoked = NO;
    return config;
}

- (BOOL)authorize:(PXRCandidateConfig *)config
           action:(NSDictionary<NSString *, id> *)action
            error:(NSError **)error {
    id policy = config.policy;
    if (policy == nil) {
        return YES;
    }
    id decision = nil;
    @try {
        decision = ((id (^)(NSDictionary *))policy)(action);
    } @catch (NSException *exception) {
        if (error != NULL) {
            *error = PXRExecutionClassify(PXRExceptionError(exception), @"policy.authorize");
        }
        return NO;
    }
    if ([decision isKindOfClass:[NSDictionary class]] &&
        [decision[@"allowed"] boolValue]) {
        return YES;
    }
    NSString *message = [@"candidate: " stringByAppendingFormat:@"%@ denied",
                         PXRString(action[@"kind"])];
    if ([decision isKindOfClass:[NSDictionary class]]) {
        NSString *reason = PXRString(decision[@"reason"]);
        if (reason.length > 0) {
            message = [message stringByAppendingFormat:@": %@", reason];
        }
    }
    if (error != NULL) {
        *error = PXRExecutionClassify(PXRCoreError(@"AGENT_POLICY_DENIED", message),
                                      @"policy.authorize");
    }
    return NO;
}

- (BOOL)emit:(PXRCandidateConfig *)config
       event:(NSDictionary<NSString *, id> *)event
       error:(NSError **)error {
    PXREventSink sink = config.events;
    if (sink == nil) {
        return YES;
    }
    @try {
        sink(event);
        return YES;
    } @catch (NSException *exception) {
        if (error != NULL) {
            *error = PXRExecutionClassify(PXRExceptionError(exception), @"sink.emit");
        }
        return NO;
    }
}

- (NSError *)invokeAfterRun:(PXRCandidateConfig *)config
                     result:(NSDictionary<NSString *, id> *)result
                      error:(NSError *)error {
    if (config.afterRunInvoked) {
        return nil;
    }
    config.afterRunInvoked = YES;
    PXRExecutionAfterRun cleanup = config.afterRun;
    if (cleanup == nil) {
        return nil;
    }
    @try {
        cleanup(result, error);
        return nil;
    } @catch (NSException *exception) {
        return PXRExceptionError(exception);
    }
}

- (BOOL)isCancelled:(PXRCandidateConfig *)config {
    BOOL (^cancellation)(void) = config.cancellation;
    if (cancellation == nil) {
        return NO;
    }
    @try {
        return cancellation() ? YES : NO;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (NSDictionary *)fail:(PXRCandidateConfig *)config
             sessionId:(NSString *)sessionId
                 runId:(NSString *)runId
                 error:(NSError *)failure
                target:(NSError **)error {
    NSError *ignored = nil;
    [self invokeAfterRun:config result:nil error:failure];
    [self emit:config
          event:PXREventCreate(@"run.failed", sessionId, runId,
                               PXRExecutionProjection(failure))
          error:&ignored];
    if (error != NULL) {
        *error = failure;
    }
    return nil;
}

@end
