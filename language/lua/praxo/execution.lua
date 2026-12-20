local errors = require("praxo.errors")

local M = {}

M.EFFECT_COMMITTED = "committed"
M.EFFECT_NO_EFFECT = "no-effect"
M.EFFECT_UNKNOWN = "unknown"
M.EFFECT_CERTAINTY = { "committed", "no-effect", "unknown" }
M.EXECUTION_STATES = { "succeeded", "failed", "cancelled" }

local current_context = nil

local function now()
  return os.clock()
end

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

function M.current_deadline()
  if current_context == nil then return nil end
  return current_context.at
end

function M.remaining_time()
  if current_context == nil then return nil end
  local remaining = current_context.at - now()
  if remaining < 0 then return 0 end
  return remaining
end

function M.deadline_expired()
  return current_context ~= nil and now() >= current_context.at
end

function M.deadline_owned()
  return current_context ~= nil and current_context.owned == true
end

function M.check_deadline()
  if M.deadline_expired() then
    errors.raise("AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded")
  end
end

function M.enter_deadline(timeout)
  if type(timeout) ~= "number" or timeout <= 0 then
    errors.raise("AGENT_DEADLINE_EXCEEDED", "agent: execution deadline exceeded")
  end
  local previous = current_context
  local at = now() + timeout
  if previous ~= nil and previous.at < at then at = previous.at end
  current_context = { at = at, owned = true }
  local closed = false
  return {
    deadline = at,
    close = function()
      if closed then return end
      closed = true
      current_context = previous
    end,
  }
end

function M.with_deadline(timeout, fn, ...)
  if timeout == nil then
    return fn(...)
  end
  local scope = M.enter_deadline(timeout)
  local results = table.pack(pcall(fn, ...))
  scope.close()
  if not results[1] then error(results[2], 0) end
  return table.unpack(results, 2, results.n)
end

local function field(record, snake, camel)
  if record[snake] ~= nil then return record[snake] end
  return record[camel]
end

local function copy_record(record)
  return {
    run_id = record.run_id,
    session_id = record.session_id,
    state = record.state,
    reason = record.reason,
    effect_certainty = record.effect_certainty,
    retry_authorized = record.retry_authorized,
  }
end

function M.normalize_outcome(record)
  if type(record) ~= "table" then
    errors.raise("AGENT_INVALID_OPTIONS", "execution: outcome record required")
  end
  local normalized = {
    run_id = field(record, "run_id", "runId"),
    session_id = field(record, "session_id", "sessionId"),
    state = record.state,
    reason = record.reason,
    effect_certainty = field(record, "effect_certainty", "effectCertainty"),
    retry_authorized = field(record, "retry_authorized", "retryAuthorized"),
  }
  if normalized.session_id == nil then normalized.session_id = "" end
  if normalized.retry_authorized == nil then normalized.retry_authorized = false end
  return normalized
end

function M.validate_outcome(record)
  local value = M.normalize_outcome(record)
  if type(value.run_id) ~= "string" or value.run_id:match("^%s*$") then
    errors.raise("AGENT_INVALID_OPTIONS", "execution: outcome run id required")
  end
  if not contains(M.EXECUTION_STATES, value.state) then
    errors.raise("AGENT_INVALID_OPTIONS",
      "execution: invalid state: " .. tostring(value.state))
  end
  if type(value.reason) ~= "string" or value.reason:match("^%s*$") then
    errors.raise("AGENT_INVALID_OPTIONS", "execution: reason code required")
  end
  if not contains(M.EFFECT_CERTAINTY, value.effect_certainty) then
    errors.raise("AGENT_INVALID_OPTIONS", "execution: invalid effect certainty")
  end
  if value.retry_authorized == true and value.effect_certainty == M.EFFECT_UNKNOWN then
    errors.raise("AGENT_INVALID_OPTIONS", "execution: retry requires known effect certainty")
  end
  return value
end

function M.memory_outcome_ledger()
  local state = { records = {}, order = {} }
  local ledger = {}
  ledger.record_outcome = function(record)
    local value = M.validate_outcome(record)
    if state.records[value.run_id] == nil then
      state.order[#state.order + 1] = value.run_id
    end
    state.records[value.run_id] = copy_record(value)
  end
  ledger.load_outcome = function(run_id)
    local record = state.records[run_id]
    if record == nil then return nil end
    return copy_record(record)
  end
  ledger.all_records = function()
    local out = {}
    for _, run_id in ipairs(state.order) do
      local record = state.records[run_id]
      if record ~= nil then out[#out + 1] = copy_record(record) end
    end
    return out
  end
  return ledger
end

function M.record_outcome(ledger, record)
  if ledger == nil then return nil end
  if type(ledger) == "function" then
    return ledger(record)
  end
  if type(ledger) == "table" and type(ledger.record_outcome) == "function" then
    return ledger.record_outcome(record)
  end
  if type(ledger) == "table" and type(ledger.recordOutcome) == "function" then
    return ledger.recordOutcome(record)
  end
  errors.raise("AGENT_INVALID_OPTIONS", "execution: invalid outcome ledger")
end

function M.record_run_outcome(ledger, run_id, session_id, state, reason)
  if ledger == nil then return nil end
  return M.record_outcome(ledger, {
    run_id = run_id,
    session_id = session_id,
    state = state,
    reason = reason,
    effect_certainty = M.EFFECT_UNKNOWN,
    retry_authorized = false,
  })
end

return M
