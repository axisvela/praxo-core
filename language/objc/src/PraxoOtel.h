#import <Foundation/Foundation.h>

#import "PraxoCore.h"

NS_ASSUME_NONNULL_BEGIN

typedef NSDictionary<NSString *, id> * _Nullable (^PXROtelTransport)(
    NSString *method,
    NSString *url,
    NSDictionary<NSString *, NSString *> *headers,
    NSData *body,
    NSError **error);

typedef long long (^PXROtelClock)(void);

FOUNDATION_EXPORT NSDictionary<NSString *, id> *PXROtelPayload(
    NSDictionary<NSString *, id> *event,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    long long nanoseconds);

FOUNDATION_EXPORT NSDictionary<NSString *, id> *PXROtelPayloadWithCorrelation(
    NSDictionary<NSString *, id> *event,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    BOOL includeCorrelationIds,
    long long nanoseconds);

FOUNDATION_EXPORT BOOL PXROtelSend(
    NSString *endpoint,
    NSDictionary<NSString *, id> *event,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    PXROtelTransport _Nullable transport,
    PXROtelClock _Nullable clock,
    NSError **error);

FOUNDATION_EXPORT BOOL PXROtelSendWithCorrelation(
    NSString *endpoint,
    NSDictionary<NSString *, id> *event,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    BOOL includeCorrelationIds,
    PXROtelTransport _Nullable transport,
    PXROtelClock _Nullable clock,
    NSError **error);

FOUNDATION_EXPORT PXREventSink PXROtelSink(
    NSString *endpoint,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    PXROtelTransport _Nullable transport,
    PXROtelClock _Nullable clock);

FOUNDATION_EXPORT PXREventSink PXROtelSinkWithCorrelation(
    NSString *endpoint,
    NSString *serviceName,
    NSArray<NSString *> *allowedDataKeys,
    BOOL includeCorrelationIds,
    PXROtelTransport _Nullable transport,
    PXROtelClock _Nullable clock);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXROtelMetricsPayload(
    NSDictionary<NSString *, NSString *> *labels,
    NSString *serviceName,
    long long nanoseconds,
    NSError **error);

FOUNDATION_EXPORT BOOL PXROtelMetricsSend(
    NSString * _Nullable endpoint,
    NSDictionary<NSString *, NSString *> *labels,
    NSString *serviceName,
    PXROtelTransport _Nullable transport,
    PXROtelClock _Nullable clock,
    NSError **error);

NS_ASSUME_NONNULL_END
