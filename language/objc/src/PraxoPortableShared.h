#import <Foundation/Foundation.h>

#import "PraxoCore.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const PXRPortableSharedApiVersion;
FOUNDATION_EXPORT NSString *const PXRPortableSharedContractVersion;
FOUNDATION_EXPORT NSString *const PXRPortableSharedEmptyScopeSentinel;
FOUNDATION_EXPORT NSUInteger const PXRPortableSharedMaxInputBytes;
FOUNDATION_EXPORT NSInteger const PXRPortableSharedMaxDepth;
FOUNDATION_EXPORT NSInteger const PXRPortableSharedDefaultMaxSteps;

@interface PXRPortableSharedModelHints : NSObject

@property (nonatomic, copy, nullable) NSString *baseURL;
@property (nonatomic, copy, nullable) NSString *credentialEnv;
@property (nonatomic, strong, nullable) NSNumber *timeoutMs;

@end

@interface PXRPortableSharedMCPServerBinding : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *binding;
@property (nonatomic, copy) NSArray<NSString *> *capabilities;

@end

@interface PXRPortableSharedExtensionPlan : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *digest;
@property (nonatomic, copy) NSArray<NSString *> *permissions;

@end

typedef PXRModelGenerate _Nullable (^PXRPortableModelFactory)(
    NSString *adapter, NSString *model);
typedef PXRModelGenerate _Nullable (^PXRPortableModelHintsFactory)(
    NSString *adapter, NSString *model, PXRPortableSharedModelHints *hints);
typedef NSDictionary<NSString *, id> * _Nullable (^PXRPortableToolFactory)(
    NSString *name, NSString *binding);
typedef id _Nullable (^PXRPortablePolicy)(NSDictionary<NSString *, id> *action);
typedef PXRPortablePolicy _Nullable (^PXRPortablePolicyFactory)(
    NSString *binding);
typedef BOOL (^PXRPortableExtensionSupported)(NSString *identifier);
typedef BOOL (^PXRPortableExtensionResolve)(
    NSString *identifier, NSDictionary<NSString *, id> *config);
typedef PXRPortableSharedExtensionPlan * _Nullable (^PXRPortableExtensionPlan)(
    NSString *identifier, NSDictionary<NSString *, id> *config);
typedef BOOL (^PXRPortableExtensionInstall)(
    PXRPortableSharedExtensionPlan *plan);
typedef BOOL (^PXRPortableExtensionActivate)(
    PXRPortableSharedExtensionPlan *plan);
typedef BOOL (^PXRPortableExtensionCleanup)(
    PXRPortableSharedExtensionPlan *plan);
typedef PXRPortableSharedMCPServerBinding * _Nullable (^PXRPortableMCPFactory)(
    NSString *identifier, NSString *binding);

@interface PXRPortableSharedBindings : NSObject

@property (nonatomic, copy, nullable) PXRPortableModelFactory model;
@property (nonatomic, copy, nullable) PXRPortableModelHintsFactory modelWithHints;
@property (nonatomic, copy, nullable) PXRPortableToolFactory tool;
@property (nonatomic, copy, nullable) PXRPortablePolicyFactory policy;
@property (nonatomic, copy) NSArray<NSString *> *capabilities;
@property (nonatomic, copy, nullable) PXRPortableExtensionSupported extensionSupported;
@property (nonatomic, copy, nullable) PXRPortableExtensionResolve extensionResolve;
@property (nonatomic, copy, nullable) PXRPortableExtensionPlan extensionPlan;
@property (nonatomic, copy, nullable) PXRPortableExtensionInstall extensionInstall;
@property (nonatomic, copy, nullable) PXRPortableExtensionActivate extensionActivate;
@property (nonatomic, copy, nullable) PXRPortableExtensionCleanup extensionCleanup;
@property (nonatomic, copy, nullable) PXRPortableMCPFactory mcpServer;

@end

@interface PXRPortableSharedOptions : NSObject

@property (nonatomic) NSInteger maxStepsCeiling;
@property (nonatomic) BOOL hostAllowNoPolicy;

@end

@interface PXRPortableSharedDiagnostic : NSObject

@property (nonatomic, copy, readonly) NSString *stage;
@property (nonatomic, copy, readonly) NSString *code;
@property (nonatomic, copy, readonly) NSString *path;

+ (instancetype)diagnosticWithStage:(NSString *)stage
                               code:(NSString *)code
                               path:(NSString *)path;

@end

@interface PXRPortableSharedResult : NSObject

@property (nonatomic, strong, nullable)
    NSMutableDictionary<NSString *, id> *options;
@property (nonatomic, copy) NSArray<NSString *> *extensions;
@property (nonatomic, copy) NSArray<NSString *> *skippedExtensions;
@property (nonatomic, copy) NSArray<NSString *> *mcpServers;
@property (nonatomic, copy) NSArray<NSString *> *skippedMcpServers;
@property (nonatomic, copy) NSArray<PXRPortableSharedDiagnostic *> *diagnostics;
@property (nonatomic, readonly, getter=isOk) BOOL ok;

@end

FOUNDATION_EXPORT NSArray<PXRPortableSharedDiagnostic *> *
    PXRPortableSharedValidateText(NSString *text, BOOL hostAllowNoPolicy);
FOUNDATION_EXPORT NSArray<PXRPortableSharedDiagnostic *> *
    PXRPortableSharedValidateData(NSData *data, BOOL hostAllowNoPolicy);
FOUNDATION_EXPORT PXRPortableSharedResult *PXRPortableSharedLoadData(
    NSData *data,
    PXRPortableSharedBindings * _Nullable bindings,
    PXRPortableSharedOptions * _Nullable options);
FOUNDATION_EXPORT PXRPortableSharedResult *PXRPortableSharedLoadText(
    NSString *text,
    PXRPortableSharedBindings * _Nullable bindings,
    PXRPortableSharedOptions * _Nullable options);

NS_ASSUME_NONNULL_END
