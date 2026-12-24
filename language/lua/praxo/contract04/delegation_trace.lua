local errors = require("praxo.errors")
local js = require("praxo.contract04.json_strict")
local models = require("praxo.models")
local input = require("praxo.contract04.delegation_input")
local node_module = require("praxo.contract04.delegation_node")
local manager_module = require("praxo.contract04.delegation_manager")

local M = {}

local function trace_tool(name, counter)
  return {
    name = name,
    description = name,
    invoke = function(_arguments)
      counter.effects = counter.effects + 1
      return "done"
    end,
  }
end

local function trace_policy(denied, policy_error)
  local denied_set = {}
  for _, name in ipairs(denied or {}) do denied_set[name] = true end
  return {
    authorize = function(_self, action)
      if policy_error then input.raise("policy-error", "fixture policy error") end
      local name = action and action.tool_name
      return models.decision({ allowed = not denied_set[name] })
    end,
  }
end

local function quiet_model()
  return {
    generate = function(_request)
      return models.response({ message = models.message_assistant("done") })
    end,
  }
end

local function merged_root(fixture_root, override)
  local merged = js.deep_copy(fixture_root)
  if type(override) == "table" then
    for key, value in pairs(override) do merged[key] = js.deep_copy(value) end
  end
  return merged
end

local function outcome_for(err)
  if input.is_delegation_error(err) then return err.reason end
  local code = errors.code(err)
  if code == "POLICY_ERROR" or code == "AGENT_POLICY_FAILED" then return "policy-error" end
  if type(err) == "table" and err.message then return err.message end
  return tostring(err)
end

local function run_step(step, manager, handles, reservations)
  local function execute()
    local op = step.op
    if op == "launch" then
      local payload = { prompt = "fixture", tools = js.deep_copy(step.tools or {}) }
      for _, key in ipairs({ "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy", "registry" }) do
        if step[key] ~= nil then payload[key] = js.deep_copy(step[key]) end
      end
      local parent = handles[step.parent]
      local handle
      if step.deniedTools ~= nil then
        local prompt, scope = input.parse_launch(payload)
        handle = manager:launch(parent, prompt, scope, trace_policy(step.deniedTools, false))
      else
        handle = manager:launch_json(parent, payload)
      end
      handles[step.id] = handle
      return "admitted"
    elseif op == "cancel" then
      manager:cancel(handles[step.id])
      return "cancelled"
    elseif op == "reserve" or op == "call" then
      local handle = handles[step.id]
      if handle == nil then input.raise("parent-denied", "unknown node") end
      local node = handle.node
      local call
      if step.unit == "modelCalls" then
        call = node:prepare_model(models.request({}))
      elseif step.unit == "toolCalls" then
        call = node:prepare_tool(step.tool, {})
      else
        input.raise("input-denied", "unknown unit")
      end
      if op == "reserve" then
        reservations[step.reservation] = call
        return "reserved"
      end
      call:dispatch()
      return "dispatched"
    elseif op == "dispatch" then
      local call = reservations[step.reservation]
      if call == nil then input.raise("reservation-denied", "unknown reservation") end
      call:dispatch()
      return "dispatched"
    elseif op == "release" then
      local call = reservations[step.reservation]
      if call == nil then input.raise("reservation-denied", "unknown reservation") end
      call.reservation:release()
      return "released"
    end
    error({ message = "unknown operation " .. tostring(op) })
  end
  local ok, result = pcall(execute)
  if ok then return result end
  return outcome_for(result)
end

function M.replay_case(fixture_root, case_spec)
  local merged = merged_root(fixture_root, case_spec.root)
  local limits = input.limits_from_root(merged)
  local counter = { effects = 0 }
  local tools = {}
  for _, name in ipairs(merged.tools or {}) do
    tools[#tools + 1] = trace_tool(name, counter)
  end
  local policy = trace_policy(merged.deniedTools or {}, merged.policyError == true)
  local root_node = node_module.new_root(
    quiet_model(), tools, merged.delegable, merged.ceiling, policy, limits
  )
  local manager = manager_module.new(root_node, { workers = 1, capacity = 32 })
  local handles = { root = manager:root() }
  local reservations = {}
  local outcomes = {}
  for _, step in ipairs(case_spec.steps or {}) do
    outcomes[#outcomes + 1] = run_step(step, manager, handles, reservations)
  end
  local used = root_node:usage()
  manager:close()
  return {
    id = case_spec.id,
    outcomes = outcomes,
    consumed = {
      childRuns = used[1],
      modelCalls = used[2],
      toolCalls = used[3],
    },
    effects = counter.effects,
  }
end

return M
