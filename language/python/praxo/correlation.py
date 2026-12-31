from __future__ import annotations

import itertools
import time
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass
from typing import Any, Iterator

from . import _correlation_mapping as _mapping
from . import _correlation_model as _model
from . import _correlation_propagation as _propagation
from . import _correlation_transitions as _transitions
from . import _correlation_types as _types
from . import _correlation_world as _world
from ._correlation_mapping import *
from ._correlation_model import *
from ._correlation_propagation import *
from ._correlation_transitions import *
from ._correlation_types import *
from ._correlation_world import *

_run_sequence = itertools.count(1)


@dataclass(frozen=True)
class ExecutionCorrelation:
    run_id: str
    root_run_id: str
    parent_run_id: str
    session_id: str


_CORRELATION: ContextVar[ExecutionCorrelation | None] = ContextVar(
    "praxo_execution_correlation", default=None
)
_SNAPSHOT: ContextVar[Any | None] = ContextVar(
    "praxo_correlation_snapshot", default=None
)


def current_correlation() -> ExecutionCorrelation | None:
    return _CORRELATION.get()


@contextmanager
def _correlation_scope(correlation: ExecutionCorrelation) -> Iterator[None]:
    token = _CORRELATION.set(correlation)
    try:
        yield
    finally:
        _CORRELATION.reset(token)


def _new_run_id() -> str:
    return f"run-{time.time_ns()}-{next(_run_sequence)}"


def _run_correlation(run_id: str, session_id: str) -> ExecutionCorrelation:
    parent = current_correlation()
    return ExecutionCorrelation(
        run_id=run_id,
        root_run_id=(
            parent.root_run_id
            if parent is not None and parent.root_run_id
            else run_id
        ),
        parent_run_id=parent.run_id if parent is not None else "",
        session_id=session_id,
    )


def current_snapshot() -> Any | None:
    value = _SNAPSHOT.get()
    return None if value is None else Snapshot(value)


def from_context() -> tuple[Any | None, bool]:
    value = _SNAPSHOT.get()
    return (None, False) if value is None else (Snapshot(value), True)


@contextmanager
def use_snapshot(
    snapshot: Any, untrusted: bool = False
) -> Iterator[Any]:
    validated = validate_snapshot(snapshot, untrusted=untrusted)
    token = _SNAPSHOT.set(validated)
    try:
        yield Snapshot(validated)
    finally:
        _SNAPSHOT.reset(token)


with_snapshot = use_snapshot
snapshot_scope = use_snapshot
validate_snapshot_untrusted = _types.validate_snapshot_untrusted
validate = _types.validate_snapshot
validate_id = _types.valid_id
validate_ref_untrusted = lambda ref, expected=None: validate_ref(
    ref, expected, untrusted=True
)
validate_link_untrusted = lambda link: validate_link(link, untrusted=True)
new_id = _types.new_id

StartRun = start_run
StartAction = start_action
StartAttempt = start_attempt
AuthorizeRetry = authorize_retry
ResumeRun = resume_run
AddCausalLink = add_causal_link
AddDomainRef = add_domain_ref
ResolveContext = resolve_context
Project = project
ValidateID = validate_id
ValidateSnapshot = validate_snapshot
ValidateSnapshotUntrusted = validate_snapshot_untrusted
ValidateRef = validate_ref
ValidateLink = validate_link
ProjectRef = project_ref
EncodeSnapshot = encode_snapshot
DecodeSnapshot = decode_snapshot
EncodeObservation = encode_observation
EncodeObservationFromTraceParent = encode_observation_from_traceparent
DecodeObservation = decode_observation
ValidateTraceParent = validate_traceparent
FormatTraceParent = format_traceparent
ValidateTraceState = validate_tracestate
FormatTraceState = format_tracestate
EncodeEnvelope = encode_envelope
DecodeEnvelope = decode_envelope
MarshalWorker = encode_worker
UnmarshalWorker = decode_worker
EncodeMCPMeta = encode_mcp_meta
DecodeMCPMeta = decode_mcp_meta
AdoptContext = adopt_context
AdoptWorker = adopt_worker_context
AdoptMCPMeta = adopt_mcp_context
MapRef = map_ref
MapNomivelaEvidence = map_nomivela_evidence
MapEIDOVELAContext = map_eidovela_context
MapSymbivelaRecord = map_symbivela_record
MapRheovelaRecord = map_rheovela_record
MapAegivelaRecord = map_aegivela_record
MapHarmovelaEnvelope = map_harmovela_envelope
MapOntovelaAssertion = map_ontovela_assertion
MapOntovelaEffect = map_ontovela_effect
MapKelivelaRecord = map_kelivela_record
ErrorCode = error_code

_GO_ALIASES = {
    "StartRun", "StartAction", "StartAttempt", "AuthorizeRetry", "ResumeRun",
    "AddCausalLink", "AddDomainRef", "ResolveContext", "Project",
    "ValidateID", "ValidateSnapshot", "ValidateSnapshotUntrusted",
    "ValidateRef", "ValidateLink", "ProjectRef", "EncodeSnapshot",
    "DecodeSnapshot", "EncodeObservation",
    "EncodeObservationFromTraceParent", "DecodeObservation",
    "ValidateTraceParent", "FormatTraceParent", "ValidateTraceState",
    "FormatTraceState", "EncodeEnvelope", "DecodeEnvelope", "MarshalWorker",
    "UnmarshalWorker", "EncodeMCPMeta", "DecodeMCPMeta", "AdoptContext",
    "AdoptWorker", "AdoptMCPMeta", "MapRef", "MapNomivelaEvidence",
    "MapEIDOVELAContext", "MapSymbivelaRecord", "MapRheovelaRecord",
    "MapAegivelaRecord", "MapHarmovelaEnvelope", "MapOntovelaAssertion",
    "MapOntovelaEffect", "MapKelivelaRecord", "ErrorCode",
}
_LOCAL_EXPORTS = {
    "ExecutionCorrelation", "current_correlation", "current_snapshot",
    "from_context", "use_snapshot", "with_snapshot", "snapshot_scope",
    "validate_snapshot_untrusted", "validate", "validate_id",
    "validate_ref_untrusted", "validate_link_untrusted",
    "validate_causal_link", "new_id", "StartRun", "StartAction",
    "StartAttempt", "AuthorizeRetry", "ResumeRun", "AddCausalLink",
    "AddDomainRef", "ResolveContext", "Project", "ValidateID",
    "ValidateSnapshot", "ValidateSnapshotUntrusted", "ValidateRef",
    "ValidateLink", "ProjectRef", "EncodeSnapshot", "DecodeSnapshot",
    "EncodeObservation", "EncodeObservationFromTraceParent",
    "DecodeObservation", "ValidateTraceParent", "FormatTraceParent",
    "ValidateTraceState", "FormatTraceState", "EncodeEnvelope",
    "DecodeEnvelope", "MarshalWorker", "UnmarshalWorker", "EncodeMCPMeta",
    "DecodeMCPMeta", "AdoptContext", "AdoptWorker", "AdoptMCPMeta",
    "MapRef", "MapNomivelaEvidence", "MapEIDOVELAContext",
    "MapSymbivelaRecord", "MapRheovelaRecord", "MapAegivelaRecord",
    "MapHarmovelaEnvelope", "MapOntovelaAssertion", "MapOntovelaEffect",
    "MapKelivelaRecord", "ErrorCode",
}
__all__ = sorted(
    _LOCAL_EXPORTS
    | set(_model.__all__)
    | set(_types.__all__)
    | set(_transitions.__all__)
    | set(_propagation.__all__)
    | set(_mapping.__all__)
    | set(_world.__all__)
)
