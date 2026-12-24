local M = {}

local KNOWN = {
  ["AGENT_MAX_STEPS"] = { "resource", "run.execute" },
  ["AGENT_MAX_TOKENS"] = { "resource", "run.execute" },
  ["AGENT_APPROVAL_DENIED"] = { "governance", nil },
  ["AGENT_INTERRUPT_UNHANDLED"] = { "configuration", "approval.decide" },
  ["AGENT_CONTEXT_BUDGET"] = { "resource", "context.prepare" },
  ["AGENT_SUBAGENT_UPDATE_UNSUPPORTED"] = { "lifecycle", "subagent.update" },
  ["AGENT_RUBRIC_FAILED"] = { "governance", "evaluation.grade" },
  ["AGENT_INTERRUPT_DECISION_INVALID"] = { "governance", "approval.decide" },
  ["AGENT_MODEL_CALL_LIMIT"] = { "resource", nil },
  ["AGENT_TOOL_CALL_LIMIT"] = { "resource", "tool.invoke" },
  ["AGENT_STRUCTURED_OUTPUT"] = { "model", nil },
  ["AGENT_TOOL_NOT_SELECTED"] = { "governance", "tool.authorize" },
  ["CHECKPOINT_TYPE_NOT_ALLOWED"] = { "governance", "checkpoint.decode" },
  ["HTTP_BODY_TOO_LARGE"] = { "resource", "http.read" },
  ["PLUGIN_NOT_ACTIVE"] = { "lifecycle", "plugin.transition" },
  ["PLUGIN_INVALID_TRANSITION"] = { "lifecycle", "plugin.transition" },
  ["PLUGIN_DRAIN_TIMEOUT"] = { "lifecycle", "plugin.drain" },
  ["PLUGIN_DRAIN_CANCELED"] = { "lifecycle", "plugin.drain" },
  ["PLUGIN_INFLIGHT_UNDERFLOW"] = { "internal", "plugin.release" },
  ["AGENT_ABORTED"] = { "lifecycle", "run.execute" },
  ["AGENT_CANCELLED"] = { "lifecycle", nil },
  ["AGENT_INVALID_OPTIONS"] = { "configuration", "run.validate" },
  ["AGENT_POLICY_DENIED"] = { "governance", "policy.authorize" },
  ["AGENT_TOOL_NOT_ALLOWED"] = { "governance", "tool.authorize" },
  ["POLICY_ERROR"] = { "governance", nil },
  ["TOOL_NOT_FOUND"] = { "tool", "tool.resolve" },
  ["AGENT_MIDDLEWARE"] = { "internal", "middleware.invoke" },
  ["AGENT_STREAM"] = { "lifecycle", nil },
  ["MODEL_CONFIG"] = { "configuration", "run.validate" },
  ["MODEL_HTTP"] = { "transport", nil },
  ["MODEL_RESPONSE"] = { "model", nil },
  ["MODEL_STREAM"] = { "model", "model.stream" },
  ["TOOL_RESULT"] = { "tool", "tool.result" },
  ["AGENT_OFFLOAD"] = { "internal", "tool.result" },
  ["PRAXO_ERROR"] = { "internal", "run.execute" },
  ["CHECKPOINT_ERROR"] = { "lifecycle", "checkpoint.store" },
  ["PLUGIN_INVALID_MANIFEST"] = { "configuration", "plugin.validate" },
  ["MCP_ERROR"] = { "transport", "mcp.call" },
  ["MCP_PROTOCOL"] = { "transport", "mcp.call" },
  ["MCP_TRANSPORT"] = { "transport", "mcp.call" },
  ["MCP_HANDSHAKE"] = { "transport", "mcp.call" },
  ["MCP_PAGINATION"] = { "transport", "mcp.call" },
  ["MCP_DUPLICATE_TOOL"] = { "configuration", "mcp.call" },
  ["MCP_TOOL_ERROR"] = { "tool", "mcp.call" },
  ["MCP_RPC"] = { "transport", "mcp.call" },
  ["MCP_TIMEOUT"] = { "transport", "mcp.call" },
  ["MCP_CLOSED"] = { "lifecycle", "mcp.call" },
  ["MCP_CANCELLED"] = { "lifecycle", "mcp.call" },
  ["AGENT_MODEL_REQUIRED"] = { "configuration", "run.validate" },
  ["AGENT_POLICY_REQUIRED"] = { "configuration", "run.validate" },
  ["AGENT_TOOL_SCOPE_REQUIRED"] = { "configuration", "run.validate" },
  ["AGENT_POLICY_FAILED"] = { "governance", "policy.authorize" },
  ["AGENT_MODEL_FAILED"] = { "model", nil },
  ["MODEL_OPERATION_UNSUPPORTED"] = { "model", nil },
  ["TOOL_ARGUMENTS_INVALID"] = { "tool", "tool.validate" },
  ["TOOL_INVOCATION_FAILED"] = { "tool", "tool.invoke" },
  ["AGENT_DEADLINE_EXCEEDED"] = { "lifecycle", nil },
  ["MIDDLEWARE_FAILED"] = { "internal", "middleware.invoke" },
  ["HOOK_FAILED"] = { "internal", "hook.invoke" },
  ["SINK_DELIVERY_FAILED"] = { "transport", "sink.emit" },
  ["STREAM_DELIVERY_FAILED"] = { "transport", "stream.deliver" },
  ["EXECUTION_CLEANUP_FAILED"] = { "lifecycle", "run.cleanup" },
  ["EXECUTION_INTERNAL"] = { "internal", "run.execute" },
}

local MULTI = {
  ["AGENT_APPROVAL_DENIED"] = { "approval.decide", "tool.authorize" },
  ["POLICY_ERROR"] = { "policy.authorize", "run.validate" },
  ["AGENT_CANCELLED"] = { "run.execute", "model.generate", "model.stream", "tool.invoke" },
  ["AGENT_DEADLINE_EXCEEDED"] = { "run.execute", "model.generate", "model.stream", "tool.invoke" },
  ["AGENT_STREAM"] = { "model.stream", "stream.deliver" },
  ["AGENT_MODEL_CALL_LIMIT"] = { "model.generate", "model.stream" },
  ["AGENT_STRUCTURED_OUTPUT"] = { "model.generate", "model.stream", "middleware.invoke" },
  ["MODEL_HTTP"] = { "model.generate", "model.stream" },
  ["MODEL_RESPONSE"] = { "model.generate", "model.stream" },
  ["MODEL_OPERATION_UNSUPPORTED"] = { "model.generate", "model.stream" },
  ["AGENT_MODEL_FAILED"] = { "model.generate", "model.stream" },
}

local FALLBACK = {
  ["run.validate"] = { "AGENT_INVALID_OPTIONS", "configuration" },
  ["policy.authorize"] = { "AGENT_POLICY_FAILED", "governance" },
  ["model.generate"] = { "AGENT_MODEL_FAILED", "model" },
  ["model.stream"] = { "AGENT_MODEL_FAILED", "model" },
  ["tool.resolve"] = { "TOOL_NOT_FOUND", "tool" },
  ["tool.invoke"] = { "TOOL_INVOCATION_FAILED", "tool" },
  ["tool.result"] = { "TOOL_RESULT", "tool" },
  ["middleware.invoke"] = { "MIDDLEWARE_FAILED", "internal" },
  ["hook.invoke"] = { "HOOK_FAILED", "internal" },
  ["sink.emit"] = { "SINK_DELIVERY_FAILED", "transport" },
  ["stream.deliver"] = { "STREAM_DELIVERY_FAILED", "transport" },
}

M.KNOWN = KNOWN
M.MULTI = MULTI
M.FALLBACK = FALLBACK

local ERROR_META = {}

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

function M.new(code, category, operation, cause)
  return setmetatable({
    code = code,
    message = code,
    category = category,
    operation = operation,
    cause = cause,
    projection = { code = code, category = category, operation = operation },
  }, ERROR_META)
end

function M.raise(code, operation, message)
  local known = KNOWN[code]
  local category = known and known[1] or "internal"
  local value = M.new(code, category, operation, message)
  value.message = message or code
  error(value, 0)
end

function M.is_error(value)
  return type(value) == "table" and getmetatable(value) == ERROR_META
end

local function copy_secondary(target, source)
  if type(source) ~= "table" or type(source.secondary_errors) ~= "table" then
    return target
  end
  if type(target.secondary_errors) ~= "table" then
    target.secondary_errors = {}
  end
  for _, item in ipairs(source.secondary_errors) do
    local found = false
    for _, existing in ipairs(target.secondary_errors) do
      if existing == item then found = true end
    end
    if not found then
      target.secondary_errors[#target.secondary_errors + 1] = item
    end
  end
  return target
end

function M.classify(value, operation)
  if M.is_error(value) then return value end
  if type(value) == "table" and value._praxo_error == true
      and type(value.code) == "string" then
    local known = KNOWN[value.code]
    if known then
      local category = known[1]
      local owner = known[2]
      if owner then
        return copy_secondary(M.new(value.code, category, owner, value), value)
      end
      local operations = MULTI[value.code]
      local effective_operation = operation
      if operations and type(value.operation) == "string"
          and contains(operations, value.operation) then
        effective_operation = value.operation
      end
      if operations and contains(operations, effective_operation) then
        return copy_secondary(M.new(value.code, category, effective_operation, value), value)
      end
    end
  end
  local fallback = FALLBACK[operation]
  if fallback then
    return copy_secondary(M.new(fallback[1], fallback[2], operation, value), value)
  end
  return copy_secondary(
    M.new("EXECUTION_INTERNAL", "internal", "run.execute", value), value)
end

function M.call(operation, fn, ...)
  local ok, result = pcall(fn, ...)
  if ok then return result end
  local classified = M.classify(result, operation)
  if classified == result then error(result, 0) end
  error(classified, 0)
end

function M.project(value, operation)
  return M.classify(value, operation or "run.execute").projection
end

return M
