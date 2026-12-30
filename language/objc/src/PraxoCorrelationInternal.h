#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

void PXRExecutionCorrelationEnter(NSString *runId, NSString *sessionId);
void PXRExecutionCorrelationLeave(void);

NS_ASSUME_NONNULL_END
