#import "PraxoLifecycle.h"
#import "PraxoCandidate.h"

@interface PXRLifecycle ()
@property (nonatomic, copy) NSString *runId;
@property (nonatomic, copy) PXRLifecycleObserver observer;
@property (nonatomic, strong) NSMutableDictionary *active;
@property (nonatomic, strong) NSMutableArray *order;
@end

@implementation PXRLifecycle
- (instancetype)initWithObserver:(PXRLifecycleObserver)observer {
    if ((self = [super init])) {
        _observer = [observer copy];
        _active = [NSMutableDictionary dictionary];
        _order = [NSMutableArray array];
        _runId = [[[NSUUID UUID] UUIDString] lowercaseString];
        [self begin:@"agent.run" parent:nil];
    }
    return self;
}
- (void)notify:(NSDictionary *)record {
    @try { if (self.observer) self.observer([record copy]); }
    @catch (NSException *exception) {}
}
- (NSString *)begin:(NSString *)name parent:(NSString *)parent {
    NSString *identifier = [name isEqual:@"agent.run"] ? self.runId :
        [[[NSUUID UUID] UUIDString] lowercaseString];
    NSString *owner = parent ?: ([name isEqual:@"agent.run"] ? @"" : self.runId);
    NSDictionary *record = @{@"id": identifier, @"runId": self.runId,
        @"parentId": owner, @"name": name, @"phase": @"start",
        @"timeUnixNano": @((long long)([NSDate date].timeIntervalSince1970 * 1e9)),
        @"monotonic": @([NSProcessInfo processInfo].systemUptime)};
    self.active[identifier] = record;
    [self.order addObject:identifier];
    [self notify:record];
    return identifier;
}
- (void)end:(NSString *)identifier error:(NSError *)error {
    NSDictionary *start = self.active[identifier];
    if (!start) return;
    [self.active removeObjectForKey:identifier];
    [self.order removeObject:identifier];
    NSMutableDictionary *record = [start mutableCopy];
    record[@"phase"] = @"end";
    record[@"timeUnixNano"] = @((long long)([NSDate date].timeIntervalSince1970 * 1e9));
    record[@"duration"] = @(MAX(0, [NSProcessInfo processInfo].systemUptime -
        [start[@"monotonic"] doubleValue]));
    NSString *code = PXRCodeFromError(error) ?: @"";
    NSString *outcome = error ? @"failed" : @"completed";
    if ([code isEqual:@"AGENT_POLICY_DENIED"] || [code isEqual:@"AGENT_TOOL_NOT_ALLOWED"] ||
        [code isEqual:@"AGENT_APPROVAL_DENIED"]) outcome = @"policy-denied";
    if ([code isEqual:@"AGENT_CANCELLED"]) outcome = @"cancelled";
    if ([code isEqual:@"AGENT_DEADLINE_EXCEEDED"]) outcome = @"timeout";
    record[@"outcome"] = outcome;
    NSDictionary *labels = error ? PXRExecutionProjection(error) : @{};
    record[@"labels"] = PXRCandidateMetricLabels(@{
        @"code": labels[@"code"] ?: @"EXECUTION_INTERNAL",
        @"category": labels[@"category"] ?: @"internal",
        @"operation": labels[@"operation"] ?: @"run.execute"}, NULL) ?: @{};
    [self notify:record];
}
- (void)finish:(NSError *)error {
    for (NSString *identifier in [[self.order reverseObjectEnumerator] allObjects])
        [self end:identifier error:error];
}
@end
