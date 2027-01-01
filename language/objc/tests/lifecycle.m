#import "PraxoCandidate.h"
#import "PraxoLifecycleOtel.h"
#import "PraxoJSON.h"

static NSDictionary *PXRLifeRun(PXRCandidateOptions *options, NSError **error) {
    return [[[PXRCandidateRunner alloc] initWithOptions:options]
        runSession:PXRSessionCreate(@"private-session", @[]) prompt:@"private-prompt" error:error];
}
static NSUInteger PXRLifeCount(NSArray *records, NSString *name) {
    NSUInteger count = 0;
    for (NSDictionary *record in records)
        if ([record[@"name"] isEqual:name] && [record[@"phase"] isEqual:@"end"]) count++;
    return count;
}
void runLifecycleTests(void (*check)(BOOL, NSString *)) {
    NSMutableArray *records = [NSMutableArray array];
    PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            *response = PXRResponseCreate(PXRMessageAssistant(@"private-output", @[]), PXRUsageCreate(0, 0));
            return YES;
        }];
    options.allowWithoutPolicy = YES;
    options.allowAllRegisteredTools = YES;
    options.lifecycleObserver = ^(NSDictionary *record) { [records addObject:record]; };
    NSError *error = nil;
    check(PXRLifeRun(options, &error) != nil, @"lifecycle successful native run");
    check(PXRLifeCount(records, @"agent.run") == 1 &&
        PXRLifeCount(records, @"model.generate") == 1 &&
        PXRLifeCount(records, @"model.attempt") == 1, @"lifecycle balanced native model spans");
    NSString *text = PXRJSONText(records, NULL);
    check([text rangeOfString:@"private-"].location == NSNotFound, @"lifecycle payload privacy");
    [records removeAllObjects];
    options.legacyOptions[@"policy"] = ^id(NSDictionary *action) { return PXRDecisionCreate(NO, @"private-denial"); };
    error = nil;
    check(!PXRLifeRun(options, &error), @"lifecycle denial fails");
    check(PXRLifeCount(records, @"model.attempt") == 0 &&
        PXRLifeCount(records, @"policy.evaluate") == 1 &&
        [records.lastObject[@"outcome"] isEqual:@"policy-denied"], @"denial has no attempt");
    [options.legacyOptions removeObjectForKey:@"policy"];
    options.modelMiddleware = @[^BOOL(NSString *kind, NSDictionary *request, id delta,
        PXRModelHandler next, NSDictionary **response, NSError **failure) {
            next(kind, request, delta, response, failure);
            return next(kind, request, delta, response, failure);
        }];
    [records removeAllObjects];
    error = nil;
    check(PXRLifeRun(options, &error) != nil && PXRLifeCount(records, @"model.attempt") == 2 &&
        PXRLifeCount(records, @"model.generate") == 1, @"middleware retries counted independently");
    options.modelMiddleware = nil;
    options.cancellation = ^BOOL { return YES; };
    [records removeAllObjects];
    check(!PXRLifeRun(options, &error) &&
        [records.lastObject[@"outcome"] isEqual:@"cancelled"] &&
        PXRLifeCount(records, @"model.attempt") == 0, @"bounded cancellation without attempt");
    options.cancellation = nil;
    options.lifecycleObserver = ^(NSDictionary *record) {
        @throw [NSException exceptionWithName:@"observer" reason:@"private" userInfo:nil];
    };
    check(PXRLifeRun(options, &error) != nil, @"observer exceptions isolated");
    NSMutableArray *requests = [NSMutableArray array];
    PXROtelTransport transport = ^NSDictionary *(NSString *method, NSString *url,
        NSDictionary *headers, NSData *body, NSError **failure) {
            id parsed = nil;
            PXRParseJSONText([[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding], &parsed, NULL);
            [requests addObject:parsed];
            return @{@"status": @200};
        };
    NSDictionary *observation = @{@"traceparent": @"00-12345678901234567890123456789012-1234567890123456-01"};
    PXRLifecycleOtel *exporter = [[PXRLifecycleOtel alloc] initWithEndpoint:@"http://localhost:4318"
        serviceName:@"test" capacity:20 includeCorrelationIds:NO observation:observation
        links:@[observation] transport:transport error:&error];
    options.lifecycleObserver = [exporter observer];
    check(PXRLifeRun(options, &error) != nil && requests.count == 0 && exporter.pending == 4,
        @"export queues without network");
    check([exporter flush:&error] && exporter.pending == 0, @"explicit flush drains bounded queue");
    NSMutableDictionary *spans = [NSMutableDictionary dictionary];
    for (NSDictionary *request in requests) {
        NSDictionary *span = request[@"resourceSpans"][0][@"scopeSpans"][0][@"spans"][0];
        if (span) spans[span[@"name"]] = span;
    }
    check([spans[@"agent.run"][@"parentSpanId"] isEqual:@"1234567890123456"] &&
        [spans[@"model.generate"][@"parentSpanId"] isEqual:spans[@"agent.run"][@"spanId"]] &&
        [spans[@"model.attempt"][@"parentSpanId"] isEqual:spans[@"model.generate"][@"spanId"]],
        @"OTLP real parent hierarchy");
    check([spans[@"agent.run"][@"links"] count] == 1 &&
        [PXRJSONText(requests, NULL) rangeOfString:@"praxo.run.id"].location == NSNotFound,
        @"OTLP links and ID privacy");
    PXRLifecycleOtel *small = [[PXRLifecycleOtel alloc] initWithEndpoint:@"http://localhost:4318"
        serviceName:@"test" capacity:1 includeCorrelationIds:YES observation:nil
        links:@[] transport:transport error:&error];
    options.lifecycleObserver = [small observer];
    PXRLifeRun(options, &error);
    check(small.pending == 1 && small.dropped == 3, @"bounded queue drops overflow");
    [requests removeAllObjects];
    [small flush:&error];
    check([PXRJSONText(requests, NULL) rangeOfString:@"praxo.run.id"].location != NSNotFound,
        @"ID opt-in exports identifiers");
    error = nil;
    check(![[PXRLifecycleOtel alloc] initWithEndpoint:@"http://localhost"
        serviceName:@"test" capacity:1 includeCorrelationIds:NO
        observation:@{@"traceparent": @"00-ABC45678901234567890123456789012-1234567890123456-01"}
        links:@[] transport:transport error:&error], @"strict uppercase traceparent rejected");
}
