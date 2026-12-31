#import <Foundation/Foundation.h>

#import "PraxoCore.h"
#import "PraxoLifecycle.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const PXRCandidateVersion;
extern NSString *const PXRCandidateTargetSpecVersion;
extern NSString *const PXRCandidateErrorDomain;
extern NSString *const PXRCandidateCategoryKey;
extern NSString *const PXRCandidateOperationKey;

typedef BOOL (^PXRModelHandler)(NSString *kind,
                                NSDictionary<NSString *, id> *request,
                                id _Nullable onDelta,
                                NSDictionary<NSString *, id> * _Nullable * _Nullable response,
                                NSError **error);
typedef BOOL (^PXRModelMiddleware)(NSString *kind,
                                   NSDictionary<NSString *, id> *request,
                                   id _Nullable onDelta,
                                   PXRModelHandler next,
                                   NSDictionary<NSString *, id> * _Nullable * _Nullable response,
                                   NSError **error);
typedef void (^PXRExecutionAfterRun)(NSDictionary<NSString *, id> * _Nullable result,
                                    NSError * _Nullable error);
typedef void (^PXRToolResultObserver)(NSDictionary<NSString *, id> *call,
                                      id _Nullable value,
                                      NSError * _Nullable error);

@protocol PXROutcomeLedger;

@interface PXROutcomeRecord : NSObject
@property (nonatomic, copy, readonly) NSString *runId;
@property (nonatomic, copy, readonly) NSString *sessionId;
@property (nonatomic, copy, readonly) NSString *state;
@property (nonatomic, copy, readonly) NSString *reason;
@property (nonatomic, copy, readonly) NSString *effectCertainty;
@property (nonatomic, assign, readonly) BOOL retryAuthorized;
- (instancetype)initWithRunId:(NSString *)runId
                    sessionId:(NSString *)sessionId
                        state:(NSString *)state
                       reason:(NSString *)reason
              effectCertainty:(NSString *)effectCertainty
              retryAuthorized:(BOOL)retryAuthorized;
@end

@protocol PXROutcomeLedger <NSObject>
- (BOOL)recordOutcome:(PXROutcomeRecord *)record error:(NSError **)error;
@end

@interface PXRMemoryOutcomeLedger : NSObject <PXROutcomeLedger>
- (BOOL)recordOutcome:(PXROutcomeRecord *)record error:(NSError **)error;
- (PXROutcomeRecord * _Nullable)loadOutcome:(NSString *)runId;
- (NSArray<PXROutcomeRecord *> *)allRecords;
@end

@interface PXRCandidateOptions : NSObject

@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *legacyOptions;
@property (nonatomic, copy, nullable) NSArray<NSString *> *toolScope;
@property (nonatomic, assign) BOOL allowWithoutPolicy;
@property (nonatomic, assign) BOOL allowAllRegisteredTools;
@property (nonatomic, assign) BOOL streamingSupported;
@property (nonatomic, copy, nullable) void (^onDelta)(id _Nullable delta);
@property (nonatomic, copy, nullable) PXRStreamHandler onStream;
@property (nonatomic, copy, nullable) NSArray<PXRModelMiddleware> *modelMiddleware;
@property (nonatomic, assign) NSInteger maxParallelTools;
@property (nonatomic, copy, nullable) BOOL (^cancellation)(void);
@property (nonatomic, copy, nullable) PXRExecutionAfterRun afterRun;
@property (nonatomic, copy, nullable) PXRToolResultObserver onToolResult;
@property (nonatomic, copy, nullable) NSNumber *deadlineMs;
@property (nonatomic, strong, nullable) id<PXROutcomeLedger> outcomeLedger;
@property (nonatomic, copy, nullable) PXRLifecycleObserver lifecycleObserver;

+ (instancetype)optionsWithModel:(PXRModelGenerate _Nullable)model;
+ (instancetype)optionsWithLegacyOptions:(NSMutableDictionary<NSString *, id> *)legacyOptions;
- (void)allRegisteredTools;

@end

@interface PXRCandidateEffectAssessment : NSObject
@property (nonatomic, copy, readonly) NSString *effectCertainty;
@property (nonatomic, assign, readonly) BOOL retryAuthorized;
@end

@interface PXRCandidateExecutionOutcome : NSObject
@property (nonatomic, copy, readonly) NSString *executionState;
@property (nonatomic, copy, readonly) NSString *reasonCode;
@property (nonatomic, copy, readonly) NSString *effectCertainty;
@property (nonatomic, assign, readonly) BOOL retryAuthorized;
@end

FOUNDATION_EXPORT NSArray<NSString *> *PXRCandidateEffectCertaintyValues(void);
FOUNDATION_EXPORT NSArray<NSString *> *PXRCandidateExecutionStateValues(void);
FOUNDATION_EXPORT PXRCandidateEffectAssessment * _Nullable PXRCandidateAssessEffects(
    BOOL effectVerified, BOOL preEffectVerified, BOOL retrySafe, NSError **error);
FOUNDATION_EXPORT PXRCandidateExecutionOutcome * _Nullable PXRCandidateOutcomeCreate(
    NSString *executionState, NSString *reasonCode,
    BOOL effectVerified, BOOL preEffectVerified, BOOL retrySafe, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> * _Nullable PXRCandidateMetricLabels(
    NSDictionary<NSString *, id> *labels, NSError **error);
FOUNDATION_EXPORT BOOL PXRCandidateValidateOutcomeRecord(
    PXROutcomeRecord * _Nullable record, NSError **error);
FOUNDATION_EXPORT BOOL PXRExecutionDeadlineEnter(
    NSNumber * _Nullable deadlineMs, NSError **error);
FOUNDATION_EXPORT void PXRExecutionDeadlineLeave(void);
FOUNDATION_EXPORT BOOL PXRExecutionDeadlineActive(void);
FOUNDATION_EXPORT BOOL PXRExecutionDeadlineExpired(void);
FOUNDATION_EXPORT BOOL PXRExecutionDeadlineOwned(void);
FOUNDATION_EXPORT NSNumber * _Nullable PXRExecutionDeadlineRemainingMs(void);
FOUNDATION_EXPORT NSError *PXRCandidateAttachSecondary(
    NSError *primary, NSError * _Nullable secondary);
FOUNDATION_EXPORT NSArray<NSError *> *PXRCandidateSecondaryErrors(
    NSError * _Nullable error);

@interface PXRCandidateRunner : NSObject

- (instancetype)initWithOptions:(PXRCandidateOptions *)options;
- (nullable NSDictionary<NSString *, id> *)runSession:(NSDictionary<NSString *, id> *)session
                                               prompt:(NSString *)prompt
                                                error:(NSError **)error;

@end

FOUNDATION_EXPORT BOOL PXRExecutionBoundaryExists(NSString *boundary);
FOUNDATION_EXPORT NSError * _Nullable PXRExecutionFailureAtBoundary(
    NSString *boundary, NSError * _Nullable cause);
FOUNDATION_EXPORT NSError *PXRExecutionClassify(NSError * _Nullable error, NSString *boundary);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *PXRExecutionProjection(NSError * _Nullable error);
FOUNDATION_EXPORT BOOL PXRIsExecutionFailure(NSError * _Nullable error);
FOUNDATION_EXPORT NSString * _Nullable PXRExecutionCategory(NSError * _Nullable error);
FOUNDATION_EXPORT NSString * _Nullable PXRExecutionOperation(NSError * _Nullable error);

NS_ASSUME_NONNULL_END
