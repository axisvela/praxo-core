#import "PraxoCandidate.h"

NS_ASSUME_NONNULL_BEGIN
NSDictionary *PXRTaskEndData(NSDictionary *prepared, NSDictionary * _Nullable outcome,
    NSError * _Nullable executionError);

@interface PXRCandidateConfig : NSObject
@property (nonatomic, copy) PXRModelGenerate model;
@property (nonatomic, strong, nullable) PXRLifecycle *lifecycle;
@property (nonatomic, copy, nullable) NSString *modelAction;
@property (nonatomic, copy, nullable) NSString *toolAction;
@property (nonatomic, strong, nullable) id policy;
@property (nonatomic, copy, nullable) PXREventSink events;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary<NSString *, id> *> *toolsByName;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *specs;
@property (nonatomic, copy) NSArray<NSString *> *scope;
@property (nonatomic, copy) NSString *systemPrompt;
@property (nonatomic, assign) NSInteger maxSteps;
@property (nonatomic, assign) NSInteger maxTokens;
@property (nonatomic, assign) NSInteger modelCallLimit;
@property (nonatomic, assign) NSInteger toolCallLimit;
@property (nonatomic, assign) BOOL pii;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *structuredOutput;
@property (nonatomic, copy) NSArray<NSString *> *interruptOn;
@property (nonatomic, copy) NSArray<id> *middleware;
@property (nonatomic, strong, nullable) id onInterruptDecision;
@property (nonatomic, strong, nullable) id onInterrupt;
@property (nonatomic, strong, nullable) NSMutableSet<NSString *> *selection;
@property (nonatomic, copy, nullable) void (^onDelta)(id _Nullable delta);
@property (nonatomic, copy, nullable) PXRStreamHandler onStream;
@property (nonatomic, assign) BOOL streamingSupported;
@property (nonatomic, copy, nullable) NSArray<PXRModelMiddleware> *modelMiddleware;
@property (nonatomic, assign) NSInteger maxParallelTools;
@property (nonatomic, copy, nullable) BOOL (^cancellation)(void);
@property (nonatomic, copy, nullable) PXRExecutionAfterRun afterRun;
@property (nonatomic, copy, nullable) PXRToolResultObserver onToolResult;
@property (nonatomic, copy, nullable) NSNumber *deadlineMs;
@property (nonatomic, strong, nullable) id<PXROutcomeLedger> outcomeLedger;
@property (nonatomic, assign) BOOL afterRunInvoked;
@property (nonatomic, strong, nullable) NSMutableDictionary<NSString *, id> *limitRef;
@end

@interface PXRCandidateRunner ()
- (BOOL)authorize:(PXRCandidateConfig *)config
           action:(NSDictionary<NSString *, id> *)action
            error:(NSError **)error;
- (BOOL)emit:(PXRCandidateConfig *)config
       event:(NSDictionary<NSString *, id> *)event
       error:(NSError **)error;
- (BOOL)emitStream:(PXRCandidateConfig *)config
             runId:(NSString *)runId
         sessionId:(NSString *)sessionId
              kind:(NSString *)kind
              step:(NSInteger)step
              data:(id)data
             error:(NSError **)error;
- (NSDictionary *)fail:(PXRCandidateConfig *)config
             sessionId:(NSString *)sessionId
                 runId:(NSString *)runId
                 error:(NSError *)failure
                target:(NSError **)error;
- (NSError *)invokeAfterRun:(PXRCandidateConfig *)config
                     result:(NSDictionary<NSString *, id> * _Nullable)result
                      error:(NSError * _Nullable)error;
- (BOOL)isCancelled:(PXRCandidateConfig *)config;
- (NSError *)recordOutcome:(PXRCandidateConfig *)config
                     runId:(NSString *)runId
                 sessionId:(NSString *)sessionId
                     state:(NSString *)state
                    reason:(NSString *)reason;
- (void)recordFailureOutcome:(PXRCandidateConfig *)config
                       runId:(NSString *)runId
                   sessionId:(NSString *)sessionId
                       error:(NSError *)failure;
@end

@interface PXRCandidateRunner (Execution)
- (NSDictionary *)execute:(PXRCandidateConfig *)config
                  session:(NSDictionary<NSString *, id> *)session
                   prompt:(NSString *)prompt
                    error:(NSError **)error;
@end

@interface PXRCandidateRunner (Lifecycle)
- (NSDictionary * _Nullable)prepareTool:(PXRCandidateConfig *)config
                                   call:(NSDictionary<NSString *, id> *)call
                                  runId:(NSString *)runId
                              sessionId:(NSString *)sessionId
                                   step:(NSInteger)step
                                  error:(NSError **)error;
- (NSDictionary * _Nullable)runPreparedTool:(PXRCandidateConfig *)config
                                    prepared:(NSDictionary<NSString *, id> *)prepared
                                       error:(NSError **)error;
@end

@interface PXRCandidateRunner (Tools)
- (NSDictionary * _Nullable)invokeTools:(PXRCandidateConfig *)config
                                  calls:(NSArray<NSDictionary<NSString *, id> *> *)calls
                                  runId:(NSString *)runId
                              sessionId:(NSString *)sessionId
                                   step:(NSInteger)step
                           baseMessages:(NSInteger)baseMessages
                                  error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
