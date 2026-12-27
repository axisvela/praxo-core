from ._candidate_host import CandidateHost as Host, build_host
from ._candidate_resources import PartialResourceError
from ._delegation_candidate import (
    CandidateDelegationManager as DelegationManager,
    _CandidateNode as Node,
    new_root,
)
from ._delegation_candidate_input import (
    CandidateLimits as Limits,
    DelegationBudgetError,
    DelegationCancelledError,
    DelegationCandidateError as DelegationError,
    DelegationDepthError,
    DelegationInputError,
    DelegationParentError,
    DelegationPolicyDeniedError,
    DelegationQueueFullError,
    DelegationReservationError,
    DelegationResetError,
    DelegationScopeError,
    parse_limits,
)
from ._portable_candidate import (
    CandidateBindings as Bindings,
    CandidateReport as AssemblyReport,
    MCPBindingAbsent,
    MCPPlan,
    load_candidate as load,
)
from ._portable_validation import Diagnostic, PortableConfigError
from .portable_config import (
    Bindings as HostBindings,
    ExtensionInstaller,
    ExtensionPlan,
    MCPServerBinding,
    ModelHints,
)

SPEC_VERSION = "0.4.0"

__all__ = [
    "SPEC_VERSION", "Host", "build_host", "Bindings", "HostBindings",
    "AssemblyReport", "load", "Diagnostic", "PortableConfigError",
    "ModelHints", "ExtensionInstaller", "ExtensionPlan", "MCPServerBinding",
    "MCPBindingAbsent", "MCPPlan", "PartialResourceError", "Limits",
    "Node", "DelegationManager", "new_root", "parse_limits", "DelegationError",
    "DelegationBudgetError", "DelegationCancelledError", "DelegationDepthError",
    "DelegationInputError", "DelegationParentError", "DelegationPolicyDeniedError",
    "DelegationQueueFullError", "DelegationReservationError",
    "DelegationResetError", "DelegationScopeError",
]
