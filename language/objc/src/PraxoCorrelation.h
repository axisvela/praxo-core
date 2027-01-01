#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const PXRCorrelationSpecVersion;
FOUNDATION_EXPORT NSString *const PXRCorrelationProfileName;
FOUNDATION_EXPORT NSString *const PXRCorrelationPropagationVersion;
FOUNDATION_EXPORT NSString *const PXRCorrelationPropagationKind;
FOUNDATION_EXPORT NSString *const PXRCorrelationMCPMetaKey;
FOUNDATION_EXPORT NSString *const PXRCorrelationInvalidErrorCode;
FOUNDATION_EXPORT NSString *const PXRCorrelationConflictErrorCode;

FOUNDATION_EXPORT id _Nullable PXRCorrelationValidateRef(id value,
    NSArray<NSString *> * _Nullable expectedTypes, BOOL untrusted, NSError **error);
FOUNDATION_EXPORT id _Nullable PXRCorrelationValidateCausalLink(id value,
    BOOL untrusted, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateSnapshot(
    id value, BOOL untrusted, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartRun(
    id _Nullable parent, NSString *runId, id _Nullable sessionId,
    id _Nullable host, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartAction(
    id snapshot, NSString *actionId, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationStartAttempt(
    id snapshot, NSString *attemptId, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAuthorizeRetry(
    id input, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationResumeRun(
    id previous, NSString *newRunId, id _Nullable checkpointRef,
    id _Nullable relation, id _Nullable hostScopeRef, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAddCausalLink(
    id snapshot, id link, BOOL untrusted, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAddDomainRef(
    id snapshot, id ref, BOOL untrusted, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationResolveContext(
    id _Nullable explicitContext, id _Nullable ambient, BOOL untrustedExplicit,
    NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationProject(
    id snapshot, BOOL includeScopeRef, BOOL includeDomainRefs, NSError **error);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationValidateTraceParent(
    id value, NSError **error);
FOUNDATION_EXPORT NSString * _Nullable PXRCorrelationFormatTraceParent(
    id traceId, id spanId, id flags, NSError **error);
FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, id> *> * _Nullable
PXRCorrelationValidateTraceState(id _Nullable value, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeObservation(
    id _Nullable traceId, id _Nullable spanId, id flags, id _Nullable tracestate,
    id _Nullable traceParent, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeObservation(
    id headers, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeEnvelope(
    id snapshot, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeEnvelope(
    id value, NSError **error);
FOUNDATION_EXPORT NSString * _Nullable PXRCorrelationEncodeWorker(
    id snapshot, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeWorker(
    id payload, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationEncodeMCPMeta(
    id snapshot, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationDecodeMCPMeta(
    id meta, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptContext(
    id incoming, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptWorkerContext(
    id payload, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationAdoptMCPContext(
    id meta, NSString *localRunId, id _Nullable sessionId,
    id _Nullable hostScopeRef, NSError **error);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapRef(
    id product, id kind, id record, BOOL trusted, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapNomivelaEvidence(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapEidovelaContext(
    id record, id profile, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapSymbivelaRecord(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapRheovelaRecord(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapAegivelaRecord(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapHarmovelaEnvelope(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapOntovelaAssertion(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapOntovelaEffect(
    id record, NSError **error);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable PXRCorrelationMapKelivelaRecord(
    id record, NSError **error);

NS_ASSUME_NONNULL_END
