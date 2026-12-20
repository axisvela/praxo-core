#import "PraxoCandidate.h"
#import <objc/runtime.h>

@interface PXRCandidateEffectAssessment ()
- (instancetype)initWithCertainty:(NSString *)certainty retryAuthorized:(BOOL)retryAuthorized;
@end

@implementation PXRCandidateEffectAssessment
- (instancetype)initWithCertainty:(NSString *)certainty retryAuthorized:(BOOL)retryAuthorized {
    self = [super init];
    if (self != nil) {
        _effectCertainty = [certainty copy];
        _retryAuthorized = retryAuthorized;
    }
    return self;
}
@end

@interface PXRCandidateExecutionOutcome ()
- (instancetype)initWithState:(NSString *)state
                    reasonCode:(NSString *)reasonCode
               effectCertainty:(NSString *)effectCertainty
               retryAuthorized:(BOOL)retryAuthorized;
@end

@implementation PXRCandidateExecutionOutcome
- (instancetype)initWithState:(NSString *)state
                    reasonCode:(NSString *)reasonCode
               effectCertainty:(NSString *)effectCertainty
               retryAuthorized:(BOOL)retryAuthorized {
    self = [super init];
    if (self != nil) {
        _executionState = [state copy];
        _reasonCode = [reasonCode copy];
        _effectCertainty = [effectCertainty copy];
        _retryAuthorized = retryAuthorized;
    }
    return self;
}
@end

static NSError *PXROutcomeError(NSString *message) {
    return PXRCoreError(@"AGENT_INVALID_OPTIONS", message);
}

NSArray<NSString *> *PXRCandidateEffectCertaintyValues(void) {
    return @[@"committed", @"no-effect", @"unknown"];
}

NSArray<NSString *> *PXRCandidateExecutionStateValues(void) {
    return @[@"succeeded", @"completed", @"failed", @"cancelled"];
}

PXRCandidateEffectAssessment *PXRCandidateAssessEffects(
    BOOL effectVerified, BOOL preEffectVerified, BOOL retrySafe, NSError **error) {
    if (effectVerified && preEffectVerified) {
        if (error != NULL) {
            *error = PXROutcomeError(@"contradictory effect evidence");
        }
        return nil;
    }
    NSString *certainty = effectVerified
        ? @"committed"
        : preEffectVerified ? @"no-effect" : @"unknown";
    BOOL retry = retrySafe && ![certainty isEqualToString:@"unknown"];
    return [[PXRCandidateEffectAssessment alloc] initWithCertainty:certainty
                                                   retryAuthorized:retry];
}

PXRCandidateExecutionOutcome *PXRCandidateOutcomeCreate(
    NSString *executionState, NSString *reasonCode,
    BOOL effectVerified, BOOL preEffectVerified, BOOL retrySafe, NSError **error) {
    BOOL knownState = NO;
    for (NSString *value in PXRCandidateExecutionStateValues()) {
        if ([value isEqualToString:(executionState ?: @"")]) {
            knownState = YES;
            break;
        }
    }
    if (!knownState) {
        if (error != NULL) {
            *error = PXROutcomeError(@"invalid execution state");
        }
        return nil;
    }
    if (reasonCode.length == 0) {
        if (error != NULL) {
            *error = PXROutcomeError(@"missing reason code");
        }
        return nil;
    }
    NSError *assessmentError = nil;
    PXRCandidateEffectAssessment *assessment =
        PXRCandidateAssessEffects(effectVerified, preEffectVerified, retrySafe,
                                  &assessmentError);
    if (assessment == nil) {
        if (error != NULL) {
            *error = assessmentError;
        }
        return nil;
    }
    return [[PXRCandidateExecutionOutcome alloc] initWithState:executionState
                                                    reasonCode:reasonCode
                                               effectCertainty:assessment.effectCertainty
                                               retryAuthorized:assessment.retryAuthorized];
}

static NSString *const PXRDeadlineStackKey = @"io.axisvela.praxo.deadline.stack";
static char PXRSecondaryErrorsAssociationKey;

@implementation PXROutcomeRecord
- (instancetype)initWithRunId:(NSString *)runId
                    sessionId:(NSString *)sessionId
                        state:(NSString *)state
                       reason:(NSString *)reason
              effectCertainty:(NSString *)effectCertainty
              retryAuthorized:(BOOL)retryAuthorized {
    self = [super init];
    if (self != nil) {
        _runId = [runId copy];
        _sessionId = [sessionId copy];
        _state = [state copy];
        _reason = [reason copy];
        _effectCertainty = [effectCertainty copy];
        _retryAuthorized = retryAuthorized;
    }
    return self;
}
@end

@implementation PXRMemoryOutcomeLedger {
    NSMutableDictionary<NSString *, PXROutcomeRecord *> *_records;
    NSMutableArray<NSString *> *_order;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _records = [NSMutableDictionary dictionary];
        _order = [NSMutableArray array];
    }
    return self;
}

- (BOOL)recordOutcome:(PXROutcomeRecord *)record error:(NSError **)error {
    if (!PXRCandidateValidateOutcomeRecord(record, error)) {
        return NO;
    }
    if (_records[record.runId] == nil) {
        [_order addObject:record.runId];
    }
    _records[record.runId] = record;
    return YES;
}

- (PXROutcomeRecord *)loadOutcome:(NSString *)runId {
    return runId != nil ? _records[runId] : nil;
}

- (NSArray<PXROutcomeRecord *> *)allRecords {
    NSMutableArray<PXROutcomeRecord *> *records = [NSMutableArray array];
    for (NSString *runId in _order) {
        PXROutcomeRecord *record = _records[runId];
        if (record != nil) {
            [records addObject:record];
        }
    }
    return [records copy];
}
@end

BOOL PXRCandidateValidateOutcomeRecord(PXROutcomeRecord *record, NSError **error) {
    if (record == nil || record.runId.length == 0) {
        if (error != NULL) {
            *error = PXROutcomeError(@"execution: outcome run id required");
        }
        return NO;
    }
    if (![record.state isEqualToString:@"succeeded"] &&
        ![record.state isEqualToString:@"failed"] &&
        ![record.state isEqualToString:@"cancelled"]) {
        if (error != NULL) {
            *error = PXROutcomeError(
                [@"execution: invalid state: " stringByAppendingString:record.state ?: @""]);
        }
        return NO;
    }
    if (record.reason.length == 0) {
        if (error != NULL) {
            *error = PXROutcomeError(@"execution: reason code required");
        }
        return NO;
    }
    if (![record.effectCertainty isEqualToString:@"committed"] &&
        ![record.effectCertainty isEqualToString:@"no-effect"] &&
        ![record.effectCertainty isEqualToString:@"unknown"]) {
        if (error != NULL) {
            *error = PXROutcomeError(@"execution: invalid effect certainty");
        }
        return NO;
    }
    if (record.retryAuthorized &&
        [record.effectCertainty isEqualToString:@"unknown"]) {
        if (error != NULL) {
            *error = PXROutcomeError(@"execution: retry requires known effect certainty");
        }
        return NO;
    }
    return YES;
}

static NSMutableArray *PXRDeadlineStack(void) {
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSMutableArray *stack = local[PXRDeadlineStackKey];
    if (![stack isKindOfClass:[NSMutableArray class]]) {
        stack = [NSMutableArray array];
        local[PXRDeadlineStackKey] = stack;
    }
    return stack;
}

static NSDictionary *PXRDeadlineTop(void) {
    NSMutableArray *stack =
        [NSThread currentThread].threadDictionary[PXRDeadlineStackKey];
    if (![stack isKindOfClass:[NSMutableArray class]] || stack.count == 0) {
        return nil;
    }
    id value = stack.lastObject;
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

BOOL PXRExecutionDeadlineEnter(NSNumber *deadlineMs, NSError **error) {
    if (deadlineMs != nil && ![deadlineMs isKindOfClass:[NSNumber class]]) {
        if (error != NULL) {
            *error = PXRExecutionClassify(
                PXRCoreError(@"AGENT_INVALID_OPTIONS",
                             @"execution: invalid deadline"),
                @"run.validate");
        }
        return NO;
    }
    if (deadlineMs != nil) {
        double milliseconds = [deadlineMs doubleValue];
        if (!(milliseconds > 0.0)) {
            if (error != NULL) {
                *error = PXRExecutionClassify(
                    PXRCoreError(@"AGENT_DEADLINE_EXCEEDED",
                                 @"agent: execution deadline exceeded"),
                    @"run.execute");
            }
            return NO;
        }
        double deadlineAt = [NSDate timeIntervalSinceReferenceDate] +
            milliseconds / 1000.0;
        [PXRDeadlineStack() addObject:@{@"active": @YES,
                                        @"after": @(deadlineAt),
                                        @"owned": @YES}];
    } else {
        [PXRDeadlineStack() addObject:@{@"active": @NO, @"owned": @NO}];
    }
    return YES;
}

void PXRExecutionDeadlineLeave(void) {
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSMutableArray *stack = local[PXRDeadlineStackKey];
    if ([stack isKindOfClass:[NSMutableArray class]] && stack.count > 0) {
        [stack removeLastObject];
        if (stack.count == 0) {
            [local removeObjectForKey:PXRDeadlineStackKey];
        }
    }
}

BOOL PXRExecutionDeadlineActive(void) {
    return [PXRDeadlineTop()[@"active"] boolValue];
}

BOOL PXRExecutionDeadlineExpired(void) {
    NSDictionary *top = PXRDeadlineTop();
    if (![top[@"active"] boolValue]) {
        return NO;
    }
    return [NSDate timeIntervalSinceReferenceDate] >= [top[@"after"] doubleValue];
}

BOOL PXRExecutionDeadlineOwned(void) {
    NSDictionary *top = PXRDeadlineTop();
    return [top[@"active"] boolValue] && [top[@"owned"] boolValue];
}

NSNumber *PXRExecutionDeadlineRemainingMs(void) {
    NSDictionary *top = PXRDeadlineTop();
    if (![top[@"active"] boolValue]) {
        return nil;
    }
    double remaining = ([top[@"after"] doubleValue] -
                        [NSDate timeIntervalSinceReferenceDate]) * 1000.0;
    return @(remaining > 0.0 ? remaining : 0.0);
}

NSError *PXRCandidateAttachSecondary(NSError *primary, NSError *secondary) {
    if (primary == nil || secondary == nil || primary == secondary) {
        return primary;
    }
    NSMutableArray<NSError *> *list =
        objc_getAssociatedObject(primary, &PXRSecondaryErrorsAssociationKey);
    if (![list isKindOfClass:[NSMutableArray class]]) {
        list = [NSMutableArray array];
        objc_setAssociatedObject(primary, &PXRSecondaryErrorsAssociationKey, list,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (NSError *existing in list) {
        if (existing == secondary) {
            return primary;
        }
    }
    [list addObject:secondary];
    return primary;
}

NSArray<NSError *> *PXRCandidateSecondaryErrors(NSError *error) {
    if (error == nil) {
        return @[];
    }
    NSArray *list =
        objc_getAssociatedObject(error, &PXRSecondaryErrorsAssociationKey);
    return [list isKindOfClass:[NSArray class]] ? [list copy] : @[];
}
