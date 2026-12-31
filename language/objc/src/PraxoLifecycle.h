#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef void (^PXRLifecycleObserver)(NSDictionary<NSString *, id> *record);

@interface PXRLifecycle : NSObject
@property (nonatomic, copy, readonly) NSString *runId;
- (instancetype)initWithObserver:(PXRLifecycleObserver _Nullable)observer;
- (NSString *)begin:(NSString *)name parent:(NSString * _Nullable)parent;
- (void)end:(NSString *)identifier error:(NSError * _Nullable)error;
- (void)finish:(NSError * _Nullable)error;
@end
NS_ASSUME_NONNULL_END
