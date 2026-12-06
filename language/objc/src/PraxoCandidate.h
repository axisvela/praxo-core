#import <Foundation/Foundation.h>

#import "PraxoCore.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const PXRCandidateVersion;
extern NSString *const PXRCandidateTargetSpecVersion;
extern NSString *const PXRCandidateErrorDomain;
extern NSString *const PXRCandidateCategoryKey;
extern NSString *const PXRCandidateOperationKey;

@interface PXRCandidateOptions : NSObject

@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *legacyOptions;
@property (nonatomic, copy, nullable) NSArray<NSString *> *toolScope;
@property (nonatomic, assign) BOOL allowWithoutPolicy;
@property (nonatomic, assign) BOOL allowAllRegisteredTools;
@property (nonatomic, assign) BOOL streamingSupported;
@property (nonatomic, copy, nullable) void (^onDelta)(id _Nullable delta);

+ (instancetype)optionsWithModel:(PXRModelGenerate _Nullable)model;
+ (instancetype)optionsWithLegacyOptions:(NSMutableDictionary<NSString *, id> *)legacyOptions;
- (void)allRegisteredTools;

@end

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
