local propagation = require("praxo.correlation.propagation")
local errors = require("praxo.errors")
local M = {}

function M.extract(headers)
  if type(headers) ~= "table" then errors.raise("AGENT_CORRELATION_INVALID", "otel: invalid headers") end
  local lowered = {}
  for key, value in pairs(headers) do
    if type(key) ~= "string" or type(value) ~= "string" or value:find("[%z\1-\31\127]") then
      errors.raise("AGENT_CORRELATION_INVALID", "otel: invalid headers")
    end
    local name = key:lower()
    if (name == "traceparent" or name == "tracestate") and lowered[name] then
      errors.raise("AGENT_CORRELATION_INVALID", "otel: duplicate propagation header")
    end
    lowered[name] = value
  end
  if lowered.tracestate then propagation.validate_tracestate(lowered.tracestate) end
  if not lowered.traceparent then return nil end
  return propagation.decode_observation(lowered)
end

function M.inject(context)
  if not context then return {} end
  return propagation.encode_observation(context)
end

return M
