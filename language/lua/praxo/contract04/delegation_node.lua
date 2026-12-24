local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")
local models = require("praxo.models")
local input = require("praxo.contract04.delegation_input")
local ledger = require("praxo.contract04.delegation_ledger")

local M = {}

local function to_string_list(values)
  if not input.is_array_like(values) then
    input.raise("scope-denied", "tool names must be an array")
  end
  local out = {}
  local seen = {}
  for _, value in ipairs(values) do
    if type(value) ~= "string" then
      input.raise("scope-denied", "tool names must be strings")
    end
    if not seen[value] then
      seen[value] = true
      out[#out + 1] = value
    end
  end
  return out
end

local function copy_map(source)
  local out = {}
  for key, value in pairs(source) do out[key] = value end
  return out
end

local function policy_callable(hook)
  if type(hook) == "function" then return true end
  return type(hook) == "table" and type(hook.authorize) == "function"
end

local function invoke_policy(hook, action)
  local raw
  if type(hook) == "function" then
    raw = hook(action)
  else
    raw = hook.authorize(hook, action)
  end
  if type(raw) == "boolean" then return raw end
  if type(raw) == "table" and raw.allowed == true then return true end
  return false
end

local Node = {}
Node.__index = Node

local function new_node(args)
  local self = setmetatable({}, Node)
  self.model = args.model
  self.scope = copy_map(args.scope)
  self.delegable = args.delegable
  self.ceiling = args.ceiling
  self.policies = args.policies
  self.ledger = args.ledger
  self.limits = args.limits
  self.parent = args.parent
  self.depth = args.depth or 0
  self.cancelled_flag = false
  self.cancel_hooks = {}
  return self
end

function M.new_root(model, tools, delegable, ceiling, policy, limits)
  if type(model) ~= "table" or type(model.generate) ~= "function" or not policy_callable(policy) then
    input.raise("input-denied", "root requires model.generate and policy")
  end
  local parsed_limits = limits
  if type(limits) == "table" and limits.max_depth == nil then
    parsed_limits = input.parse_limits(limits)
  end
  if type(parsed_limits) ~= "table" or parsed_limits.max_depth == nil then
    input.raise("input-denied", "limits must be CandidateLimits")
  end
  local scope = {}
  if not js.is_array(tools) then tools = tools or {} end
  for _, tool in ipairs(tools) do
    local name = type(tool) == "table" and tool.name or nil
    if type(name) ~= "string" or name == "" or scope[name] ~= nil or type(tool.invoke) ~= "function" then
      input.raise("scope-denied", "invalid or duplicate tool")
    end
    scope[name] = tool
  end
  local delegable_names = to_string_list(delegable)
  local ceiling_names = to_string_list(ceiling)
  for _, name in ipairs(delegable_names) do
    if scope[name] == nil then
      input.raise("scope-denied", "delegable tool missing from frozen scope")
    end
  end
  return new_node({
    model = model, scope = scope, delegable = delegable_names, ceiling = ceiling_names,
    policies = { policy }, ledger = ledger.new_ledger(parsed_limits), limits = parsed_limits,
    parent = nil, depth = 0,
  })
end

function Node:is_cancelled()
  local node = self
  while node ~= nil do
    if node.cancelled_flag then return true end
    node = node.parent
  end
  return false
end

function Node:cancel()
  self.cancelled_flag = true
  local hooks = self.cancel_hooks
  self.cancel_hooks = {}
  self.ledger:release_canceled()
  for _, hook in ipairs(hooks) do pcall(hook) end
end

function Node:on_cancel(hook)
  if self.cancelled_flag then
    pcall(hook)
  else
    self.cancel_hooks[#self.cancel_hooks + 1] = hook
  end
end

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

function Node:child(scope_names, additional_policy)
  if additional_policy ~= nil and not policy_callable(additional_policy) then
    input.raise("input-denied", "child policy must provide authorize")
  end
  if self:is_cancelled() then input.raise("cancelled", "delegation node is canceled") end
  if self.depth >= self.ledger.limits.max_depth then
    input.raise("depth-denied", "delegation depth limit reached")
  end
  local requested = scope_names
  if requested == nil then requested = {} end
  if not input.is_array_like(requested) then
    input.raise("scope-denied", "child scope must be an array")
  end
  local child_scope = {}
  local names = {}
  for _, name in ipairs(requested) do
    if type(name) ~= "string" then
      input.raise("scope-denied", "child scope names must be strings")
    end
    if not (contains(self.delegable, name) and contains(self.ceiling, name)
        and self.scope[name] ~= nil) then
      input.raise("scope-denied", "child tool exceeds delegable scope")
    end
    if child_scope[name] == nil then
      child_scope[name] = self.scope[name]
      names[#names + 1] = name
    end
  end
  local reservation = self.ledger:reserve(self, "childRuns")
  reservation:dispatch()
  local next_policies = {}
  for index, hook in ipairs(self.policies) do next_policies[index] = hook end
  if additional_policy ~= nil then next_policies[#next_policies + 1] = additional_policy end
  return new_node({
    model = self.model, scope = child_scope, delegable = names, ceiling = self.ceiling,
    policies = next_policies, ledger = self.ledger, limits = self.ledger.limits,
    parent = self, depth = self.depth + 1,
  })
end

function Node:authorize(action)
  local kind = action and action.kind or nil
  local tool_name = action and action.tool_name or nil
  local session_id = action and action.session_id or nil
  local arguments = action and action.arguments or {}
  if kind == "tool.invoke" and self.scope[tool_name] == nil then
    input.raise("scope-denied", "tool is outside frozen delegation scope")
  end
  for _, hook in ipairs(self.policies) do
    local owned = models.action({
      kind = kind, session_id = session_id, tool_name = tool_name,
      arguments = js.deep_copy(arguments),
    })
    local ok, result = pcall(invoke_policy, hook, owned)
    if not ok then
      if input.is_delegation_error(result) then error(result, 0) end
      input.raise("policy-error", tostring(result and result.message or result))
    end
    if not result then
      input.raise("policy-denied", "policy denied delegation operation")
    end
  end
  return models.decision({ allowed = true })
end

local function prepared_call(reservation, invoke, authorize)
  return ledger.new_prepared(reservation, invoke, authorize)
end

function Node:prepare_model(request)
  local reservation = self.ledger:reserve(self, "modelCalls")
  local node = self
  return prepared_call(reservation, function() return node.model.generate(request) end, nil)
end

function Node:prepare_tool(name, arguments, session_id)
  if arguments ~= nil and (type(arguments) ~= "table" or js.is_array(arguments)) then
    input.raise("input-denied", "tool arguments must be an object")
  end
  local owned = js.deep_copy(arguments or {})
  local sid = session_id or ""
  local node = self
  local authorize_hook = function()
    if node:is_cancelled() then input.raise("cancelled", "delegation node is canceled") end
    node:authorize(models.action({
      kind = "tool.invoke", session_id = sid, tool_name = name, arguments = owned,
    }))
  end
  authorize_hook()
  local reservation = self.ledger:reserve(self, "toolCalls")
  local tool = self.scope[name]
  return prepared_call(reservation, function() return tool.invoke(owned) end, authorize_hook)
end

function Node:usage()
  return self.ledger:usage()
end

function Node:prepared_session_id(session)
  if session == nil then return "" end
  if type(session) == "string" then return session end
  return tostring(session.id or "")
end

function Node:run(session, prompt, session_id)
  if self:is_cancelled() then input.raise("cancelled", "delegation node is canceled") end
  local node = self
  local budget_model = {
    generate = function(request)
      local call = node:prepare_model(request)
      return call:dispatch()
    end,
  }
  local registry = agent.tool_registry()
  local names = {}
  for name in pairs(self.scope) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local tool = self.scope[name]
    local wrapped = {
      name = tool.name,
      description = tool.description or tool.name,
      invoke = function(arguments)
        local call = node:prepare_tool(tool.name, arguments, node._active_session_id)
        return call:dispatch()
      end,
    }
    agent.register_tool(registry, wrapped)
  end
  local options = candidate.options(budget_model)
  options.tools = registry
  options.allowed_tools = names
  options.max_steps = 8
  options.cancellation = function() return node:is_cancelled() end
  options.policy = function(action)
    local ok, err = pcall(function() return node:authorize(action) end)
    if ok then return models.decision({ allowed = true }) end
    if input.is_delegation_error(err) and err.reason == "policy-denied" then
      return models.decision({ allowed = false, reason = "delegation policy denied" })
    end
    error(err, 0)
  end
  local target
  if type(session) == "string" then
    target = models.session({ id = session })
  elseif type(session) == "table" then
    target = session
  else
    target = models.session({ id = tostring(session) })
  end
  node._active_session_id = session_id or node:prepared_session_id(target)
  local ok, result = pcall(candidate.run, options, target, prompt)
  node._active_session_id = nil
  if not ok then error(result, 0) end
  return result
end

return M
