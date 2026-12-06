#import "PraxoCandidate.h"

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
    return @[@"completed", @"failed", @"cancelled"];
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
