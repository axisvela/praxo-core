#import "PraxoCandidateInternal.h"

@implementation PXRCandidateRunner (Failure)
- (void)recordFailureOutcome:(PXRCandidateConfig *)config
                        runId:(NSString *)runId
                    sessionId:(NSString *)sessionId
                        error:(NSError *)failure {
    NSString *code = PXRCodeFromError(failure);
    if (code.length == 0) {
        code = @"EXECUTION_INTERNAL";
    }
    NSString *state = [code isEqualToString:@"AGENT_CANCELLED"] ? @"cancelled" : @"failed";
    NSError *ledgerError = [self recordOutcome:config
                                         runId:runId
                                     sessionId:sessionId
                                         state:state
                                        reason:code];
    if (ledgerError != nil) {
        PXRCandidateAttachSecondary(failure, ledgerError);
    }
}

- (NSDictionary *)fail:(PXRCandidateConfig *)config
              sessionId:(NSString *)sessionId
                  runId:(NSString *)runId
                  error:(NSError *)failure
                 target:(NSError **)error {
    NSError *finalError = failure ?:
        PXRExecutionFailureAtBoundary(@"run.execute", nil);
    NSError *cleanupError = [self invokeAfterRun:config result:nil error:finalError];
    if (cleanupError != nil) {
        PXRCandidateAttachSecondary(finalError,
                                    PXRExecutionClassify(cleanupError, @"run.cleanup"));
    }
    if ([PXRCodeFromError(finalError) isEqualToString:@"AGENT_CANCELLED"] &&
        !PXRExecutionDeadlineExpired()) {
        NSError *streamError = nil;
        [self emitStream:config
                   runId:runId
               sessionId:sessionId
                    kind:@"values"
                    step:0
                    data:@{@"status": @"cancelled", @"reason": @"AGENT_CANCELLED"}
                   error:&streamError];
        if (streamError != nil) {
            PXRCandidateAttachSecondary(finalError, streamError);
        }
    }
    NSError *reportError = nil;
    [self emit:config
          event:PXREventCreate(@"run.failed", sessionId, runId,
                               PXRExecutionProjection(finalError))
          error:&reportError];
    if (reportError != nil) {
        PXRCandidateAttachSecondary(finalError, reportError);
    }
    [self recordFailureOutcome:config
                         runId:runId
                     sessionId:sessionId
                         error:finalError];
    if (error != NULL) {
        *error = finalError;
    }
    return nil;
}
@end
