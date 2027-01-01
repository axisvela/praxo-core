local errors = require("praxo.errors")
local M = {}
local contexts = setmetatable({}, { __mode = "k" })
local main = {}
local function key() return coroutine.running() or main end
local operations = {
  run = "run.execute", policy = "policy.authorize",
  modelAction = "model.generate", modelAttempt = "model.generate",
  toolAction = "tool.invoke", toolAttempt = "tool.invoke",
}
M.KINDS = { "run", "policy", "modelAction", "modelAttempt", "toolAction", "toolAttempt" }
M.OUTCOMES = { "completed", "policy-denied", "failed", "cancelled", "timeout", "unknown" }
local known = {
  AGENT_POLICY_DENIED = { "governance", "policy.authorize" },
  AGENT_APPROVAL_DENIED = { "governance", "approval.decide" },
  POLICY_ERROR = { "governance", "policy.authorize" },
  AGENT_POLICY_FAILED = { "governance", "policy.authorize" },
  AGENT_MODEL_FAILED = { "model", "model.generate" },
  TOOL_INVOCATION_FAILED = { "tool", "tool.invoke" },
  TOOL_NOT_FOUND = { "tool", "tool.resolve" },
  AGENT_TOOL_NOT_ALLOWED = { "governance", "tool.authorize" },
  AGENT_MAX_STEPS = { "resource", "run.execute" },
  AGENT_MAX_TOKENS = { "resource", "run.execute" },
  AGENT_CONTEXT_BUDGET = { "resource", "context.prepare" },
}

function M.classify(value, kind)
  local code = errors.code(value)
  local operation = operations[kind] or "run.execute"
  if known[code] then
    return { code = code, category = known[code][1], operation = known[code][2] }
  end
  if code == "AGENT_CANCELLED" or code == "AGENT_DEADLINE_EXCEEDED" then
    return { code = code, category = "lifecycle", operation = operation }
  end
  local fallback = {
    policy = { "AGENT_POLICY_FAILED", "governance" },
    modelAction = { "AGENT_MODEL_FAILED", "model" },
    modelAttempt = { "AGENT_MODEL_FAILED", "model" },
    toolAction = { "TOOL_INVOCATION_FAILED", "tool" },
    toolAttempt = { "TOOL_INVOCATION_FAILED", "tool" },
  }
  local entry = fallback[kind] or { "EXECUTION_INTERNAL", "internal" }
  return { code = entry[1], category = entry[2], operation = operation }
end

function M.outcome(value)
  local code = errors.code(value)
  if code == "AGENT_POLICY_DENIED" or code == "AGENT_APPROVAL_DENIED" then return "policy-denied" end
  if code == "AGENT_CANCELLED" then return "cancelled" end
  if code == "AGENT_DEADLINE_EXCEEDED" then return "timeout" end
  return "failed"
end

function M.current() return contexts[key()] end
function M.next_id(kind)
  local state = M.current()
  if not state then return "" end
  state.sequence = state.sequence + 1
  return state.identity.run_id .. ":" .. kind .. ":" .. state.sequence
end

local function stamp(state)
  if type(state.clock) == "function" then
    local ok, result = pcall(state.clock)
    if ok and type(result) == "number" and math.tointeger(result) then return math.tointeger(result) end
  end
  return os.time() * 1000000000
end

local function notify(state, event)
  local copy = {}
  for name, value in pairs(event) do copy[name] = value end
  if event.error then
    copy.error = {}
    for name, value in pairs(event.error) do copy.error[name] = value end
  end
  if type(state.observer) == "function" then pcall(state.observer, copy)
  elseif type(state.observer) == "table" and type(state.observer.observe_lifecycle) == "function" then
    pcall(state.observer.observe_lifecycle, copy)
  end
end

function M.start(kind, action_id, attempt_id)
  local state = M.current()
  if not state then return nil end
  local event = {}
  for name, value in pairs(state.identity) do event[name] = value end
  event.kind, event.phase, event.at = kind, "start", stamp(state)
  event.action_id, event.attempt_id = action_id or "", attempt_id or ""
  state.active[#state.active + 1] = event
  notify(state, event)
  return event
end

function M.finish(token, value)
  local state = M.current()
  if not state or not token or token.closed then return end
  token.closed = true
  local event = {}
  for name, item in pairs(token) do if name ~= "closed" then event[name] = item end end
  event.phase, event.at = "end", stamp(state)
  event.outcome = value ~= nil and M.outcome(value) or "completed"
  if value ~= nil then event.error = M.classify(value, token.kind) end
  notify(state, event)
end

function M.finish_run(value)
  local state = M.current()
  if not state then return end
  for index = #state.active, 1, -1 do M.finish(state.active[index], value) end
  state.active = {}
end

function M.with_action(id, fn)
  local state = M.current()
  if not state then return fn() end
  local previous = state.action_id
  state.action_id = id
  local result = table.pack(pcall(fn))
  state.action_id = previous
  if not result[1] then error(result[2], 0) end
  return table.unpack(result, 2, result.n)
end

function M.span(kind, fn)
  local state = M.current()
  if not state then return fn() end
  local attempt = (kind == "policy" or kind == "modelAttempt" or kind == "toolAttempt")
    and M.next_id(kind) or ""
  local token = M.start(kind, state.action_id, attempt)
  local result = table.pack(pcall(fn))
  M.finish(token, not result[1] and result[2] or nil)
  if not result[1] then error(result[2], 0) end
  return table.unpack(result, 2, result.n)
end

function M.with_run(observer, clock, identity, fn)
  local thread = key()
  local previous = contexts[thread]
  contexts[thread] = observer and {
    observer = observer, clock = clock, identity = identity,
    sequence = 0, action_id = "", active = {},
  } or nil
  local result = table.pack(pcall(fn))
  contexts[thread] = previous
  if not result[1] then error(result[2], 0) end
  return table.unpack(result, 2, result.n)
end

return M
