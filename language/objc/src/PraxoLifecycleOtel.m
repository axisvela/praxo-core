#import "PraxoLifecycleOtel.h"
#import "PraxoCorrelation.h"
#import "PraxoCandidate.h"
#import "PraxoJSON.h"

static NSString *PXRHex(NSString *identifier) {
    return [[identifier stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
}
static NSDictionary *PXRAttribute(NSString *key, NSString *value) {
    return @{@"key": key, @"value": @{@"stringValue": value}};
}

@interface PXRLifecycleOtel ()
@property (nonatomic, copy) NSString *endpoint;
@property (nonatomic, copy) NSString *serviceName;
@property (nonatomic, assign) NSUInteger capacity;
@property (nonatomic, assign) NSUInteger dropped;
@property (nonatomic, assign) BOOL includeIds;
@property (nonatomic, copy) NSDictionary *observation;
@property (nonatomic, copy) NSArray *links;
@property (nonatomic, copy) PXROtelTransport transport;
@property (nonatomic, strong) NSMutableArray *queue;
@end

@implementation PXRLifecycleOtel
- (instancetype)initWithEndpoint:(NSString *)endpoint serviceName:(NSString *)serviceName
    capacity:(NSUInteger)capacity includeCorrelationIds:(BOOL)includeCorrelationIds
    observation:(NSDictionary *)observation links:(NSArray<NSDictionary *> *)links
    transport:(PXROtelTransport)transport error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!capacity || capacity > 4096 || !transport || links.count > 16 ||
        !url.host.length || ![@[@"http", @"https"] containsObject:url.scheme]) {
        if (error) *error = PXRCoreError(@"OTEL_CONFIG", @"invalid lifecycle exporter configuration");
        return nil;
    }
    if (observation) {
        _observation = PXRCorrelationDecodeObservation(observation, error);
        if (!_observation) return nil;
    }
    NSMutableArray *validated = [NSMutableArray array];
    for (NSDictionary *link in links) {
        NSDictionary *decoded = PXRCorrelationDecodeObservation(link, error);
        if (!decoded) return nil;
        NSMutableDictionary *safe = [@{@"traceId": decoded[@"traceId"],
            @"spanId": decoded[@"spanId"]} mutableCopy];
        if ([decoded[@"tracestate"] isKindOfClass:[NSString class]])
            safe[@"traceState"] = decoded[@"tracestate"];
        [validated addObject:safe];
    }
    _links = [validated copy];
    _endpoint = [endpoint copy];
    _serviceName = serviceName.length ? [serviceName copy] : @"praxo-core";
    _capacity = capacity;
    _includeIds = includeCorrelationIds;
    _transport = [transport copy];
    _queue = [NSMutableArray array];
    return self;
}
- (PXRLifecycleObserver)observer {
    return ^(NSDictionary *record) {
        if (![record[@"phase"] isEqual:@"end"]) return;
        @synchronized (self) {
            if (self.queue.count >= self.capacity) { self.dropped++; return; }
            [self.queue addObject:[record copy]];
        }
    };
}
- (NSUInteger)pending {
    @synchronized (self) { return self.queue.count; }
}
- (NSDictionary *)payload:(NSDictionary *)record {
    NSString *name = record[@"name"];
    BOOL run = [name isEqual:@"agent.run"];
    NSString *trace = self.observation[@"traceId"] ?: PXRHex(record[@"runId"]);
    NSString *span = [PXRHex(record[@"id"]) substringToIndex:16];
    NSString *parent = run ? (self.observation[@"spanId"] ?: @"") :
        [PXRHex(record[@"parentId"]) substringToIndex:16];
    NSMutableArray *attributes = [NSMutableArray arrayWithObject:
        PXRAttribute(@"praxo.outcome", record[@"outcome"])];
    NSDictionary *labels = record[@"labels"];
    for (NSString *key in @[@"code", @"category", @"operation"])
        if (labels[key]) [attributes addObject:PXRAttribute(key, labels[key])];
    if (self.includeIds) {
        [attributes addObject:PXRAttribute(@"praxo.run.id", record[@"runId"])];
        [attributes addObject:PXRAttribute(@"praxo.execution.id", record[@"id"])];
    }
    NSString *outcome = record[@"outcome"];
    NSInteger status = [outcome isEqual:@"completed"] ? 1 :
        ([@[@"failed", @"timeout"] containsObject:outcome] ? 2 : 0);
    long long end = [record[@"timeUnixNano"] longLongValue];
    double duration = MAX(0, [record[@"duration"] doubleValue]);
    NSString *stamp = [NSString stringWithFormat:@"%lld", end];
    NSMutableDictionary *entry = [@{@"traceId": trace, @"spanId": span,
        @"name": name, @"kind": @1, @"parentSpanId": parent,
        @"startTimeUnixNano": [NSString stringWithFormat:@"%lld", end - (long long)(duration * 1e9)],
        @"endTimeUnixNano": stamp, @"attributes": attributes,
        @"status": @{@"code": @(status)}, @"links": run ? self.links : @[]} mutableCopy];
    if ([self.observation[@"tracestate"] isKindOfClass:[NSString class]])
        entry[@"traceState"] = self.observation[@"tracestate"];
    NSDictionary *resource = @{@"attributes": @[PXRAttribute(@"service.name", self.serviceName)]};
    NSMutableArray *metrics = [NSMutableArray array];
    NSArray *metricAttributes = @[];
    if (labels.count) {
        NSMutableArray *bounded = [NSMutableArray array];
        for (NSString *key in @[@"code", @"category", @"operation"])
            if (labels[key]) [bounded addObject:PXRAttribute(key, labels[key])];
        metricAttributes = bounded;
    }
    if (run || [name hasSuffix:@".attempt"]) {
        NSDictionary *point = @{@"attributes": metricAttributes, @"timeUnixNano": stamp, @"asInt": @"1"};
        [metrics addObject:@{@"name": run ? @"praxo.execution.runs" : @"praxo.execution.attempts",
            @"sum": @{@"dataPoints": @[point], @"aggregationTemporality": @1, @"isMonotonic": @YES}}];
    }
    if (run) {
        NSDictionary *point = @{@"attributes": metricAttributes, @"timeUnixNano": stamp,
            @"count": @"1", @"sum": @(duration), @"bucketCounts": @[@"1"], @"explicitBounds": @[]};
        [metrics addObject:@{@"name": @"praxo.execution.run.duration", @"unit": @"s",
            @"histogram": @{@"dataPoints": @[point], @"aggregationTemporality": @1}}];
    }
    return @{@"resourceSpans": @[@{@"resource": resource,
        @"scopeSpans": @[@{@"scope": @{@"name": @"praxo-core"}, @"spans": @[entry]}]}],
        @"resourceMetrics": @[@{@"resource": resource,
        @"scopeMetrics": @[@{@"scope": @{@"name": @"praxo-core"}, @"metrics": metrics}]}]};
}
- (BOOL)flush:(NSError **)error {
    NSArray *batch;
    @synchronized (self) {
        batch = [self.queue copy];
        [self.queue removeAllObjects];
    }
    BOOL ok = YES;
    for (NSDictionary *record in batch) {
        NSDictionary *payload = [self payload:record];
        for (NSString *kind in @[@"resourceSpans", @"resourceMetrics"]) {
            NSString *suffix = [kind isEqual:@"resourceSpans"] ? @"/v1/traces" : @"/v1/metrics";
            NSData *body = [PXRJSONText(@{kind: payload[kind]}, NULL) dataUsingEncoding:NSUTF8StringEncoding];
            NSError *failure = nil;
            NSDictionary *response = nil;
            @try {
                response = self.transport(@"POST", [self.endpoint stringByAppendingString:suffix],
                    @{@"content-type": @"application/json"}, body, &failure);
            } @catch (NSException *exception) {}
            NSInteger status = [response[@"status"] integerValue];
            if (status < 200 || status >= 300) {
                ok = NO;
                if (error && !*error) *error = PXRCoreError(@"OTEL_HTTP", @"lifecycle export failed");
            }
        }
    }
    return ok;
}
@end
