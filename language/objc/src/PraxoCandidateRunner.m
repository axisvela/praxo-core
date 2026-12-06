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
        if ([candidate isEqualToString:(value ?: @"")]) {
            return YES;
        }
    }
    return NO;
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
@property (nonatomic, copy, nullable) NSArray<NSString *> *assemblyScope;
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
        if (options.allowAllRegisteredTools && options.toolScope == nil) {
            NSMutableArray<NSString *> *names = [NSMutableArray array];
            for (NSDictionary *tool in PXRArray(options.legacyOptions[@"tools"])) {
                [names addObject:PXRString(tool[@"name"])];
            }
            _assemblyScope = [names copy];
        }
    }
    return self;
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
    if (legacy[@"policy"] == nil &&
        (!source.allowWithoutPolicy || [legacy[@"requirePolicy"] boolValue])) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(@"run.validate.policy", nil);
        }
        return nil;
    }
    if (source.toolScope == nil &&
        (!source.allowAllRegisteredTools || [legacy[@"requireToolScope"] boolValue])) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(@"run.validate.scope", nil);
        }
        return nil;
    }
    if (source.allowAllRegisteredTools && source.toolScope != nil) {
        if (error != NULL) {
            *error = PXRExecutionFailureAtBoundary(@"run.validate.options", nil);
        }
        return nil;
    }
    NSArray<NSString *> *scope = source.toolScope;
    if (scope == nil) {
        scope = source.allowAllRegisteredTools ? (self.assemblyScope ?: @[]) : @[];
    }
    for (id name in scope) {
        if (![name isKindOfClass:[NSString class]] || [(NSString *)name length] == 0) {
            if (error != NULL) {
                *error = PXRExecutionFailureAtBoundary(@"run.validate.options", nil);
            }
            return nil;
        }
    }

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
    config.policy = legacy[@"policy"];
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
