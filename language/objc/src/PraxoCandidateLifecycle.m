#import "PraxoCandidateInternal.h"

@interface PXRCandidateRunner (LifecycleNative)
- (NSDictionary *)prepareToolNative:(PXRCandidateConfig *)config call:(NSDictionary *)call
    runId:(NSString *)runId sessionId:(NSString *)sessionId step:(NSInteger)step error:(NSError **)error;
- (NSDictionary *)runPreparedToolNative:(PXRCandidateConfig *)config
    prepared:(NSDictionary *)prepared error:(NSError **)error;
@end

@implementation PXRCandidateRunner (Lifecycle)
- (NSDictionary *)prepareTool:(PXRCandidateConfig *)config call:(NSDictionary *)call
    runId:(NSString *)runId sessionId:(NSString *)sessionId step:(NSInteger)step error:(NSError **)error {
    NSString *action = [config.lifecycle begin:@"tool.invoke" parent:nil];
    config.toolAction = action;
    NSError *failure = nil;
    NSDictionary *prepared = [self prepareToolNative:config call:call runId:runId
        sessionId:sessionId step:step error:&failure];
    config.toolAction = nil;
    if (!prepared) {
        [config.lifecycle end:action error:failure];
        if (error) *error = failure;
        return nil;
    }
    NSMutableDictionary *result = [prepared mutableCopy];
    result[@"lifecycleAction"] = action;
    return result;
}
- (NSDictionary *)runPreparedTool:(PXRCandidateConfig *)config
    prepared:(NSDictionary *)prepared error:(NSError **)error {
    NSString *action = prepared[@"lifecycleAction"];
    NSString *attempt = nil;
    if (![prepared[@"skip"] boolValue] && !PXRExecutionDeadlineExpired())
        attempt = [config.lifecycle begin:@"tool.attempt" parent:action];
    NSError *failure = nil;
    NSDictionary *result = [self runPreparedToolNative:config prepared:prepared error:&failure];
    if (attempt) [config.lifecycle end:attempt error:failure];
    [config.lifecycle end:action error:failure];
    if (error) *error = failure;
    return result;
}
@end
