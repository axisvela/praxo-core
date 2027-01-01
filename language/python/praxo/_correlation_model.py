from __future__ import annotations

import re
from typing import Any, Mapping

from .errors import PraxoError
from ._correlation_constants import *

class CorrelationError(PraxoError):
    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(detail or code)
        self.code = code
        self.detail = detail

    def __str__(self) -> str:
        return f"{self.code}: {self.detail}" if self.detail else self.code


Error = CorrelationError
ERR_INVALID = ERROR_CODE_INVALID
ERR_CONFLICT = ERROR_CODE_CONFLICT


def invalid(detail: str = "") -> CorrelationError:
    return CorrelationError(ERROR_CODE_INVALID, detail)


def conflict(detail: str = "") -> CorrelationError:
    return CorrelationError(ERROR_CODE_CONFLICT, detail)


def error_code(error: object) -> str:
    if isinstance(error, CorrelationError):
        return error.code
    return getattr(error, "code", "") or ""


def _camel(name: str) -> str:
    if "_" not in name:
        return name
    head, *rest = name.split("_")
    return head + "".join(part[:1].upper() + part[1:] for part in rest if part)


def _snake(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).lower()


def wrap(value: Any) -> Any:
    if isinstance(value, CorrelationDict):
        return value
    if isinstance(value, Mapping):
        return CorrelationDict(
            {key: wrap(item) for key, item in value.items()}
        )
    if isinstance(value, list):
        return [wrap(item) for item in value]
    if isinstance(value, tuple):
        return tuple(wrap(item) for item in value)
    return value


class CorrelationDict(dict):
    def __init__(self, mapping: Any = None, **kwargs: Any) -> None:
        super().__init__()
        if mapping is not None:
            if isinstance(mapping, Mapping):
                for key, value in mapping.items():
                    super().__setitem__(key, wrap(value))
            else:
                raise TypeError("correlation value must be a mapping")
        for key, value in kwargs.items():
            super().__setitem__(_camel(key), wrap(value))

    def __getattr__(self, name: str) -> Any:
        if name.startswith("_"):
            raise AttributeError(name)
        for candidate in (name, _camel(name), _snake(name)):
            if candidate in self:
                return self[candidate]
        normalized = name.replace("_", "").lower()
        for key, value in self.items():
            if isinstance(key, str) and key.replace("_", "").lower() == normalized:
                return value
        raise AttributeError(name)

    def __setattr__(self, name: str, value: Any) -> None:
        self[_camel(name)] = wrap(value)

    def to_dict(self) -> Any:
        return _plain(self)


def _plain(value: Any) -> Any:
    if isinstance(value, Mapping):
        return {key: _plain(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_plain(item) for item in value]
    if isinstance(value, tuple):
        return tuple(_plain(item) for item in value)
    return value


def as_mapping(value: Any, label: str = "value") -> Mapping[str, Any]:
    if isinstance(value, Mapping):
        return value
    if hasattr(value, "to_dict"):
        result = value.to_dict()
        if isinstance(result, Mapping):
            return result
    raise invalid(f"{label} must be an object")


class Ref(CorrelationDict):
    pass


class CausalLink(CorrelationDict):
    pass


class Snapshot(CorrelationDict):
    pass


class HostContext(CorrelationDict):
    pass


class RetryInput(CorrelationDict):
    pass


class RetryDecision(CorrelationDict):
    pass


class Projection(CorrelationDict):
    pass


class ProjectionOptions(CorrelationDict):
    pass


class TraceParent(CorrelationDict):
    pass


class TraceStateMember(CorrelationDict):
    pass


class Observation(CorrelationDict):
    pass


class Envelope(CorrelationDict):
    pass


class NomivelaEvidence(CorrelationDict):
    pass


class EIDOVELAContext(CorrelationDict):
    pass


class EIDOVELAContextMapping(CorrelationDict):
    pass


class SymbivelaRecord(CorrelationDict):
    pass


class RheovelaRecord(CorrelationDict):
    pass


class RheovelaMapping(CorrelationDict):
    pass


class AegivelaRecord(CorrelationDict):
    pass


class AegivelaMapping(CorrelationDict):
    pass


class HarmovelaRecord(CorrelationDict):
    pass


class HarmovelaMapping(CorrelationDict):
    pass


class OntovelaAssertionRecord(CorrelationDict):
    pass


class OntovelaAssertionMapping(CorrelationDict):
    pass


class OntovelaEffectRecord(CorrelationDict):
    pass


class OntovelaEffectMapping(CorrelationDict):
    pass


class KelivelaRecord(CorrelationDict):
    pass


SpecVersion = SPEC_VERSION
ProfileName = PROFILE_NAME
PropagationVersion = PROPAGATION_VERSION
PropagationKind = PROPAGATION_KIND
MCPMetaKey = MCP_META_KEY
ErrorCodeInvalid = ERROR_CODE_INVALID
ErrorCodeConflict = ERROR_CODE_CONFLICT
MaxSnapshotBytes = MAX_SNAPSHOT_BYTES
MaxEnvelopeBytes = MAX_ENVELOPE_BYTES
MaxPropagationLinks = MAX_PROPAGATION_LINKS
MaxDomainRefs = MAX_DOMAIN_REFS
MaxCausalLinks = MAX_CAUSAL_LINKS
MaxRefIDLength = MAX_REF_ID_LENGTH
MaxRefSourceLength = MAX_REF_SOURCE_LENGTH
MaxRefTypeLength = MAX_REF_TYPE_LENGTH
MaxRefVersionLength = MAX_REF_VERSION_LENGTH
MaxTraceStateBytes = MAX_TRACESTATE_BYTES
MaxTraceStateMembers = MAX_TRACESTATE_MEMBERS
MaxBaggageMembers = MAX_BAGGAGE_MEMBERS
MaxBaggageBytes = MAX_BAGGAGE_BYTES
MaxPropagationCausalLinks = MAX_PROPAGATION_CAUSAL_LINKS
MaxWorkerEnvelopeDomainRefs = MAX_WORKER_ENVELOPE_DOMAIN_REFS
MaxIDLength = MAX_ID_LENGTH
MaxSessionIDLength = MAX_SESSION_ID_LENGTH
RefTypeValues = REF_TYPES
CausalEdgeValues = CAUSAL_EDGES
EffectCertaintyValues = EFFECT_CERTAINTIES
EffectCertainties = EFFECT_CERTAINTIES
WorldStateKindValues = WORLD_STATE_KINDS
WorldBasisStatusValues = WORLD_BASIS_STATUSES
RealBasisAllowedKindValues = REAL_BASIS_ALLOWED_KINDS
RefTypeScope = "scope"
RefTypeCorrelation = "correlation"
RefTypeSession = "session"
RefTypeProcess = "process"
RefTypeCheckpoint = "checkpoint"
RefTypeRun = "run"
RefTypeEvent = "event"
RefTypeNamespace = "namespace"
RefTypeRegistryAgent = "registryAgent"
RefTypePrincipal = "principal"
RefTypeInstance = "instance"
RefTypePolicyEvaluation = "policyEvaluation"
RefTypePolicyDecision = "policyDecision"
RefTypeApproval = "approval"
RefTypeGrant = "grant"
RefTypeHumanDecision = "humanDecision"
RefTypeEffect = "effect"
RefTypeReceipt = "receipt"
RefTypeOperation = "operation"
RefTypeTwin = "twin"
RefTypeAssertion = "assertion"
RefTypeSnapshot = "snapshot"
RefTypeSandbox = "sandbox"
RefTypeExternal = "external"
EdgeTriggeredBy = "triggered-by"
EdgeRetryOf = "retry-of"
EdgeResumeOf = "resume-of"
EdgeCompensates = "compensates"
EdgeAuthorizedBy = "authorized-by"
EdgeApprovedBy = "approved-by"
EdgeHumanDecidedBy = "human-decided-by"
EdgeEvaluatedBy = "evaluated-by"
EdgeObserves = "observes"
EdgeLinksRun = "links-run"
EffectNotStarted = "not-started"
EffectProvenNoEffect = "proven-no-effect"
EffectCommitted = "committed"
EffectUnknown = "unknown"
WorldObserved = "observed"
WorldReported = "reported"
WorldDerived = "derived"
WorldInferred = "inferred"
WorldPredicted = "predicted"
WorldSimulated = "simulated"
BasisReady = "ready"
BasisStale = "stale"
BasisUnknown = "unknown"
BasisConflicted = "conflicted"

__all__ = [
    "AegivelaMapping",
    "AegivelaRecord",
    "BasisConflicted",
    "BasisReady",
    "BasisStale",
    "BasisUnknown",
    "CausalEdgeValues",
    "CausalLink",
    "CorrelationDict",
    "CorrelationError",
    "EIDOVELAContext",
    "EIDOVELAContextMapping",
    "ERR_CONFLICT",
    "ERR_INVALID",
    "ERROR_CODE_CONFLICT",
    "ERROR_CODE_INVALID",
    "EdgeApprovedBy",
    "EdgeAuthorizedBy",
    "EdgeCompensates",
    "EdgeEvaluatedBy",
    "EdgeHumanDecidedBy",
    "EdgeLinksRun",
    "EdgeObserves",
    "EdgeResumeOf",
    "EdgeRetryOf",
    "EdgeTriggeredBy",
    "EffectCertainties",
    "EffectCertaintyValues",
    "EffectCommitted",
    "EffectNotStarted",
    "EffectProvenNoEffect",
    "EffectUnknown",
    "Envelope",
    "Error",
    "ErrorCodeConflict",
    "ErrorCodeInvalid",
    "HostContext",
    "KelivelaRecord",
    "MCPMetaKey",
    "MCP_META_KEY",
    "MaxBaggageBytes",
    "MaxBaggageMembers",
    "MaxCausalLinks",
    "MaxDomainRefs",
    "MaxEnvelopeBytes",
    "MaxIDLength",
    "MaxPropagationCausalLinks",
    "MaxPropagationLinks",
    "MaxRefIDLength",
    "MaxRefSourceLength",
    "MaxRefTypeLength",
    "MaxRefVersionLength",
    "MaxSessionIDLength",
    "MaxSnapshotBytes",
    "MaxTraceStateBytes",
    "MaxTraceStateMembers",
    "MaxWorkerEnvelopeDomainRefs",
    "NomivelaEvidence",
    "Observation",
    "OntovelaAssertionMapping",
    "OntovelaAssertionRecord",
    "OntovelaEffectMapping",
    "OntovelaEffectRecord",
    "PROFILE",
    "PROFILE_NAME",
    "PROPAGATION_KIND",
    "PROPAGATION_VERSION",
    "ProfileName",
    "Projection",
    "ProjectionOptions",
    "PropagationKind",
    "PropagationVersion",
    "REAL_BASIS_ALLOWED_KINDS",
    "REF_TYPES",
    "RealBasisAllowedKindValues",
    "Ref",
    "RefTypeApproval",
    "RefTypeAssertion",
    "RefTypeCheckpoint",
    "RefTypeCorrelation",
    "RefTypeEffect",
    "RefTypeEvent",
    "RefTypeExternal",
    "RefTypeGrant",
    "RefTypeHumanDecision",
    "RefTypeInstance",
    "RefTypeNamespace",
    "RefTypeOperation",
    "RefTypePolicyDecision",
    "RefTypePolicyEvaluation",
    "RefTypePrincipal",
    "RefTypeProcess",
    "RefTypeReceipt",
    "RefTypeRegistryAgent",
    "RefTypeRun",
    "RefTypeSandbox",
    "RefTypeScope",
    "RefTypeSession",
    "RefTypeSnapshot",
    "RefTypeTwin",
    "RefTypeValues",
    "RetryDecision",
    "RetryInput",
    "RheovelaMapping",
    "RheovelaRecord",
    "SPEC_VERSION",
    "SpecVersion",
    "Snapshot",
    "SymbivelaRecord",
    "TraceParent",
    "TraceStateMember",
    "WORLD_BASIS_STATUSES",
    "WORLD_STATE_KINDS",
    "WorldBasisStatusValues",
    "WorldDerived",
    "WorldInferred",
    "WorldObserved",
    "WorldPredicted",
    "WorldReported",
    "WorldSimulated",
    "WorldStateKindValues",
    "conflict",
    "error_code",
    "invalid",
    "wrap",
]
