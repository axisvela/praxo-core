#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSData * _Nullable PXRHTTPFetch(
    NSURLRequest *request,
    NSUInteger successLimit,
    NSUInteger errorLimit,
    NSString *errorCode,
    NSString *provider,
    NSHTTPURLResponse * _Nullable * _Nullable response,
    NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
