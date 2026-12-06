#import <Foundation/Foundation.h>

#import "PraxoCandidate.h"

void runJSONResultTests(void (*check)(BOOL, NSString *)) {
    NSArray *values = @[@"", @"text \"quoted\"\n\\[brackets]", @42, @(-1.25),
                        @YES, @NO, [NSNull null], @[], @{},
                        @[@"nested", @YES, [NSNull null]],
                        @{@"nested": @[@42, @NO]}];
    for (id value in values) {
        NSError *error = nil;
        NSString *text = PXRJSONText(value, &error);
        id decoded = nil;
        check(text != nil && error == nil &&
                  PXRParseJSONText(text, &decoded, &error) &&
                  PXRJSONEqual(decoded, value),
              [NSString stringWithFormat:@"JSON root roundtrip %@", value]);
    }
    for (id value in @[[NSDate date], [[NSObject alloc] init]]) {
        NSError *error = nil;
        check(PXRJSONText(value, &error) == nil && error != nil,
              @"non-JSON result rejected with error");
    }

    for (NSNumber *parallel in @[@1, @2]) {
        for (NSNumber *respond in @[@NO, @YES]) {
            __block NSInteger step = 0;
            __block NSUInteger invocations = 0;
            __block NSArray *history = nil;
            NSMutableDictionary *nested = [@{@"text": @"original"} mutableCopy];
            NSDictionary *proposal = PXRMessageAssistant(@"proposal", @[
                PXRToolCallCreate(@"value-0", @"echo", @{@"nested": @[nested]}),
                PXRToolCallCreate(@"value-1", @"echo", @{}),
                PXRToolCallCreate(@"value-2", @"echo", @{}),
                PXRToolCallCreate(@"value-3", @"echo", @{}),
                PXRToolCallCreate(@"value-4", @"echo", @{}),
                PXRToolCallCreate(@"value-5", @"echo", @{}),
                PXRToolCallCreate(@"value-6", @"echo", @{}),
            ]);
            PXRModelGenerate model = ^BOOL(NSDictionary *request,
                                           NSDictionary **response,
                                           NSError **error) {
                step++;
                history = request[@"messages"];
                *response = PXRResponseCreate(
                    step == 1 ? proposal : PXRMessageAssistant(@"done", @[]),
                    PXRUsageCreate(0, 0));
                return YES;
            };
            PXRCandidateOptions *options = [PXRCandidateOptions optionsWithModel:model];
            options.allowWithoutPolicy = YES;
            options.toolScope = @[@"echo"];
            options.maxParallelTools = parallel.integerValue;
            options.legacyOptions[@"middleware"] =
                @[^(NSString *runId, NSString *sessionId, NSMutableDictionary *call) {
                    NSUInteger index = [[call[@"id"] substringFromIndex:6] integerValue];
                    if (index == 0) {
                        NSMutableDictionary *active = call[@"arguments"][@"nested"][0];
                        active[@"text"] = @"edited";
                    }
                    call[@"arguments"][@"index"] = @(index);
                }];
            options.legacyOptions[@"tools"] = @[
                PXRToolCreate(@"echo", @"", ^id(NSDictionary *arguments, NSError **error) {
                    invocations++;
                    return values[[arguments[@"index"] unsignedIntegerValue]];
                }),
            ];
            if (respond.boolValue) {
                options.legacyOptions[@"interruptOn"] = @[@"echo"];
                options.legacyOptions[@"onInterruptDecision"] =
                    ^NSDictionary *(NSDictionary *interrupt) {
                        NSUInteger index = [interrupt[@"call"][@"arguments"][@"index"]
                            unsignedIntegerValue];
                        return PXRInterruptDecisionCreate(PXRInterruptRespond, nil,
                                                           values[index], nil);
                    };
            }
            NSError *error = nil;
            NSDictionary *result = [[[PXRCandidateRunner alloc] initWithOptions:options]
                runSession:PXRSessionCreate(@"json-results", @[]) prompt:@"go" error:&error];
            NSString *label = [NSString stringWithFormat:@"JSON results batch=%@ respond=%@",
                                                        parallel, respond];
            check(result != nil && error == nil && step == 2 &&
                      [result[@"output"] isEqualToString:@"done"], label);
            check(invocations == (respond.boolValue ? 0 : 7),
                  [label stringByAppendingString:@" invocation count"]);
            check([nested[@"text"] isEqualToString:@"original"],
                  [label stringByAppendingString:@" nested proposal isolated"]);
            NSMutableArray *toolMessages = [NSMutableArray array];
            NSArray *effectiveCalls = nil;
            for (NSDictionary *message in history) {
                if ([message[@"role"] isEqualToString:@"tool"]) {
                    [toolMessages addObject:message];
                }
                if ([message[@"role"] isEqualToString:@"assistant"]) {
                    effectiveCalls = message[@"toolCalls"];
                }
            }
            check(effectiveCalls.count == 7 &&
                      [effectiveCalls[0][@"arguments"][@"nested"][0][@"text"]
                          isEqualToString:@"edited"],
                  [label stringByAppendingString:@" effective history"]);
            check(toolMessages.count == 7,
                  [label stringByAppendingString:@" result count"]);
            for (NSUInteger index = 0; index < toolMessages.count; index++) {
                NSDictionary *message = toolMessages[index];
                id decoded = nil;
                check(PXRParseJSONText(message[@"content"], &decoded, NULL) &&
                          PXRJSONEqual(decoded, values[index]) &&
                          [message[@"toolId"] isEqualToString:
                              [NSString stringWithFormat:@"value-%lu", (unsigned long)index]],
                      [label stringByAppendingFormat:@" value %lu", (unsigned long)index]);
            }
        }
    }
}
