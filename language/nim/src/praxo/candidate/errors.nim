import std/json
import std/tables

import ../errors

type
  CandidateError* = ref object of CatchableError
    code*: string
    category*: string
    operation*: string
    cause*: ref CatchableError
    secondaryErrors*: seq[ref CatchableError]

proc attachSecondary*(primary: ref CatchableError, secondary: ref CatchableError) =
  if primary.isNil or secondary.isNil or primary == secondary:
    return
  if primary of CandidateError:
    let target = cast[CandidateError](primary)
    for existing in target.secondaryErrors:
      if existing == secondary:
        return
    target.secondaryErrors.add(secondary)

proc secondaryErrorsOf*(error: ref CatchableError): seq[ref CatchableError] =
  if not error.isNil and error of CandidateError:
    return cast[CandidateError](error).secondaryErrors
  return @[]

let knownBoundaries = {
  "AGENT_MODEL_REQUIRED": ("configuration", "run.validate"),
  "AGENT_POLICY_REQUIRED": ("configuration", "run.validate"),
  "AGENT_TOOL_SCOPE_REQUIRED": ("configuration", "run.validate"),
  "AGENT_INVALID_OPTIONS": ("configuration", "run.validate"),
  "AGENT_POLICY_DENIED": ("governance", "policy.authorize"),
  "AGENT_TOOL_NOT_ALLOWED": ("governance", "tool.authorize"),
  "AGENT_TOOL_NOT_SELECTED": ("governance", "tool.authorize"),
  "AGENT_INTERRUPT_UNHANDLED": ("configuration", "approval.decide"),
  "AGENT_INTERRUPT_DECISION_INVALID": ("governance", "approval.decide"),
  "TOOL_NOT_FOUND": ("tool", "tool.resolve"),
  "TOOL_RESULT": ("tool", "tool.result"),
  "AGENT_MAX_STEPS": ("resource", "run.execute"),
  "AGENT_MAX_TOKENS": ("resource", "run.execute"),
  "AGENT_CONTEXT_BUDGET": ("resource", "context.prepare"),
  "AGENT_TOOL_CALL_LIMIT": ("resource", "tool.invoke"),
  "AGENT_SUBAGENT_UPDATE_UNSUPPORTED": ("lifecycle", "subagent.update"),
  "AGENT_RUBRIC_FAILED": ("governance", "evaluation.grade"),
  "CHECKPOINT_TYPE_NOT_ALLOWED": ("governance", "checkpoint.decode"),
  "HTTP_BODY_TOO_LARGE": ("resource", "http.read"),
  "PLUGIN_NOT_ACTIVE": ("lifecycle", "plugin.transition"),
  "PLUGIN_INVALID_TRANSITION": ("lifecycle", "plugin.transition"),
  "PLUGIN_DRAIN_TIMEOUT": ("lifecycle", "plugin.drain"),
  "PLUGIN_DRAIN_CANCELED": ("lifecycle", "plugin.drain"),
  "PLUGIN_INFLIGHT_UNDERFLOW": ("internal", "plugin.release"),
  "AGENT_ABORTED": ("lifecycle", "run.execute"),
  "AGENT_MIDDLEWARE": ("internal", "middleware.invoke"),
  "AGENT_STREAM": ("lifecycle", ""),
  "AGENT_OFFLOAD": ("internal", "tool.result"),
  "PRAXO_ERROR": ("internal", "run.execute"),
  "CHECKPOINT_ERROR": ("lifecycle", "checkpoint.store"),
  "PLUGIN_INVALID_MANIFEST": ("configuration", "plugin.validate"),
  "MCP_ERROR": ("transport", "mcp.call"),
  "MCP_PROTOCOL": ("transport", "mcp.call"),
  "MCP_TRANSPORT": ("transport", "mcp.call"),
  "MCP_HANDSHAKE": ("transport", "mcp.call"),
  "MCP_PAGINATION": ("transport", "mcp.call"),
  "MCP_DUPLICATE_TOOL": ("configuration", "mcp.call"),
  "MCP_TOOL_ERROR": ("tool", "mcp.call"),
  "MCP_RPC": ("transport", "mcp.call"),
  "MCP_TIMEOUT": ("transport", "mcp.call"),
  "MCP_CLOSED": ("lifecycle", "mcp.call"),
  "MCP_CANCELLED": ("lifecycle", "mcp.call"),
  "AGENT_POLICY_FAILED": ("governance", "policy.authorize"),
  "AGENT_MODEL_FAILED": ("model", ""),
  "TOOL_ARGUMENTS_INVALID": ("tool", "tool.validate"),
  "TOOL_INVOCATION_FAILED": ("tool", "tool.invoke"),
  "AGENT_DEADLINE_EXCEEDED": ("lifecycle", ""),
  "MIDDLEWARE_FAILED": ("internal", "middleware.invoke"),
  "HOOK_FAILED": ("internal", "hook.invoke"),
  "SINK_DELIVERY_FAILED": ("transport", "sink.emit"),
  "STREAM_DELIVERY_FAILED": ("transport", "stream.deliver"),
  "EXECUTION_CLEANUP_FAILED": ("lifecycle", "run.cleanup"),
  "EXECUTION_INTERNAL": ("internal", "run.execute"),
  "AGENT_MODEL_CALL_LIMIT": ("resource", ""),
  "AGENT_STRUCTURED_OUTPUT": ("model", ""),
  "AGENT_CANCELLED": ("lifecycle", ""),
  "POLICY_ERROR": ("governance", ""),
  "AGENT_APPROVAL_DENIED": ("governance", ""),
  "MODEL_CONFIG": ("configuration", "run.validate"),
  "MODEL_HTTP": ("transport", ""),
  "MODEL_RESPONSE": ("model", ""),
  "MODEL_STREAM": ("model", "model.stream"),
  "MODEL_OPERATION_UNSUPPORTED": ("model", "")
}.toTable

let multiBoundaries = {
  "AGENT_APPROVAL_DENIED": @["approval.decide", "tool.authorize"],
  "POLICY_ERROR": @["policy.authorize", "run.validate"],
  "AGENT_CANCELLED": @["run.execute", "model.generate", "model.stream", "tool.invoke"],
  "AGENT_DEADLINE_EXCEEDED": @["run.execute", "model.generate", "model.stream", "tool.invoke"],
  "AGENT_STREAM": @["model.stream", "stream.deliver"],
  "AGENT_MODEL_CALL_LIMIT": @["model.generate", "model.stream"],
  "AGENT_STRUCTURED_OUTPUT": @["model.generate", "model.stream", "middleware.invoke"],
  "MODEL_HTTP": @["model.generate", "model.stream"],
  "MODEL_RESPONSE": @["model.generate", "model.stream"],
  "MODEL_OPERATION_UNSUPPORTED": @["model.generate", "model.stream"],
  "AGENT_MODEL_FAILED": @["model.generate", "model.stream"]
}.toTable

let fallbackBoundaries = {
  "run.validate": ("AGENT_INVALID_OPTIONS", "configuration"),
  "policy.authorize": ("AGENT_POLICY_FAILED", "governance"),
  "model.generate": ("AGENT_MODEL_FAILED", "model"),
  "model.stream": ("AGENT_MODEL_FAILED", "model"),
  "tool.resolve": ("TOOL_NOT_FOUND", "tool"),
  "tool.invoke": ("TOOL_INVOCATION_FAILED", "tool"),
  "tool.result": ("TOOL_RESULT", "tool"),
  "middleware.invoke": ("MIDDLEWARE_FAILED", "internal"),
  "hook.invoke": ("HOOK_FAILED", "internal"),
  "sink.emit": ("SINK_DELIVERY_FAILED", "transport"),
  "stream.deliver": ("STREAM_DELIVERY_FAILED", "transport")
}.toTable

proc newCandidateError*(code, category, operation: string,
                        cause: ref CatchableError = nil): CandidateError =
  new(result)
  result.msg = code
  result.code = code
  result.category = category
  result.operation = operation
  result.cause = cause

proc fail*(code, category, operation: string) {.noreturn.} =
  raise newCandidateError(code, category, operation)

proc classify*(error: ref CatchableError, operation: string): CandidateError =
  if error of CandidateError:
    return CandidateError(error)
  var code = ""
  if error of PraxoError:
    code = errorCode(error)
  if code.len > 0 and knownBoundaries.hasKey(code):
    let entry = knownBoundaries[code]
    if entry[1].len > 0:
      return newCandidateError(code, entry[0], entry[1], error)
    if multiBoundaries.hasKey(code) and operation in multiBoundaries[code]:
      return newCandidateError(code, entry[0], operation, error)
  if fallbackBoundaries.hasKey(operation):
    let entry = fallbackBoundaries[operation]
    return newCandidateError(entry[0], entry[1], operation, error)
  return newCandidateError("EXECUTION_INTERNAL", "internal", "run.execute", error)

proc asCandidate*(error: ref CatchableError, operation: string): CandidateError =
  if error of CandidateError:
    return CandidateError(error)
  return classify(error, operation)

proc projection*(error: CandidateError): JsonNode =
  result = newJObject()
  result["code"] = %error.code
  result["category"] = %error.category
  result["operation"] = %error.operation

proc project*(error: ref CatchableError): JsonNode =
  if error of CandidateError:
    return projection(CandidateError(error))
  return projection(classify(error, "run.execute"))

template boundary*(operation: string, body: untyped): untyped =
  block:
    try:
      body
    except CandidateError:
      raise
    except CatchableError as error:
      raise classify(error, operation)
