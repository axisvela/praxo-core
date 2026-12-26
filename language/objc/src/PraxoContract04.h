#import <Foundation/Foundation.h>

#import "PraxoCore.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const PXRContract04SpecVersion;
FOUNDATION_EXPORT NSString *const PXRContract04SDKVersion;
FOUNDATION_EXPORT NSString *const PXRContract04DelegationOutcomeKey;
FOUNDATION_EXPORT NSString *const PXRContract04SourceFileKey;

@interface PXRContract04Diagnostic : NSObject
@property (nonatomic, copy, readonly) NSString *stage;
@property (nonatomic, copy, readonly) NSString *code;
@property (nonatomic, copy, readonly) NSString *path;
- (instancetype)initWithStage:(NSString *)stage
                         code:(NSString *)code
                         path:(NSString *)path;
@end

@interface PXRContract04Options : NSObject
@property (nonatomic, assign) BOOL hostAllowNoPolicy;
@property (nonatomic, assign) NSInteger maxStepsCeiling;
@property (nonatomic, assign) NSInteger openTimeoutMs;
@property (nonatomic, assign) NSInteger cleanupTimeoutMs;
+ (instancetype)options;
@end

@interface PXRContract04ModelBinding : NSObject
@property (nonatomic, copy) NSDictionary<NSString *, id> * _Nullable (^generate)(
    NSArray<NSDictionary<NSString *, id> *> *messages,
    NSArray<NSDictionary<NSString *, id> *> *tools);
@end

@interface PXRContract04ToolBinding : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) id _Nullable (^invoke)(
    NSDictionary<NSString *, id> *arguments);
@end

@interface PXRContract04PolicyBinding : NSObject
@property (nonatomic, copy) NSString * _Nullable (^authorize)(
    NSString *kind,
    NSString *sessionId,
    NSString * _Nullable toolName,
    NSDictionary<NSString *, id> *arguments);
@end

@interface PXRContract04MCPBinding : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *binding;
@property (nonatomic, copy) NSArray<NSString *> *capabilities;
@property (nonatomic, assign) BOOL owned;
@end

@interface PXRContract04ExtensionPlan : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *version;
@property (nonatomic, copy, readonly) NSString *digest;
- (instancetype)initWithIdentifier:(NSString *)identifier
                           version:(NSString *)version
                            digest:(NSString *)digest;
@end

@interface PXRContract04Host : NSObject
@property (nonatomic, copy) NSArray<NSString *> *capabilities;
@property (nonatomic, copy, nullable) PXRContract04ModelBinding * _Nullable (^bindModel)(
    NSString *adapter, NSString *model, NSDictionary<NSString *, id> *hints);
@property (nonatomic, copy, nullable) PXRContract04ToolBinding * _Nullable (^bindTool)(
    NSString *name, NSString *binding);
@property (nonatomic, copy, nullable) PXRContract04PolicyBinding * _Nullable (^bindPolicy)(
    NSString *binding);
@property (nonatomic, copy, nullable) PXRContract04MCPBinding * _Nullable (^mcpServer)(
    NSString *identifier, NSString *binding);
@property (nonatomic, copy, nullable) id _Nullable (^openTransport)(
    NSString *identifier, NSString *binding);
@property (nonatomic, copy, nullable) BOOL (^closeTransport)(id resource);
@property (nonatomic, copy, nullable) BOOL (^extensionSupported)(NSString *identifier);
@property (nonatomic, copy, nullable) PXRContract04ExtensionPlan * _Nullable (^extensionPlan)(
    NSString *identifier, NSDictionary<NSString *, id> *config);
@property (nonatomic, copy, nullable) BOOL (^extensionVerify)(
    PXRContract04ExtensionPlan *plan);
@property (nonatomic, copy, nullable) id _Nullable (^extensionInstall)(
    PXRContract04ExtensionPlan *plan);
@property (nonatomic, copy, nullable) BOOL (^extensionActivate)(
    PXRContract04ExtensionPlan *plan, id installed);
@property (nonatomic, copy, nullable) BOOL (^extensionCleanup)(
    PXRContract04ExtensionPlan *plan, id installed);
- (instancetype)init;
@end

@interface PXRContract04Report : NSObject
@property (nonatomic, copy, readonly) NSString *revision;
@property (nonatomic, copy, readonly) NSArray<NSString *> *mcpServers;
@property (nonatomic, copy, readonly) NSArray<NSString *> *skippedMcpServers;
@property (nonatomic, copy, readonly) NSArray<NSString *> *extensions;
@property (nonatomic, copy, readonly) NSArray<NSString *> *skippedExtensions;
- (instancetype)initWithRevision:(NSString *)revision
                       mcpServers:(NSArray<NSString *> *)mcpServers
                 skippedMcpServers:(NSArray<NSString *> *)skippedMcpServers
                      extensions:(NSArray<NSString *> *)extensions
                skippedExtensions:(NSArray<NSString *> *)skippedExtensions;
@end

@interface PXRContract04Assembly : NSObject
@property (nonatomic, readonly, getter=isReleased) BOOL released;
- (PXRContract04Report *)report;
- (BOOL)releaseWithDiagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics;
- (nullable NSString *)runSessionId:(NSString *)sessionId
                             prompt:(NSString *)prompt
                              error:(NSError **)error;
- (nullable NSDictionary<NSString *, id> *)runObjcAgentSession:(NSString *)sessionId
                                                        prompt:(NSString *)prompt
                                                         error:(NSError **)error;
- (nullable NSArray<NSString *> *)frozenToolNames;
+ (NSString *)sourceFileOrigin;
@end

@interface PXRContract04Config : NSObject
+ (BOOL)validateData:(NSData *)data
   hostAllowNoPolicy:(BOOL)hostAllowNoPolicy
         diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics;
+ (BOOL)validateText:(NSString *)text
   hostAllowNoPolicy:(BOOL)hostAllowNoPolicy
         diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics;
+ (nullable PXRContract04Assembly *)assembleData:(NSData *)data
                                            host:(PXRContract04Host *)host
                                         options:(nullable PXRContract04Options *)options
                                     diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics;
+ (nullable PXRContract04Assembly *)assembleText:(NSString *)text
                                             host:(PXRContract04Host *)host
                                          options:(nullable PXRContract04Options *)options
                                      diagnostics:(NSArray<PXRContract04Diagnostic *> * _Nullable * _Nullable)diagnostics;
+ (NSString *)sourceFileOrigin;
@end

@interface PXRContract04DelegationNode : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, assign, readonly) NSInteger depth;
@property (nonatomic, copy, readonly) NSArray<NSString *> *tools;
@property (nonatomic, copy, readonly) NSArray<NSString *> *delegable;
@property (nonatomic, copy, readonly, nullable) NSString *parentIdentifier;
@property (nonatomic, assign, readonly, getter=isCancelled) BOOL cancelled;
@end

@interface PXRContract04DelegationCall : NSObject
@property (nonatomic, copy, readonly, nullable) NSString *reservationKey;
- (NSString *)dispatchCall;
- (NSString *)releaseReservation;
@end

@interface PXRContract04DelegationManager : NSObject
@property (nonatomic, readonly) PXRContract04DelegationNode *rootNode;
@property (nonatomic, readonly) NSInteger maxDepth;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *limits;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSNumber *> *consumed;
@property (nonatomic, readonly) NSInteger effects;
@property (nonatomic, readonly) NSInteger invokedEffects;
@property (nonatomic, copy, nullable) PXRModelGenerate model;
@property (nonatomic, copy, nullable) id _Nullable (^policy)(NSDictionary<NSString *, id> *action);

- (nullable instancetype)initWithRoot:(NSDictionary<NSString *, id> *)root
                               workers:(NSInteger)workers
                              capacity:(NSInteger)capacity
                                error:(NSError **)error;
- (nullable instancetype)initWithRoot:(NSDictionary<NSString *, id> *)root
                                error:(NSError **)error;

- (NSString *)applyStep:(NSDictionary<NSString *, id> *)step;
- (NSString *)authorizeNodeId:(NSString *)identifier
                          unit:(NSString *)unit
                          tool:(nullable NSString *)tool
                     arguments:(nullable NSDictionary<NSString *, id> *)arguments;
- (nullable PXRContract04DelegationCall *)reserveNodeId:(NSString *)identifier
                                                   unit:(NSString *)unit
                                                   tool:(nullable NSString *)tool
                                         reservationKey:(nullable NSString *)key
                                                  error:(NSError **)error;


- (void)setTool:(nullable NSDictionary<NSString *, id> *)tool forName:(NSString *)name;
- (void)setRootDeniedTools:(NSArray<NSString *> *)deniedTools;
- (nullable PXRContract04DelegationNode *)launchTaskWithParent:(PXRContract04DelegationNode *)parent
                                                           id:(nullable NSString *)identifier
                                                       prompt:(NSString *)prompt
                                                        tools:(nullable NSArray<NSString *> *)tools
                                                  deniedTools:(nullable NSArray<NSString *> *)deniedTools
                                                       policy:(nullable id _Nullable (^)(NSDictionary<NSString *, id> *action))policy
                                                        error:(NSError **)error;
- (nullable PXRContract04DelegationNode *)launchTaskFromPayload:(NSDictionary<NSString *, id> *)payload
                                                         parent:(PXRContract04DelegationNode *)parent
                                                          error:(NSError **)error;
- (nullable PXRContract04DelegationNode *)nodeForIdentifier:(NSString *)identifier;
- (NSDictionary<NSString *, id> *)waitForTask:(PXRContract04DelegationNode *)node
                                      timeout:(NSTimeInterval)timeout;
- (NSString *)cancelNode:(nullable PXRContract04DelegationNode *)node;
- (NSString *)cancelNodeId:(NSString *)identifier;
- (BOOL)closeWithTimeout:(NSTimeInterval)timeout;
- (NSInteger)queuedTaskCount;
- (NSString *)taskSourceFileOrigin;
+ (BOOL)parseStrictLimitsData:(NSData *)data
                      limits:(NSDictionary<NSString *, NSNumber *> * _Nullable * _Nullable)outLimits
                       error:(NSError **)error;
+ (nullable NSDictionary<NSString *, NSNumber *> *)parseStrictLimitsJSON:(NSData *)data
                                                                    error:(NSError **)error;
+ (NSString *)sourceFileOrigin;
@end

FOUNDATION_EXPORT NSString * _Nullable PXRContract04DeepJSONString(id value);
FOUNDATION_EXPORT id _Nullable PXRContract04DeepCopyJSON(id value);
FOUNDATION_EXPORT NSError *PXRContract04MakeError(NSString *code, NSString *message);

NS_ASSUME_NONNULL_END
