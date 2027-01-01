#import "PraxoCandidateInternal.h"

NSDictionary *PXRTaskEndData(NSDictionary *prepared, NSDictionary *outcome, NSError *executionError) {
    NSDictionary *call = [prepared[@"call"] isKindOfClass:[NSDictionary class]] ? prepared[@"call"] : @{};
    id value = outcome ? (outcome[@"value"] ?: [NSNull null]) : [NSNull null];
    NSMutableDictionary *data = [@{@"status": @"end", @"name": call[@"name"] ?: @"",
        @"result": value} mutableCopy];
    if (executionError) data[@"error"] = executionError.localizedDescription ?: @"tool failed";
    return data;
}

@implementation PXRCandidateRunner (ToolExecution)
- (NSDictionary *)runPreparedToolNative:(PXRCandidateConfig *)config
    prepared:(NSDictionary *)prepared error:(NSError **)error {
    id value = prepared[@"value"] ?: [NSNull null];
    if ([prepared[@"skip"] boolValue]) {
        return @{@"value": value, @"content": PXRJSONText(value, NULL) ?: @"null"};
    }
    NSDictionary *tool = prepared[@"tool"];
    PXRToolInvoke invoke = [tool isKindOfClass:[NSDictionary class]] ? tool[@"invoke"] : nil;
    NSDictionary *arguments = prepared[@"call"][@"arguments"];
    NSError *failure = nil;
    id result = nil;
    if (!PXRExecutionDeadlineExpired()) {
        @try {
            result = invoke ? invoke(arguments ?: @{}, &failure) : (arguments ?: @{});
        } @catch (NSException *exception) {
            failure = [NSError errorWithDomain:@"io.axisvela.praxo.candidate.native" code:1
                userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"exception",
                    @"io.axisvela.praxo.exception": exception}];
        }
    }
    if (PXRExecutionDeadlineExpired())
        failure = PXRCoreError(@"AGENT_DEADLINE_EXCEEDED", @"agent: execution deadline exceeded");
    if (failure) {
        if (error) *error = PXRExecutionClassify(failure, @"tool.invoke");
        return nil;
    }
    id resultValue = result ?: [NSNull null];
    NSString *content = PXRJSONText(config.pii ? PXRRedactValue(resultValue) : resultValue, &failure);
    if (!content) {
        if (error) *error = PXRExecutionClassify(failure, @"tool.result");
        return nil;
    }
    return @{@"value": resultValue, @"content": content};
}
@end
