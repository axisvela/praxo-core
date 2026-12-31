module PraxoCore

include("PraxoHttp.jl")
using .PraxoHttp

include("Json.jl")
include("ToolCall.jl")
include("JsonSchema.jl")
include("Plugin.jl")
include("PluginProcess.jl")
include("Errors.jl")
include("Execution.jl")
include("Lifecycle.jl")
include("Models.jl")
include("Hitl.jl")
include("Retriever.jl")
include("Delegation.jl")
include("Runtime.jl")
include("adapters/Harmovela.jl")
include("Middleware.jl")
include("Agent.jl")
include("adapters/OpenAICompatible.jl")
include("adapters/Anthropic.jl")
include("adapters/Gemini.jl")
include("adapters/Mcp.jl")
include("Candidate.jl")
include("Contract04.jl")
include("Correlation.jl")
include("adapters/Otel.jl")

using .Models
using .Hitl
using .Retrieval
using .Delegation
using .Runtime
using .Harmovela
using .Otel
using .Middleware
using .AgentRuntime
using .OpenAICompatible
using .Anthropic
using .Gemini
using .Mcp
using .PluginProcess
using .Errors
using .Execution

const SPEC_VERSION = "0.5.0"
spec_version() = SPEC_VERSION

export SPEC_VERSION, spec_version, Contract04
export Json, ParsedToolCall, ToolCallParser
export with_deadline, current_deadline, remaining_time, deadline_expired,
       deadline_owned, deadline_active
export ExecutionCorrelation, current_correlation
export OutcomeRecord, OutcomeLedger, MemoryOutcomeLedger, outcome_record,
       validate_outcome_record, record_outcome!, load_outcome, all_records
export secondary_errors, attach_secondary!
export ValidationError, JsonSchema
export PluginManifest, Plugin
export ProcessConfig, ProcessHost, start_plugin!, invoke_plugin, stop_plugin!, close_plugin!
export ContentBlock, ToolCall, Message, ToolSpec, Usage, Request, Response, message_dict
export Session, RunResult, MemoryRecord, PathGrant, Action, Decision, Event, Roles, StreamKinds
export StreamPart, STREAM_VALUES, STREAM_UPDATES, STREAM_MESSAGES, STREAM_TASKS
export STREAM_DEBUG, STREAM_CHECKPOINT
export AbstractSink, MultiSink, FilterSink, MemoryStore, CheckpointAllowlist, PathChecker
export HarmovelaSink, harmovela_sink
export OtelSink, otel_sink, OtelMetrics, otel_metrics, record_failure
export Document, FuncRetriever, Retriever, func_retriever, retrieve_documents
export SubagentRequest, SubagentResult, SubagentTask, SubagentRunner
export subagent_request, subagent_result, subagent_run
export ContextBudget, AgentOptions, Agent, StaticModel, FuncTool, ToolRegistry, tool_spec
export AbstractPolicy, AbstractModel, AbstractMiddleware, PiiRedactor, PraxoError
export INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT, INTERRUPT_RESPOND
export Interrupt, InterruptDecision
export OpenAICompatibleModel, openai_compatible
export AnthropicModel, anthropic, GeminiModel, gemini
export McpClient, mcp_client, mcp_list_tools, mcp_call_tool, mcp_close!
run_agent(args...) = AgentRuntime.run(args...)
export run_agent
export put!, search, register!, marshal, unmarshal, check, allowed
export estimate_tokens, truncate_to_tokens, compact, emit, RunState
export ToolSelector, StructuredOutput, CallLimitMiddleware, ToolSelectionMiddleware
export PiiBlockPolicy, PiiMiddleware, PiiRedactedSink, ModelCall, ToolCallContext, ToolResult
export PII_FIELD_KEEP, PII_FIELD_DROP, PII_FIELD_REJECT
export redact, redact_value, redact_event_value, apply!, before_run!, before_model!, after_model!
export before_tool!, after_tool!, after_run!, fallback_model, generate, select

end
