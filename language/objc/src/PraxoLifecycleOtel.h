#import "PraxoLifecycle.h"
#import "PraxoOtel.h"

NS_ASSUME_NONNULL_BEGIN
@interface PXRLifecycleOtel : NSObject
@property (nonatomic, assign, readonly) NSUInteger dropped;
- (nullable instancetype)initWithEndpoint:(NSString *)endpoint
    serviceName:(NSString *)serviceName capacity:(NSUInteger)capacity
    includeCorrelationIds:(BOOL)includeCorrelationIds
    observation:(NSDictionary * _Nullable)observation
    links:(NSArray<NSDictionary *> *)links
    transport:(PXROtelTransport)transport error:(NSError **)error;
- (PXRLifecycleObserver)observer;
- (BOOL)flush:(NSError **)error;
- (NSUInteger)pending;
@end
NS_ASSUME_NONNULL_END
