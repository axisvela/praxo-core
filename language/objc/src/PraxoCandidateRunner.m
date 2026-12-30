#import "PraxoCandidateInternal.h"

#include <string.h>

static NSArray *PXRArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSString *PXRString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSInteger PXRInteger(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}

static BOOL PXRDecisionBool(id value, BOOL *allowed) {
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    const char *type = [(NSNumber *)value objCType];
    if (type == NULL) return NO;
    if (strcmp(type, "c") != 0 && strcmp(type, "B") != 0) {
        return NO;
    }
    if (allowed != NULL) *allowed = [(NSNumber *)value boolValue];
    return YES;
}

static BOOL PXRStrictDecision(id value, BOOL *allowed, NSString **reason) {
    if (![value isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *decision = (NSDictionary *)value;
    if (!PXRDecisionBool(decision[@"allowed"], allowed)) return NO;
    id rawReason = decision[@"reason"];
    if (rawReason != nil) {
        if (![rawReason isKindOfClass:[NSString class]]) return NO;
        if (reason != NULL) *reason = (NSString *)rawReason;
    } else if (reason != NULL) {
        *reason = @"";
    }
    return YES;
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

static id PXRFrozenCopy(id value) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *copy = [NSMutableDictionary dictionary];
        for (id key in value) {
            copy[key] = PXRFrozenCopy(value[key]);
        }
        return [copy copy];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *copy = [NSMutableArray array];
        for (id item in value) {
            [copy addObject:PXRFrozenCopy(item)];
        }
        return [copy copy];
    }
    if ([value isKindOfClass:[NSString class]]) {
        return [value copy];
    }
    return value;
}

static NSDictionary<NSString *, id> *PXRFrozenTool(NSDictionary<NSString *, id> *tool) {
    NSMutableDictionary<NSString *, id> *copy = [NSMutableDictionary dictionary];
    for (id key in tool) {
        id value = tool[key];
        if ([key isEqual:@"invoke"]) {
            copy[key] = [value copy];
        } else {
            copy[key] = PXRFrozenCopy(value);
        }
    }
    return [copy copy];
}

@interface PXRCandidateRunner ()
@property (nonatomic, strong) PXRCandidateOptions *options;
@property (nonatomic, strong, nullable) id frozenPolicy;
@property (nonatomic, copy, nullable) NSArray<NSString *> *frozenScope;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, NSDictionary<NSString *, id> *> *frozenToolsByName;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, NSDictionary<NSString *, id> *> *frozenSpecsByName;
@property (nonatomic, copy, nullable) NSArray<NSString *> *frozenSpecNames;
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
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *toolsByName =
        [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *specsByName =
        [NSMutableDictionary dictionary];
    for (id candidate in PXRArray(legacy[@"tools"])) {
        if (![candidate isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary<NSString *, id> *tool = candidate;
        NSString *name = PXRString(tool[@"name"]);
        if (name.length == 0 || !PXRListContains(scope, name)) {
            continue;
        }
        toolsByName[name] = PXRFrozenTool(tool);
        specsByName[name] = PXRFrozenCopy(PXRToolSpecProvider(tool));
    }
    NSArray<NSString *> *ordered = [specsByName.allKeys
        sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
            NSString *leftName = PXRString(specsByName[left][@"name"]);
            NSString *rightName = PXRString(specsByName[right][@"name"]);
            NSComparisonResult result = [leftName compare:rightName];
            return result != NSOrderedSame ? result : [left compare:right];
        }];
    self.frozenToolsByName = [toolsByName copy];
    self.frozenSpecsByName = [specsByName copy];
    self.frozenSpecNames = [ordered copy];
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
    NSMutableArray<NSDictionary<NSString *, id> *> *specs = [NSMutableArray array];
    for (NSString *name in self.frozenSpecNames ?: @[]) {
        if (selection != nil && [selection member:name] == nil) {
            continue;
        }
        NSDictionary<NSString *, id> *spec = self.frozenSpecsByName[name];
        if (spec != nil) {
            [specs addObject:spec];
        }
    }

    PXRCandidateConfig *config = [[PXRCandidateConfig alloc] init];
    config.model = modelValue;
    config.policy = self.frozenPolicy;
    config.events = legacy[@"events"];
    config.toolsByName = self.frozenToolsByName ?: @{};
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
    config.onStream = source.onStream ?: (PXRStreamHandler)legacy[@"onStream"];
    config.streamingSupported = source.streamingSupported;
    config.modelMiddleware = source.modelMiddleware ?: (NSArray<PXRModelMiddleware> *)PXRArray(legacy[@"modelMiddleware"]);
    config.maxParallelTools = source.maxParallelTools > 0
        ? source.maxParallelTools : PXRInteger(legacy[@"maxParallelTools"]);
    config.cancellation = source.cancellation ?: (BOOL (^)(void))legacy[@"cancellation"];
    config.afterRun = source.afterRun ?: (PXRExecutionAfterRun)legacy[@"afterRun"];
    config.onToolResult = source.onToolResult ?: (PXRToolResultObserver)legacy[@"onToolResult"];
    config.deadlineMs = source.deadlineMs ?: legacy[@"deadlineMs"];
    config.outcomeLedger = source.outcomeLedger ?: (id<PXROutcomeLedger>)legacy[@"outcomeLedger"];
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
    BOOL allowed = NO;
    NSString *reason = @"";
    if (!PXRStrictDecision(decision, &allowed, &reason)) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"AGENT_POLICY_FAILED",
                             @"candidate: invalid authorization decision"),
                @"policy.authorize");
        }
        return NO;
    }
    if (allowed) {
        return YES;
    }
    NSString *message = [@"candidate: " stringByAppendingFormat:@"%@ denied",
                         PXRString(action[@"kind"])];
    if (reason.length > 0) {
        message = [message stringByAppendingFormat:@": %@", reason];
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

- (BOOL)emitStream:(PXRCandidateConfig *)config
             runId:(NSString *)runId
         sessionId:(NSString *)sessionId
              kind:(NSString *)kind
              step:(NSInteger)step
              data:(id)data
             error:(NSError **)error {
    PXRStreamHandler handler = config.onStream;
    if (handler == nil) {
        return YES;
    }
    NSDictionary<NSString *, id> *part =
        PXRStreamPartCreate(runId, sessionId, kind, step, data);
    NSError *failure = nil;
    BOOL ok = NO;
    @try {
        ok = handler(part, &failure);
    } @catch (NSException *exception) {
        failure = PXRExceptionError(exception);
        ok = NO;
    }
    if (ok) {
        return YES;
    }
    if (failure == nil) {
        failure = PXRCoreError(@"STREAM_ERROR", @"candidate: stream callback failed");
    }
    if (error != NULL) {
        *error = PXRExecutionClassify(failure, @"stream.deliver");
    }
    return NO;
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

- (NSError *)recordOutcome:(PXRCandidateConfig *)config
                     runId:(NSString *)runId
                 sessionId:(NSString *)sessionId
                     state:(NSString *)state
                    reason:(NSString *)reason {
    id<PXROutcomeLedger> ledger = config.outcomeLedger;
    if (ledger == nil) {
        return nil;
    }
    PXROutcomeRecord *record = [[PXROutcomeRecord alloc] initWithRunId:runId
                                                              sessionId:sessionId
                                                                  state:state
                                                                 reason:reason
                                                        effectCertainty:@"unknown"
                                                        retryAuthorized:NO];
    NSError *ledgerError = nil;
    @try {
        if (![ledger recordOutcome:record error:&ledgerError]) {
            return ledgerError ?: PXRCoreError(@"EXECUTION_INTERNAL",
                                               @"candidate: outcome ledger failed");
        }
        return nil;
    } @catch (NSException *exception) {
        return PXRExceptionError(exception);
    }
}

- (void)recordFailureOutcome:(PXRCandidateConfig *)config
                       runId:(NSString *)runId
                   sessionId:(NSString *)sessionId
                       error:(NSError *)failure {
    NSString *code = PXRCodeFromError(failure);
    if (code.length == 0) {
        code = @"EXECUTION_INTERNAL";
    }
    NSString *state = [code isEqualToString:@"AGENT_CANCELLED"] ? @"cancelled" : @"failed";
    NSError *ledgerError = [self recordOutcome:config
                                        runId:runId
                                    sessionId:sessionId
                                        state:state
                                       reason:code];
    if (ledgerError != nil) {
        PXRCandidateAttachSecondary(failure, ledgerError);
    }
}

- (NSDictionary *)fail:(PXRCandidateConfig *)config
             sessionId:(NSString *)sessionId
                 runId:(NSString *)runId
                 error:(NSError *)failure
                target:(NSError **)error {
    NSError *finalError = failure ?:
        PXRExecutionFailureAtBoundary(@"run.execute", nil);
    NSError *cleanupError = [self invokeAfterRun:config result:nil error:finalError];
    if (cleanupError != nil) {
        PXRCandidateAttachSecondary(finalError,
                                    PXRExecutionClassify(cleanupError, @"run.cleanup"));
    }
    if ([PXRCodeFromError(finalError) isEqualToString:@"AGENT_CANCELLED"] &&
        !PXRExecutionDeadlineExpired()) {
        NSError *streamError = nil;
        [self emitStream:config
                   runId:runId
               sessionId:sessionId
                    kind:@"values"
                    step:0
                    data:@{@"status": @"cancelled", @"reason": @"AGENT_CANCELLED"}
                   error:&streamError];
        if (streamError != nil) {
            PXRCandidateAttachSecondary(finalError, streamError);
        }
    }
    NSError *reportError = nil;
    [self emit:config
          event:PXREventCreate(@"run.failed", sessionId, runId,
                               PXRExecutionProjection(finalError))
          error:&reportError];
    if (reportError != nil) {
        PXRCandidateAttachSecondary(finalError, reportError);
    }
    [self recordFailureOutcome:config
                         runId:runId
                     sessionId:sessionId
                         error:finalError];
    if (error != NULL) {
        *error = finalError;
    }
    return nil;
}

@end
