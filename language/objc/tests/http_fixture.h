#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSData * _Nullable (^PXRTestHttpHandler)(
    NSString *method,
    NSString *path,
    NSData *body,
    NSInteger *status,
    NSString * _Nullable * _Nullable contentType);

@interface PXRTestHttpServer : NSObject
@property (nonatomic, readonly) NSUInteger port;
@property (nonatomic, copy, nullable) NSString *extraHeaders;
@property (nonatomic, assign) NSTimeInterval responseDelay;
- (instancetype)initWithHandler:(PXRTestHttpHandler)handler;
- (BOOL)start:(NSError **)error;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
