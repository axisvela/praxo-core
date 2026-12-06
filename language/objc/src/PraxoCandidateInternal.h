#import "PraxoCandidate.h"

NS_ASSUME_NONNULL_BEGIN

@interface PXRCandidateConfig : NSObject
@property (nonatomic, copy) PXRModelGenerate model;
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
@property (nonatomic, assign) BOOL streamingSupported;
@end

@interface PXRCandidateRunner ()
- (BOOL)authorize:(PXRCandidateConfig *)config
           action:(NSDictionary<NSString *, id> *)action
            error:(NSError **)error;
- (BOOL)emit:(PXRCandidateConfig *)config
       event:(NSDictionary<NSString *, id> *)event
       error:(NSError **)error;
- (NSDictionary *)fail:(PXRCandidateConfig *)config
             sessionId:(NSString *)sessionId
                 runId:(NSString *)runId
                 error:(NSError *)failure
                target:(NSError **)error;
@end

@interface PXRCandidateRunner (Execution)
- (NSDictionary *)execute:(PXRCandidateConfig *)config
                  session:(NSDictionary<NSString *, id> *)session
                   prompt:(NSString *)prompt
                    error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
