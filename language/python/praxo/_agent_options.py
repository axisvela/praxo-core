from __future__ import annotations

import copy
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from .agent import AgentOptions


def _copy_options(options: AgentOptions) -> AgentOptions:
    options = copy.copy(options)
    options.memory_files = list(options.memory_files)
    options.middleware = list(options.middleware)
    options.model_middleware = list(options.model_middleware)
    options.allowed_tools = list(options.allowed_tools)
    options.interrupt_on = set(options.interrupt_on)
    if options.scope is not None:
        options.scope = copy.copy(options.scope)
        options.scope.names = list(options.scope.names)
    if options.context is not None:
        options.context = copy.copy(options.context)
    if options.response_format is not None:
        options.response_format = copy.copy(options.response_format)
        options.response_format.schema = copy.deepcopy(options.response_format.schema)
    return options
