local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")

local M = {}

M.MAX_PORTABLE_INT = 2147483647

local function make_error(reason, message)
  return { _delegation_error = true, reason = reason, message = message or reason }
end

function M.raise(reason, message)
  error(make_error(reason, message), 0)
end

function M.is_delegation_error(value)
  return type(value) == "table" and value._delegation_error == true
end

function M.reason_of(value)
  if M.is_delegation_error(value) then return value.reason end
  return nil
end

local function keys_of(value)
  if type(value) ~= "table" then return nil end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = tostring(key) end
  table.sort(keys)
  return keys
end

local function has_value(value)
  if value == nil or value == json.null then return false end
  if type(value) == "table" and json.is_null(value) then return false end
  return true
end

local function is_integer(value)
  return type(value) == "number" and math.type(value) == "integer"
    and value >= 0 and value <= M.MAX_PORTABLE_INT
end

local function is_array_like(value)
  if js.is_array(value) then return true end
  return type(value) == "table" and not json.is_null(value) and next(value) == nil
end

function M.is_array_like(value)
  return is_array_like(value)
end

local function strict_object(data)
  local value
  if type(data) == "string" then
    local ok, parsed = pcall(js.parse, data)
    if not ok then M.raise("input-denied", "invalid JSON input") end
    value = parsed
  elseif type(data) == "table" then
    value = data
  else
    M.raise("input-denied", "expected JSON object")
  end
  if not js.is_object(value) then M.raise("input-denied", "expected JSON object") end
  for _, item in pairs(value) do
    if not has_value(item) then M.raise("input-denied", "expected JSON object without null values") end
  end
  return value
end

local function exact_keys(value, expected)
  local keys = keys_of(value)
  if #keys ~= #expected then return false end
  for index, name in ipairs(expected) do
    if keys[index] ~= name then return false end
  end
  return true
end

local LIMIT_KEYS = { "childRuns", "maxDepth", "modelCalls", "toolCalls" }
local ROOT_LIMIT_KEYS = { "childRuns", "modelCalls", "toolCalls" }

local function make_limits(child_runs, model_calls, tool_calls, max_depth)
  local values = { child_runs, model_calls, tool_calls, max_depth }
  for _, value in ipairs(values) do
    if not is_integer(value) then
      M.raise("input-denied", "limits require explicit portable integers")
    end
  end
  return {
    child_runs = child_runs,
    model_calls = model_calls,
    tool_calls = tool_calls,
    max_depth = max_depth,
  }
end

function M.limit_for(limits, unit)
  if unit == "childRuns" then return limits.child_runs end
  if unit == "modelCalls" then return limits.model_calls end
  if unit == "toolCalls" then return limits.tool_calls end
  M.raise("input-denied", "unknown budget unit")
end

function M.parse_limits(data)
  local fields = strict_object(data)
  if not exact_keys(fields, LIMIT_KEYS) then
    M.raise("input-denied", "limits require exactly four fields")
  end
  return make_limits(fields.childRuns, fields.modelCalls, fields.toolCalls, fields.maxDepth)
end

function M.limits_from_root(root)
  local fields = strict_object(root)
  local limits = strict_object(fields.limits)
  if not exact_keys(limits, ROOT_LIMIT_KEYS) then
    M.raise("input-denied", "limits require exactly three fields")
  end
  return make_limits(limits.childRuns, limits.modelCalls, limits.toolCalls, fields.maxDepth)
end

local RESET_FIELDS = {
  depth = true, maxDepth = true, limits = true, ledger = true,
  allowNoPolicy = true, parent = true, policy = true, registry = true,
}

function M.parse_launch(data)
  local fields = strict_object(data)
  for key in pairs(fields) do
    if RESET_FIELDS[key] then
      M.raise("reset-denied", "attempted delegation control reset")
    end
  end
  if not exact_keys(fields, { "prompt", "tools" }) then
    M.raise("input-denied", "launch requires prompt and tools")
  end
  local prompt = fields.prompt
  local scope = fields.tools
  if type(prompt) ~= "string" or not is_array_like(scope) then
    M.raise("input-denied", "launch prompt must be string and tools string array")
  end
  local copied = {}
  for _, item in ipairs(scope) do
    if type(item) ~= "string" then
      M.raise("input-denied", "launch prompt must be string and tools string array")
    end
    copied[#copied + 1] = item
  end
  return prompt, copied
end

return M
