#import <Foundation/Foundation.h>

#import "PraxoCore.h"

NS_ASSUME_NONNULL_BEGIN

typedef NSDictionary<NSString *, id> * _Nullable (^PXRKelivelaTransport)(
    NSString *method,
    NSString *url,
    NSDictionary<NSString *, id> *headers,
    NSData * _Nullable body,
    NSError **error);

FOUNDATION_EXPORT NSMutableDictionary<NSString *, id> *PXRKelivelaConfigCreate(
    NSString *endpoint,
    NSString *token,
    NSString *templateId,
    NSString *templateVersion);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRKelivelaOpen(
    NSDictionary<NSString *, id> *config,
    NSString *idempotencyKey,
    NSError **error);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRKelivelaAttach(
    NSDictionary<NSString *, id> *config,
    NSString *sandboxId,
    NSError **error);

FOUNDATION_EXPORT NSString * _Nullable PXRKelivelaRead(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    NSError **error);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRKelivelaWrite(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    NSString *content,
    NSError **error);

FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, id> *> * _Nullable
PXRKelivelaList(NSDictionary<NSString *, id> *session,
                NSString *path,
                NSError **error);

FOUNDATION_EXPORT BOOL PXRKelivelaDelete(
    NSDictionary<NSString *, id> *session,
    NSString *path,
    BOOL recursive,
    NSError **error);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRKelivelaExecute(
    NSDictionary<NSString *, id> *session,
    NSArray<NSString *> *argv,
    NSString * _Nullable cwd,
    NSInteger timeoutMs,
    NSError **error);

FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, id> *> *PXRKelivelaTools(
    NSDictionary<NSString *, id> *session);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRKelivelaClose(
    NSDictionary<NSString *, id> *session,
    NSError **error);

NS_ASSUME_NONNULL_END
