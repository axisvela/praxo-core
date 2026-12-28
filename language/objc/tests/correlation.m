#import <Foundation/Foundation.h>
#import "PraxoCore.h"
#import "PraxoCandidate.h"

static BOOL PXRSameExecutionCorrelation(PXRExecutionCorrelation *seen,
                                        NSString *runId,
                                        NSString *rootRunId,
                                        NSString *parentRunId,
                                        NSString *sessionId) {
    return seen != nil &&
        [seen.runId isEqualToString:runId] &&
        [seen.rootRunId isEqualToString:rootRunId] &&
        [seen.parentRunId isEqualToString:parentRunId] &&
        [seen.sessionId isEqualToString:sessionId];
}

@interface PXRCorrelationConcurrencyState : NSObject
@property (nonatomic, strong) NSCondition *condition;
@property (nonatomic, assign) NSInteger entered;
@property (nonatomic, assign) NSInteger finished;
@property (nonatomic, assign) BOOL released;
@end

@implementation PXRCorrelationConcurrencyState
@end

@interface PXRCorrelationThreadProbe : NSObject
@property (nonatomic, assign) NSInteger index;
@property (nonatomic, copy) NSString *sessionId;
@property (nonatomic, strong) PXRCorrelationConcurrencyState *state;
@property (nonatomic, strong) PXRExecutionCorrelation *seen;
@property (nonatomic, copy) NSString *runId;
- (void)runThread:(id)ignored;
@end

@implementation PXRCorrelationThreadProbe
- (void)runThread:(id)ignored {
    (void)ignored;
    NSMutableDictionary *options = PXRAgentOptionsCreate(
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **error) {
            (void)request;
            (void)error;
            NSCondition *condition = self.state.condition;
            [condition lock];
            self.seen = PXRExecutionCorrelationCurrent();
            self.state.entered += 1;
            [condition broadcast];
            while (!self.state.released) {
                [condition wait];
            }
            [condition unlock];
            if (response != NULL) {
                *response = PXRResponseCreate(PXRMessageAssistant(@"done", @[]),
                                              PXRUsageCreate(0, 0));
            }
            return YES;
        });
    NSDictionary *result = PXRAgentRun(
        options, PXRSessionCreate(self.sessionId, @[]), @"go", NULL);
    self.runId = result[@"runId"];
    NSCondition *condition = self.state.condition;
    [condition lock];
    self.state.finished += 1;
    [condition broadcast];
    [condition unlock];
}
@end

void runCorrelationTests(void (*check)(BOOL, NSString *)) {
    NSMutableDictionary *options = PXRAgentOptionsCreate(PXRModelCreateStatic(@"ok"));
    options[@"sessionId"] = @"different-option";
    NSMutableArray *events = [NSMutableArray array];
    options[@"events"] = ^(NSDictionary *event) { [events addObject:event]; };
    NSMutableSet *ids = [NSMutableSet set];
    for (NSUInteger i = 0; i < 100; i++) {
        NSDictionary *result = PXRAgentRun(options, PXRSessionCreate(@"actual-session", @[]), @"hi", nil);
        NSString *runId = result[@"runId"];
        check(runId.length > 0 && ![ids containsObject:runId], @"successive runs have distinct IDs");
        if (runId != nil) [ids addObject:runId];
        NSArray *pair = [events subarrayWithRange:NSMakeRange(events.count - 2, 2)];
        for (NSDictionary *event in pair) {
            check([event[@"sessionId"] isEqualToString:@"actual-session"] &&
                  [event[@"runId"] isEqualToString:runId], @"success event correlation");
        }
    }
    [events removeAllObjects];
    NSDictionary *call = PXRToolCallCreate(@"call", @"echo", @{});
    options[@"model"] = PXRModelCreateScripted(@[
        PXRResponseCreate(PXRMessageAssistant(@"", @[call]), PXRUsageCreate(0, 0)),
        PXRResponseCreate(PXRMessageAssistant(@"ok", @[]), PXRUsageCreate(0, 0))
    ]);
    options[@"tools"] = @[PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **error) {
        return arguments;
    })];
    NSDictionary *toolResult = PXRAgentRun(options, PXRSessionCreate(@"tool-session", @[]), @"hi", nil);
    check(events.count == 3 && [events[1][@"type"] isEqualToString:@"tool.call"] &&
          [events[1][@"sessionId"] isEqualToString:@"tool-session"] &&
          [events[1][@"runId"] isEqualToString:toolResult[@"runId"]], @"tool event correlation");
    [events removeAllObjects];
    options[@"model"] = PXRModelCreateFailing();
    NSError *error = nil;
    check(PXRAgentRun(options, PXRSessionCreate(@"failure-session", @[]), @"hi", &error) == nil,
          @"failing run returns nil");
    check(events.count == 2 && [events[0][@"type"] isEqualToString:@"run.started"] &&
          [events[1][@"type"] isEqualToString:@"run.failed"] &&
          [events[0][@"sessionId"] isEqualToString:@"failure-session"] &&
          [events[1][@"sessionId"] isEqualToString:@"failure-session"] &&
          [events[0][@"runId"] length] > 0 &&
          [events[0][@"runId"] isEqualToString:events[1][@"runId"]], @"failure event correlation");
    [events removeAllObjects];
    [options removeObjectForKey:@"model"];
    check(PXRAgentRun(options, PXRSessionCreate(@"missing-model-session", @[]), @"hi", &error) == nil &&
          events.count == 1 && [events[0][@"type"] isEqualToString:@"run.failed"] &&
          [events[0][@"sessionId"] isEqualToString:@"missing-model-session"] &&
          [events[0][@"runId"] isEqualToString:@""], @"missing model callback behavior");

    __block NSUInteger allowedCalls = 0;
    __block NSUInteger deniedCalls = 0;
    __block NSUInteger requests = 0;
    NSMutableArray *advertised = [NSMutableArray array];
    options[@"tools"] = @[
        PXRToolCreate(@"allowed", @"allowed description", ^id(NSDictionary *arguments, NSError **toolError) {
            allowedCalls++;
            return arguments;
        }),
        PXRToolCreate(@"denied", @"denied description", ^id(NSDictionary *arguments, NSError **toolError) {
            deniedCalls++;
            return arguments;
        })
    ];
    options[@"toolSelection"] = PXRToolSelectionCreate(@[@"allowed"]);
    options[@"model"] = ^BOOL(NSDictionary *request, NSDictionary **response, NSError **modelError) {
        [advertised addObject:request[@"tools"]];
        NSString *name = requests++ == 0 ? @"allowed" : @"denied";
        *response = PXRResponseCreate(PXRMessageAssistant(@"", @[
            PXRToolCallCreate(@"call", name, @{})
        ]), PXRUsageCreate(0, 0));
        return YES;
    };
    [events removeAllObjects];
    error = nil;
    check(PXRAgentRun(options, PXRSessionCreate(@"selection", @[]), @"hi", &error) == nil &&
          [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_NOT_SELECTED"], @"unselected call fails");
    check(allowedCalls == 1 && deniedCalls == 0, @"only selected tool invoked");
    check(advertised.count == 2 &&
          PXRJSONEqual(advertised[0], @[PXRToolSpecCreate(@"allowed", @"allowed description")]) &&
          PXRJSONEqual(advertised[1], advertised[0]), @"only selected specs advertised on every step");
    check(events.count == 3 && [events[1][@"type"] isEqualToString:@"tool.call"] &&
          [events[2][@"type"] isEqualToString:@"run.failed"], @"denied call emits no tool event");

    options[@"toolSelection"] = PXRToolSelectionCreate(@[]);
    [advertised removeAllObjects];
    error = nil;
    check(PXRAgentRun(options, PXRSessionCreate(@"empty-selection", @[]), @"hi", &error) == nil &&
          [PXRCodeFromError(error) isEqualToString:@"AGENT_TOOL_NOT_SELECTED"] &&
          advertised.count == 1 && [advertised[0] count] == 0 && deniedCalls == 0,
          @"empty selection advertises and invokes no tools");

    [options removeObjectForKey:@"toolSelection"];
    [advertised removeAllObjects];
    options[@"maxSteps"] = @1;
    error = nil;
    check(PXRAgentRun(options, PXRSessionCreate(@"default-selection", @[]), @"hi", &error) == nil &&
          [PXRCodeFromError(error) isEqualToString:@"AGENT_MAX_STEPS"] && deniedCalls == 1 &&
          advertised.count == 1 && [advertised[0] count] == 2,
          @"default selection advertises and permits all tools");

    check(PXRExecutionCorrelationCurrent() == nil,
          @"execution correlation absent outside run");
    __block PXRExecutionCorrelation *modelCorrelation = nil;
    __block PXRExecutionCorrelation *policyCorrelation = nil;
    __block PXRExecutionCorrelation *middlewareCorrelation = nil;
    __block PXRExecutionCorrelation *toolCorrelation = nil;
    __block NSInteger correlationStep = 0;
    NSDictionary *echoCall = PXRToolCallCreate(@"corr-call", @"echo", @{});
    NSMutableDictionary *correlationOptions = PXRAgentOptionsCreate(
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **modelError) {
            (void)request;
            (void)modelError;
            modelCorrelation = PXRExecutionCorrelationCurrent();
            correlationStep++;
            NSArray *calls = correlationStep == 1 ? @[echoCall] : @[];
            NSString *content = correlationStep == 1 ? @"" : @"done";
            *response = PXRResponseCreate(PXRMessageAssistant(content, calls),
                                          PXRUsageCreate(0, 0));
            return YES;
        });
    correlationOptions[@"policy"] = ^id(NSDictionary *action) {
        (void)action;
        policyCorrelation = PXRExecutionCorrelationCurrent();
        return PXRDecisionCreate(YES, @"ok");
    };
    correlationOptions[@"middleware"] =
        @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            (void)runId;
            (void)sessionId;
            (void)call;
            middlewareCorrelation = PXRExecutionCorrelationCurrent();
        }];
    correlationOptions[@"tools"] =
        @[PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **toolError) {
            (void)toolError;
            toolCorrelation = PXRExecutionCorrelationCurrent();
            return arguments;
        })];
    NSDictionary *correlationResult = PXRAgentRun(
        correlationOptions, PXRSessionCreate(@"corr-session", @[]), @"go", nil);
    NSString *correlationRunId = correlationResult[@"runId"];
    check(correlationResult != nil && PXRExecutionCorrelationCurrent() == nil,
          @"execution correlation restored after run");
    check(PXRSameExecutionCorrelation(modelCorrelation, correlationRunId,
                                      correlationRunId, @"", @"corr-session"),
          @"execution correlation visible to model");
    check(PXRSameExecutionCorrelation(policyCorrelation, correlationRunId,
                                      correlationRunId, @"", @"corr-session"),
          @"execution correlation visible to policy");
    check(PXRSameExecutionCorrelation(middlewareCorrelation, correlationRunId,
                                      correlationRunId, @"", @"corr-session"),
          @"execution correlation visible to middleware");
    check(PXRSameExecutionCorrelation(toolCorrelation, correlationRunId,
                                      correlationRunId, @"", @"corr-session"),
          @"execution correlation visible to tool");

    __block PXRExecutionCorrelation *childCorrelation = nil;
    __block NSDictionary *childRunResult = nil;
    __block PXRExecutionCorrelation *parentCorrelation = nil;
    __block PXRExecutionCorrelation *parentAfterChild = nil;
    NSMutableDictionary *childOptions = PXRAgentOptionsCreate(
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **modelError) {
            (void)request;
            (void)modelError;
            childCorrelation = PXRExecutionCorrelationCurrent();
            *response = PXRResponseCreate(PXRMessageAssistant(@"child", @[]),
                                          PXRUsageCreate(0, 0));
            return YES;
        });
    NSMutableDictionary *parentOptions = PXRAgentOptionsCreate(
        ^BOOL(NSDictionary *request, NSDictionary **response, NSError **modelError) {
            (void)request;
            (void)modelError;
            parentCorrelation = PXRExecutionCorrelationCurrent();
            childRunResult = PXRAgentRun(
                childOptions, PXRSessionCreate(@"child-session", @[]), @"child", nil);
            parentAfterChild = PXRExecutionCorrelationCurrent();
            *response = PXRResponseCreate(PXRMessageAssistant(@"parent", @[]),
                                          PXRUsageCreate(0, 0));
            return YES;
        });
    NSDictionary *parentRunResult = PXRAgentRun(
        parentOptions, PXRSessionCreate(@"parent-session", @[]), @"parent", nil);
    NSString *parentRunId = parentRunResult[@"runId"];
    NSString *childRunId = childRunResult[@"runId"];
    check(parentRunResult != nil && childRunResult != nil &&
          PXRExecutionCorrelationCurrent() == nil,
          @"nested execution correlation restored");
    check(PXRSameExecutionCorrelation(parentCorrelation, parentRunId, parentRunId,
                                      @"", @"parent-session"),
          @"nested parent execution correlation");
    check(childRunId.length > 0 && ![childRunId isEqualToString:parentRunId] &&
          PXRSameExecutionCorrelation(childCorrelation, childRunId, parentRunId,
                                      parentRunId, @"child-session"),
          @"nested child execution correlation linkage");
    check(PXRSameExecutionCorrelation(parentAfterChild, parentRunId, parentRunId,
                                      @"", @"parent-session"),
          @"nested parent execution correlation restored");

    NSMutableDictionary *failingCorrelationOptions =
        PXRAgentOptionsCreate(PXRModelCreateFailing());
    error = nil;
    check(PXRAgentRun(failingCorrelationOptions,
                      PXRSessionCreate(@"corr-failure", @[]), @"go", &error) == nil &&
          error != nil && PXRExecutionCorrelationCurrent() == nil,
          @"execution correlation restored after error");

    __block PXRExecutionCorrelation *candidatePolicyCorrelation = nil;
    __block PXRExecutionCorrelation *candidateMiddlewareCorrelation = nil;
    __block PXRExecutionCorrelation *candidateModelCorrelation = nil;
    PXRModelGenerate candidateModel = ^BOOL(NSDictionary *request,
                                            NSDictionary **response,
                                            NSError **modelError) {
        (void)request;
        (void)modelError;
        candidateModelCorrelation = PXRExecutionCorrelationCurrent();
        *response = PXRResponseCreate(PXRMessageAssistant(@"candidate", @[]),
                                      PXRUsageCreate(0, 0));
        return YES;
    };
    PXRCandidateOptions *candidateOptions =
        [PXRCandidateOptions optionsWithModel:candidateModel];
    candidateOptions.allowWithoutPolicy = YES;
    candidateOptions.toolScope = @[];
    candidateOptions.legacyOptions[@"policy"] = ^id(NSDictionary *action) {
        (void)action;
        candidatePolicyCorrelation = PXRExecutionCorrelationCurrent();
        return PXRDecisionCreate(YES, @"ok");
    };
    candidateOptions.legacyOptions[@"middleware"] =
        @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
            (void)runId;
            (void)sessionId;
            (void)call;
            candidateMiddlewareCorrelation = PXRExecutionCorrelationCurrent();
        }];
    NSError *candidateError = nil;
    NSDictionary *candidateResult =
        [[[PXRCandidateRunner alloc] initWithOptions:candidateOptions]
            runSession:PXRSessionCreate(@"candidate-session", @[])
                 prompt:@"go"
                  error:&candidateError];
    NSString *candidateRunId = candidateResult[@"runId"];
    check(candidateResult != nil && candidateError == nil &&
          PXRExecutionCorrelationCurrent() == nil,
          @"candidate execution correlation restored");
    check(PXRSameExecutionCorrelation(candidateModelCorrelation, candidateRunId,
                                      candidateRunId, @"", @"candidate-session") &&
          PXRSameExecutionCorrelation(candidatePolicyCorrelation, candidateRunId,
                                      candidateRunId, @"", @"candidate-session"),
          @"candidate execution correlation visibility");

    PXRCorrelationConcurrencyState *state = [[PXRCorrelationConcurrencyState alloc] init];
    state.condition = [[NSCondition alloc] init];
    PXRCorrelationThreadProbe *firstProbe = [[PXRCorrelationThreadProbe alloc] init];
    firstProbe.index = 0;
    firstProbe.sessionId = @"thread-a";
    firstProbe.state = state;
    PXRCorrelationThreadProbe *secondProbe = [[PXRCorrelationThreadProbe alloc] init];
    secondProbe.index = 1;
    secondProbe.sessionId = @"thread-b";
    secondProbe.state = state;
    [NSThread detachNewThreadSelector:@selector(runThread:)
                             toTarget:firstProbe
                           withObject:nil];
    [NSThread detachNewThreadSelector:@selector(runThread:)
                             toTarget:secondProbe
                           withObject:nil];
    [state.condition lock];
    while (state.entered < 2) {
        [state.condition wait];
    }
    state.released = YES;
    [state.condition broadcast];
    while (state.finished < 2) {
        [state.condition wait];
    }
    [state.condition unlock];
    check(firstProbe.seen != nil && secondProbe.seen != nil &&
          ![firstProbe.seen.runId isEqualToString:secondProbe.seen.runId] &&
          [firstProbe.seen.sessionId isEqualToString:@"thread-a"] &&
          [secondProbe.seen.sessionId isEqualToString:@"thread-b"] &&
          [firstProbe.runId isEqualToString:firstProbe.seen.runId] &&
          [secondProbe.runId isEqualToString:secondProbe.seen.runId] &&
          PXRExecutionCorrelationCurrent() == nil,
          @"concurrent execution correlations isolated");
}
