#import "PraxoContract04.h"

#include <praxo_config04.h>
#include <praxo_delegation04.h>

@class PXRContract04BridgeState;
@class PXRContract04DelegationTask;

@interface PXRContract04BridgeState : NSObject
@property (nonatomic, strong) PXRContract04Host *host;
@property (nonatomic, strong) NSRecursiveLock *lock;
@property (nonatomic, strong) NSMutableArray<NSValue *> *cStrings;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *resources;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *installedExtensions;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *closeResults;
@property (nonatomic, strong, nullable) PXRContract04ModelBinding *modelBinding;
@property (nonatomic, strong, nullable) PXRContract04PolicyBinding *policyBinding;
@property (nonatomic, strong) NSMutableDictionary<NSString *, PXRContract04ToolBinding *> *boundTools;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *toolTokens;
@property (nonatomic, assign) NSUInteger nextToken;
- (const char *)storeCString:(NSString *)text;
- (NSUInteger)storeResource:(id)resource;
- (id)resourceForToken:(void *)token;
- (NSUInteger)storeExtensionResource:(id)resource;
- (id)extensionResourceForToken:(void *)token;
- (void)freeCStringStorage;
@end

void *PXRContract04BridgeCreate(PXRContract04Host *host);
PXRContract04BridgeState *PXRContract04BridgeStateForContext(void *ctx);
void PXRContract04BridgeClearCStringStorage(void *ctx);
void PXRContract04BridgeDestroy(void *ctx);
void PXRContract04FillCHost(PXRContract04Host *host, PxConfig04Host *out, void *ctx);

@interface PXRContract04Assembly ()
@property (nonatomic, assign) PxConfig04Assembly *cAssembly;
@property (nonatomic, assign) PxArena *diagArena;
@property (nonatomic, assign) void *bridgeContext;
@property (nonatomic, assign) BOOL didRelease;
@property (nonatomic, strong, nullable) PXRContract04ModelBinding *objcModel;
@property (nonatomic, strong) NSMutableDictionary<NSString *, PXRContract04ToolBinding *> *objcTools;
@property (nonatomic, strong, nullable) PXRContract04PolicyBinding *objcPolicy;
@property (nonatomic, copy) NSArray<NSString *> *scopeNames;
@property (nonatomic, assign) NSInteger maxStepsBound;
@property (nonatomic, assign) BOOL policyRequired;
- (void)invalidateAndFreeCAssembly;
@end

@interface PXRContract04DelegationNode ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, assign, readwrite) NSInteger depth;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *tools;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *delegable;
@property (nonatomic, copy, readwrite, nullable) NSString *parentIdentifier;
@property (nonatomic, assign, readwrite, getter=isCancelled) BOOL cancelled;
@property (nonatomic, copy) NSArray<NSString *> *deniedTools;
@property (nonatomic, assign) BOOL policyError;
@property (nonatomic, copy) NSArray *policyChain;
@property (nonatomic, assign) PXRContract04DelegationManager *managerRef;
@property (nonatomic, strong) NSArray<NSDictionary<NSString *, id> *> *frozenTools;
@property (nonatomic, assign) PxDeleg04Node *cNode;
@end

@interface PXRContract04DelegationCall ()
@property (nonatomic, assign) PXRContract04DelegationManager *managerRef;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) PxDeleg04Call *cCall;
@end

@interface PXRContract04DelegationTask : NSObject
@property (nonatomic, strong) PXRContract04DelegationNode *node;
@property (nonatomic, copy) NSString *prompt;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy, nullable) NSString *output;
@property (nonatomic, copy, nullable) NSString *errorCode;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL finished;
@end

@interface PXRContract04DelegationManager ()
@property (nonatomic, strong) NSRecursiveLock *lock;
@property (nonatomic, strong) NSMutableDictionary<NSString *, PXRContract04DelegationNode *> *nodes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *limitsDict;
@property (nonatomic, assign) NSInteger maxDepthValue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *consumedDict;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *reservations;
@property (nonatomic, strong) NSMutableDictionary<NSString *, PXRContract04DelegationCall *> *reservationCalls;
@property (nonatomic, strong) NSMutableSet<NSString *> *usedReservationKeys;
@property (nonatomic, assign) NSInteger effectCount;
@property (nonatomic, assign) NSInteger invokedEffectCount;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *registeredTools;
@property (nonatomic, copy) NSArray<NSString *> *rootDeniedTools;
@property (nonatomic, assign) BOOL rootPolicyError;
@property (nonatomic, assign) NSInteger workersCount;
@property (nonatomic, assign) NSInteger queueCapacity;
@property (nonatomic, strong) NSMutableArray<PXRContract04DelegationTask *> *taskQueue;
@property (nonatomic, strong) NSMutableArray<PXRContract04DelegationTask *> *allTasks;
@property (nonatomic, strong) NSMutableArray<NSThread *> *workerThreads;
@property (nonatomic, assign) BOOL workersStarted;
@property (nonatomic, assign) BOOL closed;
@property (nonatomic, assign) NSUInteger nextTaskId;
@property (nonatomic, assign) PxDeleg04Manager *cManager;
@property (nonatomic, assign) PxDeleg04Node *cRoot;
@property (nonatomic, strong) NSMutableArray *policyContexts;
@property (nonatomic, strong) NSMutableArray<PXRContract04DelegationNode *> *allTaskNodes;
@property (nonatomic, strong) NSMutableSet<NSString *> *unfinishedTaskIds;
@property (nonatomic, strong) NSDictionary<NSString *, id> *rootConfig;
@property (nonatomic, copy) NSArray<NSString *> *rootTools;
@property (nonatomic, copy) NSArray<NSString *> *rootDelegable;
@property (nonatomic, assign) BOOL holdWorkers;

- (nullable PXRContract04DelegationNode *)createNodeLockedWithId:(nullable NSString *)identifier
                                                          parent:(PXRContract04DelegationNode *)parent
                                                           tools:(NSArray<NSString *> *)tools
                                                     deniedTools:(NSArray<NSString *> *)deniedTools
                                                    additionalPolicy:(nullable id _Nullable (^)(NSDictionary<NSString *, id> *action))additionalPolicy
                                                           errorOut:(NSString * _Nullable * _Nullable)errorOut;
- (NSString *)authorizeLockedNodeId:(NSString *)identifier
                               unit:(NSString *)unit
                               tool:(nullable NSString *)tool
                          arguments:(nullable NSDictionary<NSString *, id> *)arguments
                         runPolicies:(BOOL)runPolicies;
- (nullable PXRContract04DelegationCall *)reserveInternalNodeId:(NSString *)identifier
                                                           unit:(NSString *)unit
                                                           tool:(nullable NSString *)tool
                                                      arguments:(nullable NSDictionary<NSString *, id> *)arguments
                                                           key:(nullable NSString *)key
                                                          error:(NSError **)error;
- (NSString *)dispatchCallInternal:(PXRContract04DelegationCall *)call;
- (NSString *)releaseCallInternal:(PXRContract04DelegationCall *)call;
- (BOOL)reserveAndDebitForAgentNode:(PXRContract04DelegationNode *)node
                               unit:(NSString *)unit
                               tool:(nullable NSString *)tool
                             policy:(nullable id (^)(NSDictionary *action))policy
                              code:(NSString * _Nullable * _Nullable)outCode;
- (nullable NSString *)runNodePoliciesLocked:(PXRContract04DelegationNode *)node
                                        kind:(NSString *)kind
                                    toolName:(nullable NSString *)toolName
                                   arguments:(NSDictionary<NSString *, id> *)arguments
                                       error:(BOOL *)outPolicyError;
@end

@interface PXRContract04DelegationManager (AgentTasksInternal)
- (void)startWorkersIfNeededLocked;
- (void)workerMain;
- (void)executeTask:(PXRContract04DelegationTask *)task;
- (nullable NSString *)launchTaskNodeError:(PXRContract04DelegationNode **)outNode
                                   parent:(PXRContract04DelegationNode *)parent
                                      id:(nullable NSString *)identifier
                                  prompt:(NSString *)prompt
                                   tools:(nullable NSArray<NSString *> *)tools
                             deniedTools:(nullable NSArray<NSString *> *)deniedTools
                                  policy:(nullable id _Nullable (^)(NSDictionary<NSString *, id> *action))policy
                                   error:(NSError **)error;
@end
