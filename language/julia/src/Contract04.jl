module Contract04

using ..Errors: PraxoError
import ..Json
import ..Models: AbstractModel, generate, Action, Decision, ToolCall, ToolSpec,
                 Message, Roles, Session, RunResult, Request, Response
import ..AgentRuntime: AbstractTool, AbstractPolicy, authorize, invoke,
                       tool_name, tool_description, tool_parameters,
                       tool_risk, tool_spec, AgentOptions, FuncTool,
                       ToolRegistry
import ..Candidate

export SUPPORTED_CONTRACT, LEGACY_CONTRACT, Diagnostic, ConfigError,
       ParseResult, McpServerBinding, McpPlan, McpAbsentException,
       PartialResourceException, ExtensionPlan, ExtensionInstaller,
       ModelHints, Bindings, FunctionPolicy, AssemblyReport, AssemblyHandle,
       validate, validate_bytes, validate_file, parse_config, load, assemble,
       run, release, report, revision, definition_digest, mcp_resources,
       DelegationManager, NodeHandle, Reservation, AdmissionResult,
       ReservationResult, DelegationTask, TaskOutcome, root, admit, reserve,
       dispatch, call, cancel, snapshot, status, effects, launch_agent,
       run_child, await_task, pause!, resume!

include("contract04/JsonStrict.jl")
include("contract04/Sha256.jl")
include("contract04/Types.jl")
include("contract04/Schema.jl")
include("contract04/Lifecycle.jl")
include("contract04/Config.jl")
include("contract04/DelegationState.jl")
include("contract04/DelegationAgent.jl")

end
