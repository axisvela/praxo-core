local errors = require("praxo.errors")
local execution = require("praxo.execution")
local json = require("praxo.json")
local models = require("praxo.models")
local runtime = require("praxo.runtime")

local M = {}

local run_sequence = 0
local current_correlations = setmetatable({}, { __mode = "k" })
local main_thread_key = {}

local function correlation_key()
  return coroutine.running() or main_thread_key
end

function M.current_correlation()
  return current_correlations[correlation_key()]
end

local function with_correlation_value(correlation, fn)
  local key = correlation_key()
  local previous = current_correlations[key]
  current_correlations[key] = correlation
  local results = table.pack(pcall(fn))
  if previous == nil then
    current_correlations[key] = nil
  else
    current_correlations[key] = previous
  end
  if not results[1] then error(results[2], 0) end
  return table.unpack(results, 2, results.n)
end

local function with_run_correlation(run_id, session_id, fn)
  local parent = M.current_correlation()
  local root_run_id = run_id
  local parent_run_id = ""
  if parent ~= nil then
    parent_run_id = parent.run_id or ""
    if parent.root_run_id ~= nil and parent.root_run_id ~= "" then
      root_run_id = parent.root_run_id
    else
      root_run_id = parent.run_id
    end
  end
  return with_correlation_value({
    run_id = run_id,
    root_run_id = root_run_id,
    parent_run_id = parent_run_id,
    session_id = session_id or "",
  }, fn)
end

function M.func_tool(name, description, func, parameters, risk)
  return {
    name = name,
    description = description,
    invoke = func,
    parameters = parameters,
    risk = risk,
  }
end

function M.tool_registry()
  return { tools = {} }
end

function M.register_tool(registry, tool)
  registry.tools[tool.name] = tool
  return tool
end

function M.get_tool(registry, name)
  if not registry.tools[name] then
    errors.raise("TOOL_NOT_FOUND", "tool not found: " .. name)
  end
  return registry.tools[name]
end

function M.tool_specs(registry)
  local out = {}
  for _, tool in pairs(registry.tools) do
    if type(tool.spec) == "function" then
      out[#out + 1] = tool.spec()
    else
      out[#out + 1] = models.tool_spec({
        name = tool.name,
        description = tool.description,
        parameters = tool.parameters,
        risk = tool.risk,
      })
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

function M.static_model(content)
  return {
    generate = function(_request)
      return models.response({ message = models.message_assistant(content or "") })
    end,
  }
end

function M.agent_options(model)
  return {
    model = model,
    tools = nil,
    events = nil,
    policy = nil,
    system_prompt = "",
    context = nil,
    max_steps = 8,
    max_tokens = 0,
    tool_choice = nil,
    middleware = {},
    model_middleware = {},
    allowed_tools = {},
    cancellation = nil,
    on_delta = nil,
    on_stream = nil,
    on_tool_result = nil,
    max_parallel_tools = 1,
    batch_invoke = nil,
    interrupt_on = {},
    on_interrupt_decision = nil,
    on_interrupt = nil,
    require_policy = false,
    require_tool_scope = false,
    deadline = nil,
    outcome_ledger = nil,
  }
end

local function emit(options, event_type, session_id, run_id, data)
  if not options.events then return end
  options.events.emit(models.event({
    type = event_type, session_id = session_id, run_id = run_id, data = data,
  }))
end

local function authorize(options, action)
  if not options.policy then return end
  local decision = options.policy(action)
  if type(decision) ~= "table"
    or type(decision.allowed) ~= "boolean"
    or (decision.reason ~= nil and type(decision.reason) ~= "string") then
    errors.raise("POLICY_ERROR", "policy: invalid authorization decision")
  end
  if not decision.allowed then
    errors.raise("AGENT_POLICY_DENIED", "policy denied the action")
  end
end

local function allowed(options, name)
  if #(options.allowed_tools or {}) == 0 then return true end
  for _, item in ipairs(options.allowed_tools) do
    if item == name then return true end
  end
  return false
end

local function deep_copy(value)
  if value == json.null then return json.null end
  if type(value) ~= "table" then return value end
  if json.is_array(value) then
    local out = json.array()
    for index = 1, #value do out[index] = deep_copy(value[index]) end
    return out
  end
  local out = {}
  for key, item in pairs(value) do out[key] = deep_copy(item) end
  return out
end

local function deep_equal(left, right)
  if left == right then return true end
  if type(left) ~= "table" or type(right) ~= "table" then return false end
  for key, value in pairs(left) do
    if not deep_equal(value, right[key]) then return false end
  end
  for key, _ in pairs(right) do
    if left[key] == nil then return false end
  end
  return true
end

local function copy_tool_call(call)
  call = call or {}
  return {
    id = call.id or "",
    name = call.name or "",
    arguments = deep_copy(call.arguments or {}),
  }
end

local function model_call(options, request)
  local streaming = options.on_delta ~= nil and type(options.model.stream) == "function"
  local kind = streaming and "stream" or "generate"
  local function terminal(_kind, req, callback)
    if streaming then
      return options.model.stream(req, callback)
    end
    return options.model.generate(req)
  end
  local chain = terminal
  local entries = options.model_middleware or {}
  for index = #entries, 1, -1 do
    local middleware = entries[index]
    local next_call = chain
    chain = function(active_kind, req, callback)
      return middleware(active_kind, req, callback, next_call)
    end
  end
  return chain(kind, request, options.on_delta)
end

local invoke_tool

local function apply_interrupt(options, call, run_id, session_id)
  local wanted = false
  for _, name in ipairs(options.interrupt_on or {}) do
    if name == call.name then wanted = true end
  end
  if not wanted then return { call = call, skip = false } end
  if not options.on_interrupt_decision and not options.on_interrupt then
    errors.raise("AGENT_INTERRUPT_UNHANDLED", "agent: approval handler not configured")
  end
  emit(options, "tool.interrupt", session_id, run_id, {
    name = call.name, arguments = deep_copy(call.arguments or {}),
  })
  local snapshot = copy_tool_call(call)
  local interrupt_call = copy_tool_call(call)
  local interrupt = models.interrupt({
    run_id = run_id, session_id = session_id, call = interrupt_call,
  })
  local function ensure_unchanged()
    if call.id ~= snapshot.id or call.name ~= snapshot.name
      or not deep_equal(call.arguments or {}, snapshot.arguments)
      or interrupt.call.id ~= snapshot.id or interrupt.call.name ~= snapshot.name
      or not deep_equal(interrupt.call.arguments or {}, snapshot.arguments) then
      errors.raise("AGENT_APPROVAL_DENIED",
        "agent: tool call denied by approval: " .. snapshot.name
          .. ": arguments changed after approval", "approval.decide")
    end
  end
  if options.on_interrupt_decision then
    local decision = options.on_interrupt_decision(interrupt) or {}
    ensure_unchanged()
    local action = decision.action or ""
    if action == models.INTERRUPT_APPROVE then
      return { call = call, skip = false }
    elseif action == models.INTERRUPT_EDIT then
      if decision.arguments == nil then
        errors.raise("AGENT_INTERRUPT_DECISION_INVALID", "agent: edit requires arguments")
      end
      call.arguments = deep_copy(decision.arguments)
      return { call = call, skip = false }
    elseif action == models.INTERRUPT_REJECT then
      errors.raise("AGENT_APPROVAL_DENIED",
        "agent: tool call denied by approval: " .. snapshot.name .. ": " .. (decision.reason or ""))
    elseif action == models.INTERRUPT_RESPOND then
      return { call = call, skip = true, value = decision.response or "" }
    end
    errors.raise("AGENT_INTERRUPT_DECISION_INVALID",
      "agent: invalid interrupt decision: " .. action)
  end
  local approved = options.on_interrupt(interrupt)
  ensure_unchanged()
  if not approved then
    errors.raise("AGENT_APPROVAL_DENIED",
      "agent: tool call denied by approval: " .. snapshot.name)
  end
  return { call = call, skip = false }
end

local function check_cancelled(options)
  if not options.cancellation then return end
  local cancelled = options.cancellation
  if type(cancelled) == "function" then cancelled = cancelled() end
  if cancelled then
    errors.raise("AGENT_CANCELLED", "run cancelled")
  end
end

local function check_termination(options)
  execution.check_deadline()
  check_cancelled(options)
end

local function classified_reason(error_value)
  if type(error_value) == "table" then
    if type(error_value.code) == "string" and error_value.code ~= ""
        and (error_value._praxo_error == true
          or (error_value.category ~= nil and error_value.operation ~= nil)) then
      return error_value.code
    end
  end
  return "EXECUTION_INTERNAL"
end

local function deadline_error()
  return {
    code = "AGENT_DEADLINE_EXCEEDED",
    message = "agent: execution deadline exceeded",
    _praxo_error = true,
  }
end

local function emit_stream(options, run_id, session_id, kind, step, data)
  if not options.on_stream then return end
  local ok = pcall(options.on_stream, models.stream_part({
    run_id = run_id, session_id = session_id, kind = kind, step = step, data = data,
  }))
  if not ok then
    errors.raise("STREAM_ERROR", "stream callback failed")
  end
end

local function prepare_batch(options, calls, run_id, session_id)
  local prepared = {}
  for _, source_call in ipairs(calls) do
    local call = copy_tool_call(source_call)
    local original_name = call.name
    local original_arguments = deep_copy(call.arguments)
    if not allowed(options, original_name) then
      errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. original_name .. " is not allowed")
    end
    authorize(options, models.action({
      kind = "tool.invoke", session_id = session_id,
      tool_name = original_name, arguments = deep_copy(original_arguments),
    }))
    for _, middleware in ipairs(options.middleware or {}) do
      if middleware.before_tool then call = middleware.before_tool(call) or call end
    end
    if not allowed(options, call.name) then
      errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. call.name .. " is not allowed")
    end
    local interrupt = apply_interrupt(options, call, run_id, session_id)
    call = interrupt.call
    local effective = copy_tool_call(call)
    if interrupt.skip then
      prepared[#prepared + 1] = {
        call = effective, skip = true, value = interrupt.value,
      }
    else
      if not allowed(options, effective.name) then
        errors.raise("AGENT_TOOL_NOT_ALLOWED",
          "tool " .. effective.name .. " is not allowed")
      end
      if effective.name ~= original_name
          or not deep_equal(effective.arguments, original_arguments) then
        authorize(options, models.action({
          kind = "tool.invoke", session_id = session_id,
          tool_name = effective.name, arguments = deep_copy(effective.arguments),
        }))
      end
      if not options.tools then errors.raise("TOOL_NOT_FOUND", "tool is not registered") end
      local tool = M.get_tool(options.tools, effective.name)
      emit(options, "tool.call", session_id, run_id, {
        name = effective.name, arguments = deep_copy(effective.arguments),
      })
      prepared[#prepared + 1] = { tool = tool, call = effective }
    end
  end
  return prepared
end

local function invoke_tools(options, calls, run_id, session_id)
  if options.batch_invoke then
    check_termination(options)
    local prepared = prepare_batch(options, calls, run_id, session_id)
    local active = {}
    for _, entry in ipairs(prepared) do
      if not entry.skip then active[#active + 1] = entry end
    end
    check_termination(options)
    local results = options.batch_invoke(active, options.max_parallel_tools or 1)
    check_termination(options)
    local messages_out = {}
    local effective_calls = {}
    local result_index = 1
    for _, entry in ipairs(prepared) do
      local value
      if entry.skip then
        value = entry.value
      else
        value = results[result_index]
        result_index = result_index + 1
      end
      messages_out[#messages_out + 1] = models.message_tool(
        json.encode(value), entry.call.id or ""
      )
      effective_calls[#effective_calls + 1] = entry.call
    end
    return messages_out, effective_calls
  end
  local messages_out = {}
  local effective_calls = {}
  for _, call in ipairs(calls) do
    check_termination(options)
    local message, effective = invoke_tool(options, call, run_id, session_id)
    messages_out[#messages_out + 1] = message
    effective_calls[#effective_calls + 1] = effective
    check_termination(options)
  end
  return messages_out, effective_calls
end

invoke_tool = function(options, call, run_id, session_id)
  check_termination(options)
  call = copy_tool_call(call)
  local original_name = call.name
  local original_arguments = deep_copy(call.arguments)
  if not allowed(options, original_name) then
    errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. original_name .. " is not allowed")
  end
  authorize(options, models.action({
    kind = "tool.invoke", session_id = session_id,
    tool_name = original_name, arguments = deep_copy(original_arguments),
  }))
  for _, middleware in ipairs(options.middleware or {}) do
    if middleware.before_tool then call = middleware.before_tool(call) or call end
  end
  if not allowed(options, call.name) then
    errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. call.name .. " is not allowed")
  end
  local interrupt = apply_interrupt(options, call, run_id, session_id)
  call = interrupt.call
  if interrupt.skip then
    local effective = copy_tool_call(call)
    return models.message_tool(json.encode(interrupt.value), effective.id or ""), effective
  end
  if not allowed(options, call.name) then
    errors.raise("AGENT_TOOL_NOT_ALLOWED", "tool " .. call.name .. " is not allowed")
  end
  if call.name ~= original_name or not deep_equal(call.arguments, original_arguments) then
    authorize(options, models.action({
      kind = "tool.invoke", session_id = session_id,
      tool_name = call.name, arguments = deep_copy(call.arguments),
    }))
  end
  if not options.tools then
    errors.raise("TOOL_NOT_FOUND", "tool is not registered")
  end
  local effective = copy_tool_call(call)
  local tool = M.get_tool(options.tools, effective.name)
  emit(options, "tool.call", session_id, run_id, {
    name = effective.name, arguments = deep_copy(effective.arguments),
  })
  local value = tool.invoke(deep_copy(effective.arguments))
  check_termination(options)
  return models.message_tool(json.encode(value), effective.id or ""), effective
end

local function before_run(options, entered, run_id, prompt)
  for _, middleware in ipairs(options.middleware or {}) do
    entered[#entered + 1] = middleware
    if middleware.before_run then middleware.before_run({ run_id = run_id, prompt = prompt }) end
  end
end

local function after_run(options, entered, result, err)
  local first = nil
  for _, middleware in ipairs(entered) do
    if middleware.after_run then
      local ok, caught = pcall(middleware.after_run, result, err)
      if not ok then
        if first == nil then
          first = caught
        else
          errors.attach_secondary(first, caught)
        end
      end
    end
  end
  return first
end

local function run_agent_core(options, session, prompt)
  if options.require_policy and not options.policy then
    errors.raise("AGENT_INVALID_OPTIONS", "agent: require policy: policy is required")
  end
  if options.require_tool_scope and #(options.allowed_tools or {}) == 0 then
    errors.raise("AGENT_INVALID_OPTIONS", "agent: require tool scope: allowed_tools must not be empty")
  end
  local max_steps = (options.max_steps or 0) > 0 and options.max_steps or 8
  run_sequence = run_sequence + 1
  local run_id = string.format("run-%d-%d", os.time(), run_sequence)
  return with_run_correlation(run_id, session.id, function()
  local messages = {}
  for _, message in ipairs(session.messages or {}) do messages[#messages + 1] = message end
  if (options.system_prompt or "") ~= "" then
    table.insert(messages, 1, models.message_text(models.SYSTEM, options.system_prompt))
  end
  messages[#messages + 1] = models.message_text(models.USER, prompt or "")
  local usage = models.usage()
  local entered = {}
  local startup_ok, startup_error = pcall(before_run, options, entered, run_id, prompt)
  if not startup_ok then
    local cleanup_error = after_run(options, entered, nil, startup_error)
    if cleanup_error ~= nil then
      errors.attach_secondary(startup_error, cleanup_error)
    end
    error(startup_error, 0)
  end
  local after_run_invoked = false
  local completion_started = false
  local outcome_recorded = false
  local ok, result = pcall(function()
    emit(options, "run.started", session.id, run_id)
    emit_stream(options, run_id, session.id, "values", 0, prompt)
    for step = 1, max_steps do
      check_termination(options)
      authorize(options, models.action({ kind = "model.generate", session_id = session.id }))
      if options.context then
        local compacted, context_ok = runtime.compact_context(options.context, messages)
        if not context_ok then errors.raise("AGENT_CONTEXT_BUDGET", "context budget") end
        messages = compacted
      end
      local request = models.request({
        messages = messages,
        tools = options.tools and M.tool_specs(options.tools) or {},
        tool_choice = options.tool_choice,
      })
      local response = model_call(options, request)
      check_termination(options)
      usage = models.usage_plus(usage, response.usage or models.usage())
      local total = (usage.input_tokens or 0) + (usage.output_tokens or 0)
      if (options.max_tokens or 0) > 0 and total > options.max_tokens then
        errors.raise("AGENT_MAX_TOKENS", "token budget")
      end
      local message = response.message
      local calls = message.tool_calls or {}
      if #calls == 0 then
        messages[#messages + 1] = message
        emit_stream(options, run_id, session.id, "messages", step, message.content or "")
        local outcome = models.run_result({
          run_id = run_id, output = message.content or "", steps = step, usage = usage,
        })
        after_run_invoked = true
        local cleanup_error = after_run(options, entered, outcome, nil)
        if cleanup_error ~= nil then error(cleanup_error) end
        check_termination(options)
        completion_started = true
        emit(options, "run.completed", session.id, run_id)
        outcome_recorded = true
        execution.record_run_outcome(
          options.outcome_ledger, run_id, session.id, "succeeded", "OK")
        return outcome
      end
      local tool_messages, effective_calls = invoke_tools(options, calls, run_id, session.id)
      local recorded = {}
      for key, value in pairs(message) do recorded[key] = value end
      recorded.tool_calls = effective_calls
      messages[#messages + 1] = recorded
      for _, tool_message in ipairs(tool_messages) do
        messages[#messages + 1] = tool_message
      end
    end
    errors.raise("AGENT_MAX_STEPS", "maximum steps")
  end)
  if not ok then
    local primary = result
    local primary_code = errors.code(primary)
    if (primary_code == "AGENT_CANCELLED" or primary_code == "AGENT_ABORTED")
        and execution.deadline_expired() then
      primary = deadline_error()
      primary_code = errors.code(primary)
    end
    if not after_run_invoked then
      local cleanup_error = after_run(options, entered, nil, primary)
      if cleanup_error ~= nil then
        errors.attach_secondary(primary, cleanup_error)
      end
    end
    local message = type(primary) == "table"
        and (primary.message or tostring(primary)) or tostring(primary)
    local cancelled = primary_code == "AGENT_CANCELLED" or primary_code == "AGENT_ABORTED"
    if cancelled then
      local stream_ok, stream_error = pcall(
        emit_stream, options, run_id, session.id, "values", 0,
        { status = "cancelled", reason = primary_code })
      if not stream_ok then errors.attach_secondary(primary, stream_error) end
    end
    if not completion_started then
      local report_ok, report_error = pcall(
        emit, options, "run.failed", session.id, run_id, { error = message })
      if not report_ok then errors.attach_secondary(primary, report_error) end
    end
    if not outcome_recorded then
      outcome_recorded = true
      local state = cancelled and "cancelled" or "failed"
      local reason = cancelled and primary_code or classified_reason(primary)
      local ledger_ok, ledger_error = pcall(
        execution.record_run_outcome, options.outcome_ledger,
        run_id, session.id, state, reason)
      if not ledger_ok then
        errors.attach_secondary(primary, ledger_error)
      end
    end
    error(primary, 0)
  end
  return result
  end)
end

function M.run_agent(options, session, prompt)
  return execution.with_deadline(options.deadline, run_agent_core, options, session, prompt)
end

return M
