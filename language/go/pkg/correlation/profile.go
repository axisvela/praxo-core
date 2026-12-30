package correlation

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
)

const (
	SpecVersion        = "0.5.0"
	ProfileName        = "execution-correlation"
	PropagationVersion = "0.5.0"
	PropagationKind    = "praxo/correlation"
	MCPMetaKey         = "praxo.correlation/0.5.0"
)

const (
	ErrorCodeInvalid  = "AGENT_CORRELATION_INVALID"
	ErrorCodeConflict = "AGENT_CORRELATION_CONFLICT"
)

const (
	MaxSnapshotBytes            = 4096
	MaxEnvelopeBytes            = 4096
	MaxPropagationLinks         = 16
	MaxDomainRefs               = 32
	MaxCausalLinks              = 16
	MaxRefIDLength              = 256
	MaxRefSourceLength          = 64
	MaxRefTypeLength            = 64
	MaxRefVersionLength         = 64
	MaxTraceStateBytes          = 512
	MaxTraceStateMembers        = 32
	MaxBaggageMembers           = 4
	MaxBaggageBytes             = 1024
	MaxPropagationCausalLinks   = 8
	MaxWorkerEnvelopeDomainRefs = 8
	MaxIDLength                 = 128
	MaxSessionIDLength          = 128
)

const (
	RefTypeScope            = "scope"
	RefTypeCorrelation      = "correlation"
	RefTypeSession          = "session"
	RefTypeProcess          = "process"
	RefTypeCheckpoint       = "checkpoint"
	RefTypeRun              = "run"
	RefTypeEvent            = "event"
	RefTypeNamespace        = "namespace"
	RefTypeRegistryAgent    = "registryAgent"
	RefTypePrincipal        = "principal"
	RefTypeInstance         = "instance"
	RefTypePolicyEvaluation = "policyEvaluation"
	RefTypePolicyDecision   = "policyDecision"
	RefTypeApproval         = "approval"
	RefTypeGrant            = "grant"
	RefTypeHumanDecision    = "humanDecision"
	RefTypeEffect           = "effect"
	RefTypeReceipt          = "receipt"
	RefTypeOperation        = "operation"
	RefTypeTwin             = "twin"
	RefTypeAssertion        = "assertion"
	RefTypeSnapshot         = "snapshot"
	RefTypeSandbox          = "sandbox"
	RefTypeExternal         = "external"
)

const (
	EdgeTriggeredBy    = "triggered-by"
	EdgeRetryOf        = "retry-of"
	EdgeResumeOf       = "resume-of"
	EdgeCompensates    = "compensates"
	EdgeAuthorizedBy   = "authorized-by"
	EdgeApprovedBy     = "approved-by"
	EdgeHumanDecidedBy = "human-decided-by"
	EdgeEvaluatedBy    = "evaluated-by"
	EdgeObserves       = "observes"
	EdgeLinksRun       = "links-run"
)

const (
	EffectNotStarted     = "not-started"
	EffectProvenNoEffect = "proven-no-effect"
	EffectCommitted      = "committed"
	EffectUnknown        = "unknown"
)

const (
	WorldObserved  = "observed"
	WorldReported  = "reported"
	WorldDerived   = "derived"
	WorldInferred  = "inferred"
	WorldPredicted = "predicted"
	WorldSimulated = "simulated"
)

const (
	BasisReady      = "ready"
	BasisStale      = "stale"
	BasisUnknown    = "unknown"
	BasisConflicted = "conflicted"
)

const (
	LifecycleLegacyEventProjection = "legacy-event-projection"
	LifecycleV1                    = "lifecycle-v1"
)

var RefTypes = []string{
	RefTypeScope, RefTypeCorrelation, RefTypeSession, RefTypeProcess, RefTypeCheckpoint,
	RefTypeRun, RefTypeEvent, RefTypeNamespace, RefTypeRegistryAgent, RefTypePrincipal,
	RefTypeInstance, RefTypePolicyEvaluation, RefTypePolicyDecision, RefTypeApproval,
	RefTypeGrant, RefTypeHumanDecision, RefTypeEffect, RefTypeReceipt, RefTypeOperation,
	RefTypeTwin, RefTypeAssertion, RefTypeSnapshot, RefTypeSandbox, RefTypeExternal,
}

var CausalEdges = map[string][]string{
	EdgeTriggeredBy:    {RefTypeEvent, RefTypeOperation, RefTypeProcess},
	EdgeRetryOf:        {RefTypeRun, RefTypeOperation},
	EdgeResumeOf:       {RefTypeRun, RefTypeCheckpoint},
	EdgeCompensates:    {RefTypeEffect, RefTypeOperation},
	EdgeAuthorizedBy:   {RefTypePolicyDecision},
	EdgeApprovedBy:     {RefTypeApproval},
	EdgeHumanDecidedBy: {RefTypeHumanDecision},
	EdgeEvaluatedBy:    {RefTypePolicyEvaluation},
	EdgeObserves:       {RefTypeEffect, RefTypeReceipt, RefTypeAssertion},
	EdgeLinksRun:       {RefTypeRun},
}

var EffectCertainties = []string{
	EffectNotStarted, EffectProvenNoEffect, EffectCommitted, EffectUnknown,
}

var WorldStateKinds = []string{
	WorldObserved, WorldReported, WorldDerived, WorldInferred, WorldPredicted, WorldSimulated,
}

var WorldBasisStatuses = []string{
	BasisReady, BasisStale, BasisUnknown, BasisConflicted,
}

var RealBasisAllowedKinds = []string{
	WorldObserved, WorldReported, WorldDerived,
}

var ObservationLifecycleModes = []string{
	LifecycleLegacyEventProjection, LifecycleV1,
}

var ObservationSpanNames = map[string]string{
	"run":          "agent.run",
	"policy":       "policy.evaluate",
	"modelAction":  "model.generate",
	"modelAttempt": "model.attempt",
	"toolAction":   "tool.invoke",
	"toolAttempt":  "tool.attempt",
}

var ObservationLifecycleMetrics = []string{
	"praxo.execution.runs",
	"praxo.execution.run.duration",
	"praxo.execution.attempts",
}

var ObservationPrivacyExcluded = []string{
	"scopeRef", "tenantId", "grant", "approvalToken", "prompt", "arguments",
	"output", "result", "credentials", "providerBody", "errorMessage",
}

var ErrInvalid = errors.New("correlation: " + ErrorCodeInvalid)
var ErrConflict = errors.New("correlation: " + ErrorCodeConflict)

type Error struct {
	Code   string
	Detail string
}

func (e *Error) Error() string {
	if e == nil {
		return "correlation error"
	}
	if e.Detail == "" {
		return e.Code
	}
	return e.Code + ": " + e.Detail
}

func (e *Error) Unwrap() error {
	if e != nil && e.Code == ErrorCodeConflict {
		return ErrConflict
	}
	return ErrInvalid
}

func invalid(detail string) error {
	return &Error{Code: ErrorCodeInvalid, Detail: detail}
}

func conflict(detail string) error {
	return &Error{Code: ErrorCodeConflict, Detail: detail}
}

func ErrorCode(err error) string {
	var typed *Error
	if errors.As(err, &typed) {
		return typed.Code
	}
	switch {
	case errors.Is(err, ErrConflict):
		return ErrorCodeConflict
	case errors.Is(err, ErrInvalid):
		return ErrorCodeInvalid
	default:
		return ""
	}
}

func NewID() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	raw[6] = (raw[6] & 0x0f) | 0x40
	raw[8] = (raw[8] & 0x3f) | 0x80
	buf := make([]byte, 36)
	hex.Encode(buf[0:8], raw[0:4])
	buf[8] = '-'
	hex.Encode(buf[9:13], raw[4:6])
	buf[13] = '-'
	hex.Encode(buf[14:18], raw[6:8])
	buf[18] = '-'
	hex.Encode(buf[19:23], raw[8:10])
	buf[23] = '-'
	hex.Encode(buf[24:36], raw[10:16])
	return string(buf), nil
}
