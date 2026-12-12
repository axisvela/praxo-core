#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const PXRPortableConfigErrorDomain;

typedef BOOL (^PXRExtensionKnown)(NSString *identifier);

@interface PXRPortableConfig : NSObject

@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *root;
@property (nonatomic, copy, readonly) NSString *localId;
@property (nonatomic, copy, readonly) NSString *appName;
@property (nonatomic, copy, readonly) NSString *appDescription;
@property (nonatomic, copy, readonly) NSString *modelId;
@property (nonatomic, copy, readonly) NSString *logLevel;
@property (nonatomic, copy, readonly) NSString *profileMode;
@property (nonatomic, copy, readonly) NSString *profileEffort;

- (BOOL)allowsTool:(NSString *)name;

@end

FOUNDATION_EXPORT BOOL PXRPortableConfigValidate(
    NSString *text, PXRExtensionKnown _Nullable known, NSError **error);
FOUNDATION_EXPORT PXRPortableConfig * _Nullable PXRPortableConfigLoad(
    NSString *text, PXRExtensionKnown _Nullable known, NSError **error);

NS_ASSUME_NONNULL_END
