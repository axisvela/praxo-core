from __future__ import annotations

import re


SPEC_VERSION = "0.5.0"
PROFILE_NAME = "execution-correlation"
PROPAGATION_VERSION = "0.5.0"
PROPAGATION_KIND = "praxo/correlation"
MCP_META_KEY = "praxo.correlation/0.5.0"
ERROR_CODE_INVALID = "AGENT_CORRELATION_INVALID"
ERROR_CODE_CONFLICT = "AGENT_CORRELATION_CONFLICT"
MAX_SNAPSHOT_BYTES = 4096
MAX_ENVELOPE_BYTES = 4096
MAX_PROPAGATION_LINKS = 16
MAX_DOMAIN_REFS = 32
MAX_CAUSAL_LINKS = 16
MAX_REF_ID_LENGTH = 256
MAX_REF_SOURCE_LENGTH = 64
MAX_REF_TYPE_LENGTH = 64
MAX_REF_VERSION_LENGTH = 64
MAX_TRACESTATE_BYTES = 512
MAX_TRACESTATE_MEMBERS = 32
MAX_BAGGAGE_MEMBERS = 4
MAX_BAGGAGE_BYTES = 1024
MAX_PROPAGATION_CAUSAL_LINKS = 8
MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8
MAX_ID_LENGTH = 128
MAX_SESSION_ID_LENGTH = 128

REF_TYPES = (
    "scope", "correlation", "session", "process", "checkpoint", "run", "event",
    "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
    "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
    "operation", "twin", "assertion", "snapshot", "sandbox", "external",
)
CAUSAL_EDGES = {
    "triggered-by": ("event", "operation", "process"),
    "retry-of": ("run", "operation"),
    "resume-of": ("run", "checkpoint"),
    "compensates": ("effect", "operation"),
    "authorized-by": ("policyDecision",),
    "approved-by": ("approval",),
    "human-decided-by": ("humanDecision",),
    "evaluated-by": ("policyEvaluation",),
    "observes": ("effect", "receipt", "assertion"),
    "links-run": ("run",),
}
EFFECT_CERTAINTIES = ("not-started", "proven-no-effect", "committed", "unknown")
WORLD_STATE_KINDS = (
    "observed", "reported", "derived", "inferred", "predicted", "simulated",
)
WORLD_BASIS_STATUSES = ("ready", "stale", "unknown", "conflicted")
REAL_BASIS_ALLOWED_KINDS = ("observed", "reported", "derived")
OBSERVATION_LIFECYCLE_MODES = ("legacy-event-projection", "lifecycle-v1")
OBSERVATION_SPAN_NAMES = {
    "run": "agent.run",
    "policy": "policy.evaluate",
    "modelAction": "model.generate",
    "modelAttempt": "model.attempt",
    "toolAction": "tool.invoke",
    "toolAttempt": "tool.attempt",
}
OBSERVATION_LIFECYCLE_METRICS = (
    "praxo.execution.runs",
    "praxo.execution.run.duration",
    "praxo.execution.attempts",
)
OBSERVATION_PRIVACY_EXCLUDED = (
    "scopeRef", "tenantId", "grant", "approvalToken", "prompt", "arguments",
    "output", "result", "credentials", "providerBody", "errorMessage",
)

SOURCE_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")
REF_TYPE_RE = re.compile(r"^[a-z][a-zA-Z0-9]{0,63}$")
ID_RE = re.compile(r"^[A-Za-z0-9._:-]{1,128}$")
UUIDV4_RE = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
)


PROFILE = {
    "specVersion": SPEC_VERSION,
    "profile": PROFILE_NAME,
    "idRules": {
        "generatedFormat": "uuidv4-lower-hyphenated",
        "generatedRegex": UUIDV4_RE.pattern,
        "hostOpaqueRegex": ID_RE.pattern,
        "allowHostOpaqueLegacyIds": True,
        "forbidControlCharacters": True,
        "maxIdLength": MAX_ID_LENGTH,
    },
    "limits": {
        "maxSnapshotBytes": MAX_SNAPSHOT_BYTES,
        "maxEnvelopeBytes": MAX_ENVELOPE_BYTES,
        "maxPropagationLinks": MAX_PROPAGATION_LINKS,
        "maxDomainRefs": MAX_DOMAIN_REFS,
        "maxCausalLinks": MAX_CAUSAL_LINKS,
        "maxRefIdLength": MAX_REF_ID_LENGTH,
        "maxRefSourceLength": MAX_REF_SOURCE_LENGTH,
        "maxRefTypeLength": MAX_REF_TYPE_LENGTH,
        "maxRefVersionLength": MAX_REF_VERSION_LENGTH,
        "maxTracestateBytes": MAX_TRACESTATE_BYTES,
        "maxTracestateMembers": MAX_TRACESTATE_MEMBERS,
        "maxBaggageMembers": MAX_BAGGAGE_MEMBERS,
        "maxBaggageBytes": MAX_BAGGAGE_BYTES,
        "maxPropagationCausalLinks": MAX_PROPAGATION_CAUSAL_LINKS,
        "maxWorkerEnvelopeDomainRefs": MAX_WORKER_ENVELOPE_DOMAIN_REFS,
    },
    "ref": {
        "requiredKeys": ["source", "type", "id"],
        "optionalKeys": ["version", "verified"],
        "allowedKeys": ["source", "type", "id", "version", "verified"],
        "types": list(REF_TYPES),
    },
    "snapshot": {
        "fields": [
            "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
            "sessionId", "scopeRef", "correlationRef", "sessionRef",
            "processRef", "checkpointRef", "domainRefs", "causalLinks",
        ],
        "stringFields": [
            "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
            "sessionId",
        ],
        "refFields": {
            "scopeRef": ["scope"],
            "correlationRef": ["correlation"],
            "sessionRef": ["session"],
            "processRef": ["process"],
            "checkpointRef": ["checkpoint"],
        },
    },
    "causalEdges": {key: list(value) for key, value in CAUSAL_EDGES.items()},
    "propagation": {
        "version": PROPAGATION_VERSION,
        "kind": PROPAGATION_KIND,
        "modes": ["observation", "worker", "mcp-meta"],
        "mcpMetaKey": MCP_META_KEY,
        "traceparentVersion": "00",
        "strictLowercaseHex": True,
        "rejectAllZeroTraceId": True,
        "rejectAllZeroSpanId": True,
        "baggageDefault": "off",
        "scopeRefInCrossProcessPayload": False,
        "attemptIdInCrossProcessPayload": False,
        "refVerifiedInCrossProcessPayload": False,
    },
    "world": {
        "stateKinds": list(WORLD_STATE_KINDS),
        "basisStatuses": list(WORLD_BASIS_STATUSES),
        "realBasisAllowedKinds": list(REAL_BASIS_ALLOWED_KINDS),
        "effectCertaintyValues": list(EFFECT_CERTAINTIES),
        "resolutionPolicy": "bitemporal-v1",
    },
}


__all__ = [
    "CAUSAL_EDGES",
    "EFFECT_CERTAINTIES",
    "ERROR_CODE_CONFLICT",
    "ERROR_CODE_INVALID",
    "ID_RE",
    "MAX_BAGGAGE_BYTES",
    "MAX_BAGGAGE_MEMBERS",
    "MAX_CAUSAL_LINKS",
    "MAX_DOMAIN_REFS",
    "MAX_ENVELOPE_BYTES",
    "MAX_ID_LENGTH",
    "MAX_PROPAGATION_CAUSAL_LINKS",
    "MAX_PROPAGATION_LINKS",
    "MAX_REF_ID_LENGTH",
    "MAX_REF_SOURCE_LENGTH",
    "MAX_REF_TYPE_LENGTH",
    "MAX_REF_VERSION_LENGTH",
    "MAX_SESSION_ID_LENGTH",
    "MAX_SNAPSHOT_BYTES",
    "MAX_TRACESTATE_BYTES",
    "MAX_TRACESTATE_MEMBERS",
    "MAX_WORKER_ENVELOPE_DOMAIN_REFS",
    "MCP_META_KEY",
    "OBSERVATION_LIFECYCLE_METRICS",
    "OBSERVATION_LIFECYCLE_MODES",
    "OBSERVATION_PRIVACY_EXCLUDED",
    "OBSERVATION_SPAN_NAMES",
    "PROFILE",
    "PROFILE_NAME",
    "PROPAGATION_KIND",
    "PROPAGATION_VERSION",
    "REAL_BASIS_ALLOWED_KINDS",
    "REF_TYPE_RE",
    "REF_TYPES",
    "SOURCE_RE",
    "SPEC_VERSION",
    "UUIDV4_RE",
    "WORLD_BASIS_STATUSES",
    "WORLD_STATE_KINDS",
]
