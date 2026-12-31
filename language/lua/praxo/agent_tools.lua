local errors = require("praxo.errors")
local json = require("praxo.json")
local models = require("praxo.models")
local lifecycle = require("praxo.lifecycle")
local M = {}

function M.new(deps)
  local copy, equal = deps.deep_copy, deps.deep_equal
  local observations = setmetatable({}, { __mode = "k" })
  local function interrupt(options, call, run_id, session_id)
    local wanted = false
    for _, name in ipairs(options.interrupt_on or {}) do
      if name == call.name then wanted = true end
    end
    if not wanted then return { call = call, skip = false } end
    if not options.on_interrupt_decision and not options.on_interrupt then
      errors.raise("AGENT_INTERRUPT_UNHANDLED", "agent: approval handler not configured")
    end
    deps.emit(options, "tool.interrupt", session_id, run_id, {
      name = call.name, arguments = copy(call.arguments or {}),
    })
    local snapshot = deps.copy_tool_call(call)
    local event = models.interrupt({
      run_id = run_id, session_id = session_id, call = deps.copy_tool_call(call),
    })
    local function unchanged()
      if call.id ~= snapshot.id or call.name ~= snapshot.name
        or not equal(call.arguments or {}, snapshot.arguments)
        or event.call.id ~= snapshot.id or event.call.name ~= snapshot.name
        or not equal(event.call.arguments or {}, snapshot.arguments) then
        errors.raise("AGENT_APPROVAL_DENIED",
          "agent: tool call denied by approval: " .. snapshot.name
            .. ": arguments changed after approval", "approval.decide")
      end
    end
    if options.on_interrupt_decision then
      local decision = options.on_interrupt_decision(event) or {}
      unchanged()
      if decision.action == models.INTERRUPT_APPROVE then return { call = call, skip = false }
      elseif decision.action == models.INTERRUPT_EDIT then
        if decision.arguments == nil then
          errors.raise("AGENT_INTERRUPT_DECISION_INVALID", "agent: edit requires arguments")
        end
        call.arguments = copy(decision.arguments)
        return { call = call, skip = false }
      elseif decision.action == models.INTERRUPT_RESPOND then
        return { call = call, skip = true, value = decision.response or "" }
      elseif decision.action == models.INTERRUPT_REJECT then
        errors.raise("AGENT_APPROVAL_DENIED",
          "agent: tool call denied by approval: " .. snapshot.name .. ": " .. (decision.reason or ""))
      end
      errors.raise("AGENT_INTERRUPT_DECISION_INVALID",
        "agent: invalid interrupt decision: " .. (decision.action or ""))
    end
    local approved = options.on_interrupt(event)
    unchanged()
    if not approved then
      errors.raise("AGENT_APPROVAL_DENIED", "agent: tool call denied by approval: " .. snapshot.name)
    end
    return { call = call, skip = false }
  end

  local function prepare(options, source, run_id, session_id)
    local id = lifecycle.next_id("tool")
    local token = lifecycle.start("toolAction", id, "")
    local result = table.pack(pcall(function()
      return lifecycle.with_action(id, function()
        local call = deps.copy_tool_call(source)
        local name, arguments = call.name, copy(call.arguments)
        if not deps.allowed(options, name) then
          errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. name .. " is not allowed")
        end
        deps.authorize(options, models.action({
          kind = "tool.invoke", session_id = session_id,
          tool_name = name, arguments = copy(arguments),
        }))
        for _, middleware in ipairs(options.middleware or {}) do
          if middleware.before_tool then call = middleware.before_tool(call) or call end
        end
        if not deps.allowed(options, call.name) then
          errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. call.name .. " is not allowed")
        end
        local decision = interrupt(options, call, run_id, session_id)
        local effective = deps.copy_tool_call(decision.call)
        local entry = { call = effective, skip = decision.skip or nil, value = decision.value }
        observations[entry] = { id = id, token = token }
        if entry.skip then return entry end
        if not deps.allowed(options, effective.name) then
          errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. effective.name .. " is not allowed")
        end
        if effective.name ~= name or not equal(effective.arguments, arguments) then
          deps.authorize(options, models.action({
            kind = "tool.invoke", session_id = session_id,
            tool_name = effective.name, arguments = copy(effective.arguments),
          }))
        end
        if not options.tools then errors.raise("TOOL_NOT_FOUND", "tool is not registered") end
        entry.tool = deps.get_tool(options.tools, effective.name)
        deps.emit(options, "tool.call", session_id, run_id,
          { name = effective.name, arguments = copy(effective.arguments) })
        return entry
      end)
    end))
    if not result[1] then
      lifecycle.finish(token, result[2])
      error(result[2], 0)
    end
    return result[2]
  end

  local function execute(options, entry)
    local observation = observations[entry]
    local result = table.pack(pcall(function()
      return lifecycle.with_action(observation.id, function()
        local value = entry.value
        if not entry.skip then
          value = lifecycle.span("toolAttempt", function()
            return entry.tool.invoke(copy(entry.call.arguments))
          end)
          deps.check_termination(options)
        end
        return models.message_tool(json.encode(value), entry.call.id or "")
      end)
    end))
    lifecycle.finish(observation.token, not result[1] and result[2] or nil)
    if not result[1] then error(result[2], 0) end
    return result[2]
  end

  return function(options, calls, run_id, session_id)
    local messages, effective = {}, {}
    if not options.batch_invoke then
      for _, call in ipairs(calls) do
        deps.check_termination(options)
        local entry = prepare(options, call, run_id, session_id)
        messages[#messages + 1] = execute(options, entry)
        effective[#effective + 1] = entry.call
        deps.check_termination(options)
      end
      return messages, effective
    end
    deps.check_termination(options)
    local prepared, active = {}, {}
    for _, call in ipairs(calls) do
      local entry = prepare(options, call, run_id, session_id)
      prepared[#prepared + 1] = entry
      if not entry.skip then active[#active + 1] = entry end
    end
    deps.check_termination(options)
    for _, entry in ipairs(active) do
      local observation = observations[entry]
      observation.attempt = lifecycle.start("toolAttempt", observation.id, lifecycle.next_id("toolAttempt"))
    end
    local ok, values = pcall(options.batch_invoke, active, options.max_parallel_tools or 1)
    for _, entry in ipairs(active) do lifecycle.finish(observations[entry].attempt, not ok and values or nil) end
    if not ok then error(values, 0) end
    deps.check_termination(options)
    local index = 1
    for _, entry in ipairs(prepared) do
      local value = entry.value
      if not entry.skip then value, index = values[index], index + 1 end
      messages[#messages + 1] = models.message_tool(json.encode(value), entry.call.id or "")
      effective[#effective + 1] = entry.call
      lifecycle.finish(observations[entry].token)
    end
    return messages, effective
  end
end

return M
