#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^PXRHTTPLineHandler)(NSString *line);

FOUNDATION_EXPORT NSData * _Nullable PXRHTTPFetch(
    NSURLRequest *request,
    NSUInteger successLimit,
    NSUInteger errorLimit,
    NSString *errorCode,
    NSString *provider,
    NSHTTPURLResponse * _Nullable * _Nullable response,
    NSError * _Nullable * _Nullable error);

FOUNDATION_EXPORT NSData * _Nullable PXRHTTPFetchLines(
    NSURLRequest *request,
    NSUInteger successLimit,
    NSUInteger errorLimit,
    NSString *errorCode,
    NSString *provider,
    NSHTTPURLResponse * _Nullable * _Nullable response,
    PXRHTTPLineHandler _Nullable lineHandler,
    NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
