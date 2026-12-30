#import "PraxoCore.h"
#import "PraxoCorrelationInternal.h"

@interface PXRExecutionCorrelation ()
@property (nonatomic, copy, readwrite) NSString *runId;
@property (nonatomic, copy, readwrite) NSString *rootRunId;
@property (nonatomic, copy, readwrite) NSString *parentRunId;
@property (nonatomic, copy, readwrite) NSString *sessionId;
- (instancetype)initWithRunId:(NSString *)runId
                    rootRunId:(NSString *)rootRunId
                  parentRunId:(NSString *)parentRunId
                    sessionId:(NSString *)sessionId;
@end

@implementation PXRExecutionCorrelation
- (instancetype)initWithRunId:(NSString *)runId
                    rootRunId:(NSString *)rootRunId
                  parentRunId:(NSString *)parentRunId
                    sessionId:(NSString *)sessionId {
    self = [super init];
    if (self != nil) {
        _runId = [runId copy];
        _rootRunId = [rootRunId copy];
        _parentRunId = [parentRunId copy];
        _sessionId = [sessionId copy];
    }
    return self;
}
@end

static NSString *const PXRCorrelationStackKey =
    @"com.axisvela.praxo.execution.correlation";

static NSMutableArray<PXRExecutionCorrelation *> *PXRCorrelationStack(void) {
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSMutableArray *stack = local[PXRCorrelationStackKey];
    if (![stack isKindOfClass:[NSMutableArray class]]) {
        stack = [NSMutableArray array];
        local[PXRCorrelationStackKey] = stack;
    }
    return stack;
}

PXRExecutionCorrelation * _Nullable PXRExecutionCorrelationCurrent(void) {
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSArray *stack = local[PXRCorrelationStackKey];
    if (![stack isKindOfClass:[NSArray class]] || stack.count == 0) {
        return nil;
    }
    id value = stack.lastObject;
    return [value isKindOfClass:[PXRExecutionCorrelation class]] ? value : nil;
}

void PXRExecutionCorrelationEnter(NSString *runId, NSString *sessionId) {
    PXRExecutionCorrelation *parent = PXRExecutionCorrelationCurrent();
    NSString *rootRunId =
        parent != nil && parent.rootRunId.length > 0 ? parent.rootRunId : runId;
    PXRExecutionCorrelation *correlation =
        [[PXRExecutionCorrelation alloc] initWithRunId:runId
                                               rootRunId:rootRunId
                                             parentRunId:parent != nil ? parent.runId : @""
                                               sessionId:sessionId];
    [PXRCorrelationStack() addObject:correlation];
}

void PXRExecutionCorrelationLeave(void) {
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSMutableArray *stack = local[PXRCorrelationStackKey];
    if ([stack isKindOfClass:[NSMutableArray class]] && stack.count > 0) {
        [stack removeLastObject];
        if (stack.count == 0) {
            [local removeObjectForKey:PXRCorrelationStackKey];
        }
    }
}
