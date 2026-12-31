#import "PraxoCorrelation.h"
#import "PraxoCore.h"
#import "PraxoJSON.h"

NS_ASSUME_NONNULL_BEGIN

void PXRExecutionCorrelationEnter(NSString *runId, NSString *sessionId);
void PXRExecutionCorrelationLeave(void);
id _Nullable PXRCorrelationFail(NSError **error, NSString *code, NSString *message);
void PXRCorrelationReport(NSError **error, NSString *code, NSString *message);
BOOL PXRCorrelationHasControl(NSString *text);
NSString *PXRCorrelationTrim(NSString *text);
BOOL PXRCorrelationIsObject(id value);
BOOL PXRCorrelationIsString(id value);
BOOL PXRCorrelationIsBool(id value);
BOOL PXRCorrelationArrayContains(NSArray *array, id value);
BOOL PXRCorrelationSetContains(NSSet *set, id value);
BOOL PXRCorrelationMatchesSource(NSString *text);
BOOL PXRCorrelationMatchesRefType(NSString *text);
BOOL PXRCorrelationMatchesId(NSString *text);
id _Nullable PXRCorrelationValidID(id value, NSError **error);
id _Nullable PXRCorrelationValidateRefInternal(id value,
    NSArray<NSString *> * _Nullable expectedTypes, BOOL untrusted, NSError **error);
id _Nullable PXRCorrelationValidateLinkInternal(id value, BOOL untrusted,
    NSError **error);
NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateSnapshotInternal(
    id value, BOOL untrusted, NSError **error);
id PXRCorrelationCopy(id value);
NSString *PXRCorrelationCanonicalJSON(id value);
NSUInteger PXRCorrelationByteLength(id value);
NSDictionary<NSString *, id> *PXRCorrelationProjectRefInternal(id ref);
NSString *PXRCorrelationRefKey(id ref);
NSString *PXRCorrelationLinkKey(id link);
BOOL PXRCorrelationRefEqual(id left, id right);
NSMutableDictionary<NSString *, id> *PXRCorrelationMutableDictionary(void);

NS_ASSUME_NONNULL_END
