local agent = require("praxo.agent")
local errors = require("praxo.errors")
local json = require("praxo.json")
local models = require("praxo.models")
local Boundary = require("praxo.candidate.errors")

local M = {}

local DENY_ALL = { false }

local function deep_copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, item in pairs(value) do out[key] = deep_copy(item) end
  return out
end

local function copy_list(value)
  local out = {}
  if type(value) ~= "table" then return out end
  for index, item in ipairs(value) do out[index] = deep_copy(item) end
  return out
end

local function is_string_list(value)
  if type(value) ~= "table" then return false end
  local count = 0
  for key, item in pairs(value) do
    if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
      return false
    end
    if type(item) ~= "string" or item == "" then return false end
    count = count + 1
  end
  return count == #value
end

local function validate(options)
  if type(options) ~= "table" or options._candidate ~= true then
    Boundary.raise("AGENT_INVALID_OPTIONS", "run.validate", "candidate options required")
  end
  if options.model == nil then
    Boundary.raise("AGENT_MODEL_REQUIRED", "run.validate", "model required")
  end
  if type(options.allow_no_policy) ~= "boolean" then
    Boundary.raise("AGENT_INVALID_OPTIONS", "run.validate", "opt-out must be boolean")
  end
  if type(options.allow_all_tools) ~= "boolean" then
    Boundary.raise("AGENT_INVALID_OPTIONS", "run.validate", "opt-out must be boolean")
  end
  if options.policy == nil and (not options.allow_no_policy or options.require_policy) then
    Boundary.raise("AGENT_POLICY_REQUIRED", "run.validate", "policy required")
  end
  local scope = options.allowed_tools
  if scope == nil and (not options.allow_all_tools or options.require_tool_scope) then
    Boundary.raise("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", "scope required")
  end
  if options.allow_all_tools and scope ~= nil then
    Boundary.raise("AGENT_INVALID_OPTIONS", "run.validate",
      "scope conflicts with all-tools opt-out")
  end
  if scope ~= nil and not is_string_list(scope) then
    Boundary.raise("AGENT_INVALID_OPTIONS", "run.validate", "scope must contain tool names")
  end
end

local function registry_names(registry)
  local names = {}
  if registry and type(registry.tools) == "table" then
    for name in pairs(registry.tools) do names[#names + 1] = name end
  end
  table.sort(names)
  return names
end

local function wrap_tool(tool)
  local wrapped = {}
  for key, value in pairs(tool) do wrapped[key] = value end
  if type(tool.invoke) == "function" then
    local invoke = tool.invoke
    wrapped.invoke = function(arguments)
      local value = Boundary.call("tool.invoke", function()
        return invoke(arguments)
      end)
      Boundary.call("tool.result", function()
        if json.encode(value) == nil then
          error("tool result serialization failed")
        end
      end)
      return value
    end
  end
  return wrapped
end

local function is_cancelled(state)
  local value = state.cancellation
  if type(value) == "function" then
    local ok, result = pcall(value)
    if not ok then return false end
    value = result
  end
  return value and true or false
end

local function make_events(sink, state)
  if not sink then return nil end
  local proxy = {}
  proxy.emit = function(event)
    if type(event) ~= "table" then
      return Boundary.call("sink.emit", function() return sink.emit(event) end)
    end
    if event.type == "run.failed" then
      if state.committed then return nil end
      state.pending = { sink = sink, event = event }
      return nil
    end
    if event.type == "run.completed" then
      if state.committed then return nil end
      if is_cancelled(state) then
        Boundary.raise("AGENT_CANCELLED", "run.execute",
          "run cancelled before terminal commit")
      end
      state.committed = true
      local ok, err = pcall(function()
        return Boundary.call("sink.emit", function() return sink.emit(event) end)
      end)
      if not ok then state.completion_delivery_error = err end
      return nil
    end
    return Boundary.call("sink.emit", function() return sink.emit(event) end)
  end
  return proxy
end

local function wrap_middleware(entries)
  local out = {}
  for _, entry in ipairs(entries or {}) do
    local proxy = {}
    for _, name in ipairs({ "before_run", "after_run", "before_tool" }) do
      local fn = entry[name]
      if type(fn) == "function" then
        proxy[name] = function(...)
          return Boundary.call("middleware.invoke", fn, ...)
        end
      end
    end
    out[#out + 1] = proxy
  end
  return out
end

local function snapshot(source, state)
  local effective = {}
  for key, value in pairs(source) do effective[key] = value end
  effective.system_prompt = source.system_prompt or ""
  effective.context = deep_copy(source.context)
  effective.tool_choice = deep_copy(source.tool_choice)
  effective.interrupt_on = copy_list(source.interrupt_on or {})
  effective.require_policy = false
  effective.require_tool_scope = false
  effective.events = make_events(source.events, state)
  effective.middleware = wrap_middleware(source.middleware)

  local scope = source.allowed_tools
  local names = {}
  if scope ~= nil then
    for _, name in ipairs(scope) do names[#names + 1] = name end
  elseif source.tools then
    names = registry_names(source.tools)
  end
  if #names == 0 then
    effective.allowed_tools = DENY_ALL
  else
    local copied = {}
    for index, name in ipairs(names) do copied[index] = name end
    effective.allowed_tools = copied
  end

  if source.tools then
    local tools = {}
    local assembly = source._praxo_assembly_tools
    for _, name in ipairs(names) do
      local tool
      if assembly then
        tool = assembly.tools[name]
      else
        tool = source.tools.tools[name]
      end
      if tool then
        local wrapped = wrap_tool(tool)
        if assembly and assembly.specs[name] then
          local spec = assembly.specs[name]
          wrapped.spec = function() return deep_copy(spec) end
        end
        tools[name] = wrapped
      end
    end
    effective.tools = { tools = tools }
  else
    effective.tools = nil
  end

  local source_model = source.model
  effective.model = {
    generate = function(request)
      return Boundary.call("model.generate", function()
        local response = source_model.generate(request)
        if type(response) ~= "table" or type(response.message) ~= "table" then
          Boundary.raise("MODEL_RESPONSE", "model.generate", "invalid model response")
        end
        return response
      end)
    end,
    stream = function(request, callback)
      return Boundary.call("model.stream", function()
        if type(source_model.stream) ~= "function" then
          Boundary.raise("MODEL_OPERATION_UNSUPPORTED", "model.stream",
            "streaming unsupported")
        end
        local response = source_model.stream(request, callback)
        if type(response) ~= "table" or type(response.message) ~= "table" then
          Boundary.raise("MODEL_RESPONSE", "model.stream", "invalid model response")
        end
        return response
      end)
    end,
  }

  if source.policy then
    local policy = source.policy
    effective.policy = function(action)
      return Boundary.call("policy.authorize", function() return policy(action) end)
    end
  else
    effective.policy = nil
  end

  if source.on_delta then
    local handler = source.on_delta
    effective.on_delta = function(delta)
      return Boundary.call("stream.deliver", function() return handler(delta) end)
    end
  else
    effective.on_delta = nil
  end

  if source.on_interrupt then
    local handler = source.on_interrupt
    effective.on_interrupt = function(interrupt)
      local decision = Boundary.call("hook.invoke", function() return handler(interrupt) end)
      if not decision then
        Boundary.raise("AGENT_APPROVAL_DENIED", "approval.decide",
          "agent: tool call denied by approval")
      end
      return decision
    end
  else
    effective.on_interrupt = nil
  end

  if source.on_interrupt_decision then
    local handler = source.on_interrupt_decision
    effective.on_interrupt_decision = function(interrupt)
      local decision = Boundary.call("hook.invoke", function() return handler(interrupt) end) or {}
      local action = decision.action or ""
      if action == models.INTERRUPT_APPROVE then
        return decision
      elseif action == models.INTERRUPT_EDIT then
        if decision.arguments == nil then
          Boundary.raise("AGENT_INTERRUPT_DECISION_INVALID", "approval.decide",
            "agent: edit requires arguments")
        end
        return decision
      elseif action == models.INTERRUPT_REJECT then
        Boundary.raise("AGENT_APPROVAL_DENIED", "approval.decide",
          "agent: tool call denied by approval")
      elseif action == models.INTERRUPT_RESPOND then
        return decision
      end
      Boundary.raise("AGENT_INTERRUPT_DECISION_INVALID", "approval.decide",
        "agent: invalid interrupt decision")
    end
  else
    effective.on_interrupt_decision = nil
  end

  if (source.max_parallel_tools or 1) > 1 then
    effective.batch_invoke = function(prepared, _max_parallel)
      local values = {}
      local first_error = nil
      for index, entry in ipairs(prepared) do
        local ok, value = pcall(entry.tool.invoke, deep_copy(entry.call.arguments))
        local err = nil
        if ok then
          values[index] = value
        else
          err = value
        end
        if effective.on_tool_result then
          pcall(effective.on_tool_result, entry.call, ok and value or nil, err)
        end
        if err ~= nil and first_error == nil then first_error = err end
      end
      if first_error ~= nil then error(first_error, 0) end
      return values
    end
  end

  return effective
end

function M.run(options, session, prompt)
  local state = {
    pending = nil,
    committed = false,
    completion_delivery_error = nil,
    cancellation = options and options.cancellation,
  }
  local effective = Boundary.call("run.validate", function()
    validate(options)
    return snapshot(options, state)
  end)

  local ok, result = pcall(agent.run_agent, effective, session, prompt)
  if ok then
    if state.completion_delivery_error ~= nil then
      local delivery = Boundary.classify(state.completion_delivery_error, "sink.emit")
      error(delivery, 0)
    end
    return result
  end

  local classified = Boundary.classify(result, "run.execute")
  local pending = state.pending
  if pending and pending.sink and type(pending.sink.emit) == "function" then
    pending.event.data = classified.projection
    local report_ok, report_error = pcall(function()
      Boundary.call("sink.emit", function() return pending.sink.emit(pending.event) end)
    end)
    if not report_ok then
      errors.attach_secondary(classified, report_error)
    end
  end
  if classified == result then error(result, 0) end
  error(classified, 0)
end

return M
