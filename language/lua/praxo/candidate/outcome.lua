local Boundary = require("praxo.candidate.errors")

local M = {}

M.EFFECT_CERTAINTY = { "committed", "no-effect", "unknown" }
M.EXECUTION_STATES = { "completed", "failed", "cancelled" }

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

local function certainty(args)
  if args.primary ~= nil then return certainty(args.primary) end
  if args.effect_verified == true and args.pre_effect_verified == true then
    error("contradictory effect evidence", 0)
  end
  if args.effect_verified == true then return "committed" end
  if args.pre_effect_verified == true then return "no-effect" end
  return "unknown"
end

function M.effects(args)
  args = args or {}
  local value = certainty(args)
  local retry = args.retry_safe == true and value ~= "unknown"
  return { effectCertainty = value, retryAuthorized = retry }
end

function M.outcome(args)
  args = args or {}
  local state = args.execution_state or args.executionState or "failed"
  if not contains(M.EXECUTION_STATES, state) then
    error("invalid execution state: " .. tostring(state), 0)
  end
  local reason = args.reason_code or args.reasonCode or args.code
  if type(reason) ~= "string" or reason == "" then
    error("reason code required", 0)
  end
  local effects = M.effects(args)
  return {
    executionState = state,
    reasonCode = reason,
    effectCertainty = effects.effectCertainty,
    retryAuthorized = effects.retryAuthorized,
  }
end

function M.metric_labels(args)
  args = args or {}
  local allowed = { "code", "category", "operation" }
  for key, _ in pairs(args) do
    if not contains(allowed, key) then
      error("unbounded metric label: " .. tostring(key), 0)
    end
  end
  for _, key in ipairs(allowed) do
    if args[key] == nil then error("missing metric label: " .. key, 0) end
  end
  local known = Boundary.KNOWN[args.code]
  if not known then error("unknown metric code: " .. tostring(args.code), 0) end
  if known[1] ~= args.category then error("metric category mismatch", 0) end
  local valid = false
  local operations = Boundary.MULTI[args.code]
  if operations then
    for _, operation in ipairs(operations) do
      if operation == args.operation then valid = true end
    end
  elseif known[2] == args.operation then
    valid = true
  end
  if not valid then error("metric operation mismatch", 0) end
  return { code = args.code, category = args.category, operation = args.operation }
end

return M
