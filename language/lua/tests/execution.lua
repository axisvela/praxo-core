local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local models = require("praxo.models")

local function check(condition, message)
  if not condition then error(message) end
end

local function run(name, fn)
  local ok, failure = pcall(fn)
  if not ok then error(name .. ": " .. tostring(failure), 0) end
  print("lua execution test: " .. name)
end

local function options(model)
  local value = candidate.options(model)
  value.policy = function(_action) return models.decision({ allowed = true }) end
  value.allowed_tools = {}
  return value
end

local function static_model(content)
  return {
    generate = function(_request)
      return models.response({ message = models.message_assistant(content) })
    end,
  }
end

local function terminal_count(events)
  local count = 0
  for _, event in ipairs(events) do
    if event == "run.completed" or event == "run.failed" then count = count + 1 end
  end
  return count
end

local function exec_01_effective_history()
  local registry = agent.tool_registry()
  local original_calls, replacement_calls, untouched_calls = 0, 0, 0
  local original_arguments, replacement_arguments = nil, nil
  agent.register_tool(registry, agent.func_tool("echo", "echo", function(arguments)
    original_calls = original_calls + 1
    original_arguments = arguments
    return "original-result"
  end))
  agent.register_tool(registry, agent.func_tool("replacement", "replacement", function(arguments)
    replacement_calls = replacement_calls + 1
    replacement_arguments = arguments
    return "replacement-result"
  end))
  agent.register_tool(registry, agent.func_tool("other", "other", function(arguments)
    untouched_calls = untouched_calls + 1
    return arguments
  end))

  local proposal = models.message_assistant("tool proposal", {
    models.tool_call({ id = "c1", name = "echo", arguments = { text = "original" } }),
    models.tool_call({ id = "c2", name = "other", arguments = { value = "untouched" } }),
  })
  local captured = nil
  local step = 0
  local model = {
    generate = function(request)
      step = step + 1
      if step == 1 then
        return models.response({ message = proposal })
      end
      captured = request
      return models.response({ message = models.message_assistant("final") })
    end,
  }
  local configured = options(model)
  configured.tools = registry
  configured.allowed_tools = { "echo", "replacement", "other" }
  configured.middleware = { {
    before_tool = function(call)
      if call.id == "c1" then
        call.id = "replacement-id"
        call.name = "replacement"
        call.arguments = { text = "edited" }
      end
      return call
    end,
  } }

  local result = candidate.run(configured, models.session({ id = "exec-01" }), "go")
  check(result.output == "final", "final output")
  check(replacement_calls == 1 and original_calls == 0, "effective tool executed")
  check(untouched_calls == 1, "untouched tool executed")
  check(replacement_arguments.text == "edited", "effective arguments executed")
  check(original_arguments == nil, "stale original call executed")

  check(proposal.tool_calls[1].id == "c1" and proposal.tool_calls[1].name == "echo",
    "original proposal not mutated")

  local assistant = nil
  local tool_ids = {}
  for _, message in ipairs(captured.messages) do
    if message.role == models.ASSISTANT and #(message.tool_calls or {}) > 0 then
      assistant = message
    end
    if message.role == models.TOOL then
      tool_ids[#tool_ids + 1] = message.tool_id
    end
  end
  check(assistant ~= nil, "recorded assistant call missing")
  check(#assistant.tool_calls == 2, "recorded call count")
  check(assistant.tool_calls[1].id == "replacement-id"
    and assistant.tool_calls[1].name == "replacement"
    and assistant.tool_calls[1].arguments.text == "edited", "effective first call history")
  check(assistant.tool_calls[2].id == "c2" and assistant.tool_calls[2].name == "other",
    "untouched second call history")
  for _, call in ipairs(assistant.tool_calls) do
    check(call.id ~= "c1" and call.name ~= "echo", "stale original call remained")
    if call.arguments and call.arguments.text ~= nil then
      check(call.arguments.text ~= "original", "stale original arguments remained")
    end
  end
  check(tool_ids[1] == "replacement-id" and tool_ids[2] == "c2", "results paired by final id")
end

local function exec_01_hitl_history()
  local registry = agent.tool_registry()
  local invoked = {}
  agent.register_tool(registry, agent.func_tool("echo", "echo", function(arguments)
    invoked[#invoked + 1] = arguments
    return "hitl-result"
  end))

  local proposal = models.message_assistant("proposal", {
    models.tool_call({ id = "c1", name = "echo", arguments = { text = "original" } }),
  })
  local captured = nil
  local step = 0
  local model = {
    generate = function(request)
      step = step + 1
      if step == 1 then
        return models.response({ message = proposal })
      end
      captured = request
      return models.response({ message = models.message_assistant("final") })
    end,
  }

  local configured = options(model)
  configured.tools = registry
  configured.allowed_tools = { "echo" }
  configured.interrupt_on = { "echo" }
  configured.on_interrupt_decision = function(_interrupt)
    return models.interrupt_decision({
      action = models.INTERRUPT_EDIT, arguments = { text = "approved" },
    })
  end

  local result = candidate.run(configured, models.session({ id = "exec-01b" }), "go")
  check(result.output == "final", "hitl final output")
  check(#invoked == 1 and invoked[1].text == "approved", "hitl effective arguments executed")
  check(proposal.tool_calls[1].arguments.text == "original", "hitl proposal not mutated")

  local assistant, tool_id = nil, nil
  for _, message in ipairs(captured.messages) do
    if message.role == models.ASSISTANT and #(message.tool_calls or {}) > 0 then
      assistant = message
    end
    if message.role == models.TOOL then tool_id = message.tool_id end
  end
  check(assistant ~= nil and #assistant.tool_calls == 1, "hitl recorded call")
  check(assistant.tool_calls[1].id == "c1" and assistant.tool_calls[1].name == "echo",
    "hitl effective identity")
  check(assistant.tool_calls[1].arguments.text == "approved", "hitl effective arguments history")
  check(tool_id == "c1", "hitl result paired by id")
end

local function exec_01_batch_history()
  local registry = agent.tool_registry()
  local replacement_args, original_calls = nil, 0
  agent.register_tool(registry, agent.func_tool("echo", "echo", function(_arguments)
    original_calls = original_calls + 1
    return "original"
  end))
  agent.register_tool(registry, agent.func_tool("replacement", "replacement", function(arguments)
    replacement_args = arguments
    return "replacement"
  end))
  agent.register_tool(registry, agent.func_tool("other", "other", function(arguments)
    return arguments
  end))

  local proposal = models.message_assistant("proposal", {
    models.tool_call({ id = "c1", name = "echo", arguments = { text = "original" } }),
    models.tool_call({ id = "c2", name = "other", arguments = { value = "untouched" } }),
  })
  local captured = nil
  local step = 0
  local model = {
    generate = function(request)
      step = step + 1
      if step == 1 then
        return models.response({ message = proposal })
      end
      captured = request
      return models.response({ message = models.message_assistant("final") })
    end,
  }

  local configured = options(model)
  configured.tools = registry
  configured.allowed_tools = { "echo", "replacement", "other" }
  configured.max_parallel_tools = 2
  configured.middleware = { {
    before_tool = function(call)
      if call.id == "c1" then
        call.id = "replacement-id"
        call.name = "replacement"
        call.arguments = { text = "edited" }
      end
      return call
    end,
  } }

  local result = candidate.run(configured, models.session({ id = "exec-01c" }), "go")
  check(result.output == "final", "batch final output")
  check(original_calls == 0 and replacement_args.text == "edited", "batch effective tool")
  check(proposal.tool_calls[1].id == "c1", "batch proposal not mutated")

  local assistant, tool_ids = nil, {}
  for _, message in ipairs(captured.messages) do
    if message.role == models.ASSISTANT and #(message.tool_calls or {}) > 0 then
      assistant = message
    end
    if message.role == models.TOOL then tool_ids[#tool_ids + 1] = message.tool_id end
  end
  check(assistant ~= nil and #assistant.tool_calls == 2, "batch recorded calls")
  check(assistant.tool_calls[1].id == "replacement-id"
    and assistant.tool_calls[1].name == "replacement"
    and assistant.tool_calls[1].arguments.text == "edited", "batch effective first call")
  check(assistant.tool_calls[2].id == "c2" and assistant.tool_calls[2].name == "other",
    "batch untouched second call")
  for _, call in ipairs(assistant.tool_calls) do
    check(call.id ~= "c1" and call.name ~= "echo", "batch stale original call")
  end
  check(tool_ids[1] == "replacement-id" and tool_ids[2] == "c2", "batch result pairing")
end

local function exec_02_model_middleware_order()
  local order = {}
  local function entry(name)
    return function(kind, request, callback, next_call)
      order[#order + 1] = name .. ":" .. kind
      return next_call(kind, request, callback)
    end
  end

  local model = {
    generate = function(_request)
      return models.response({ message = models.message_assistant("non-stream") })
    end,
    stream = function(_request, callback)
      callback("delta")
      return models.response({ message = models.message_assistant("streamed") })
    end,
  }

  local plain = options(model)
  plain.model_middleware = { entry("first"), entry("second") }
  local plain_result = candidate.run(plain, models.session({ id = "exec-02" }), "go")
  check(plain_result.output == "non-stream", "non-stream output")
  check(#order == 2 and order[1] == "first:generate" and order[2] == "second:generate",
    "non-stream middleware order")

  order = {}
  local streaming = options(model)
  streaming.model_middleware = { entry("first"), entry("second") }
  streaming.on_delta = function(_delta) end
  local stream_result = candidate.run(streaming, models.session({ id = "exec-02" }), "go")
  check(stream_result.output == "streamed", "stream output")
  check(#order == 2 and order[1] == "first:stream" and order[2] == "second:stream",
    "stream middleware order")
end

local function exec_03_batch_outcomes()
  local native = { message = "tool failed" }
  local fail_calls, ok_calls = 0, 0
  local registry = agent.tool_registry()
  agent.register_tool(registry, agent.func_tool("fail", "fail", function(_arguments)
    fail_calls = fail_calls + 1
    error(native)
  end))
  agent.register_tool(registry, agent.func_tool("ok", "ok", function(_arguments)
    ok_calls = ok_calls + 1
    return "ok-result"
  end))

  local step = 0
  local model = {
    generate = function(_request)
      step = step + 1
      if step == 1 then
        return models.response({ message = models.message_assistant("", {
          models.tool_call({ id = "one", name = "fail", arguments = {} }),
          models.tool_call({ id = "two", name = "ok", arguments = {} }),
        }) })
      end
      return models.response({ message = models.message_assistant("done") })
    end,
  }

  local observed = {}
  local configured = options(model)
  configured.tools = registry
  configured.allowed_tools = { "fail", "ok" }
  configured.max_parallel_tools = 2
  configured.on_tool_result = function(call, value, failure)
    observed[#observed + 1] = {
      name = call.name,
      value = value,
      code = failure and errors.code(failure) or nil,
    }
  end

  local ok, failure = pcall(candidate.run, configured, models.session({ id = "exec-03" }), "go")
  check(not ok, "batch failure expected")
  check(errors.code(failure) == "TOOL_INVOCATION_FAILED", "first error primary")
  check(type(failure.cause) == "table" and failure.cause == native, "first cause retained")
  check(fail_calls == 1 and ok_calls == 1, "both started tools executed")
  check(#observed == 2, "every outcome observed")
  check(observed[1].name == "fail" and observed[1].code == "TOOL_INVOCATION_FAILED",
    "failed outcome observed")
  check(observed[2].name == "ok" and observed[2].value == "ok-result"
    and observed[2].code == nil, "later outcome observed after earlier failure")
end

local function exec_04_cancel_commit()
  local cancelled = false
  local events = {}
  local projections = {}
  local configured = options(static_model("done"))
  configured.cancellation = function() return cancelled end
  configured.events = { emit = function(event) events[#events + 1] = event.type end }
  configured.on_stream = function(part)
    if part.kind == "values" and type(part.data) == "table"
        and part.data.status == "cancelled" then
      projections[#projections + 1] = part
    end
  end
  configured.middleware = { {
    after_run = function(_result, _failure)
      cancelled = true
    end,
  } }

  local ok, failure = pcall(candidate.run, configured, models.session({ id = "exec-04" }), "go")
  check(not ok and errors.code(failure) == "AGENT_CANCELLED", "pre-commit cancellation wins")
  check(#events == 2 and events[1] == "run.started" and events[2] == "run.failed",
    "pre-commit cancellation terminal")
  check(terminal_count(events) == 1, "pre-commit single terminal event")
  check(#projections == 1 and projections[1].step == 0
    and projections[1].data.status == "cancelled"
    and projections[1].data.reason == "AGENT_CANCELLED",
    "pre-commit cancellation stream projection")

  cancelled = false
  events = {}
  local committed = options(static_model("done"))
  committed.cancellation = function() return cancelled end
  committed.events = { emit = function(event)
    events[#events + 1] = event.type
    if event.type == "run.completed" then cancelled = true end
  end }
  local result = candidate.run(committed, models.session({ id = "exec-04" }), "go")
  check(result.output == "done", "committed completion retained")
  check(#events == 2 and events[1] == "run.started" and events[2] == "run.completed",
    "committed completion terminal")
  check(terminal_count(events) == 1, "committed single terminal event")

  local stream_failed_events = {}
  local stream_failed = options(static_model("done"))
  stream_failed.cancellation = function() return true end
  stream_failed.events = { emit = function(event)
    stream_failed_events[#stream_failed_events + 1] = event.type
  end }
  stream_failed.on_stream = function(part)
    if part.kind == "values" and type(part.data) == "table"
        and part.data.status == "cancelled" then
      error("stream failed")
    end
  end
  local stream_failed_ok, stream_failure = pcall(
    candidate.run, stream_failed, models.session({ id = "exec-04-stream" }), "go"
  )
  check(not stream_failed_ok
    and errors.code(stream_failure) == "AGENT_CANCELLED"
    and stream_failure.operation == "run.execute",
    "cancellation preserved across stream failure")
  check(#stream_failed_events == 2
    and stream_failed_events[1] == "run.started"
    and stream_failed_events[2] == "run.failed",
    "cancellation stream failure terminal")
end

local function exec_05_primary_survives()
  local native = { message = "tool failed" }
  local registry = agent.tool_registry()
  agent.register_tool(registry, agent.func_tool("boom", "boom", function(_arguments)
    error(native)
  end))

  local step = 0
  local model = {
    generate = function(_request)
      step = step + 1
      if step == 1 then
        return models.response({ message = models.message_assistant("", {
          models.tool_call({ id = "one", name = "boom", arguments = {} }),
        }) })
      end
      return models.response({ message = models.message_assistant("done") })
    end,
  }

  local configured = options(model)
  configured.tools = registry
  configured.allowed_tools = { "boom" }
  configured.middleware = { {
    after_run = function(_result, _failure)
      error("cleanup failed")
    end,
  } }
  configured.events = { emit = function(event)
    if event.type == "run.failed" then error("report failed") end
  end }

  local ok, failure = pcall(candidate.run, configured, models.session({ id = "exec-05" }), "go")
  check(not ok, "primary failure expected")
  check(errors.code(failure) == "TOOL_INVOCATION_FAILED", "primary survives cleanup and reporting")
  check(failure.cause == native, "primary cause retained")
end

local function exec_06_completion_delivery()
  local events = {}
  local configured = options(static_model("done"))
  configured.events = { emit = function(event)
    events[#events + 1] = event.type
    if event.type == "run.completed" then error("delivery failed") end
  end }

  local ok, failure = pcall(candidate.run, configured, models.session({ id = "exec-06" }), "go")
  check(not ok and errors.code(failure) == "SINK_DELIVERY_FAILED", "delivery failure reported")
  check(#events == 2 and events[1] == "run.started" and events[2] == "run.completed",
    "no opposite terminal event")
  check(terminal_count(events) == 1, "single completed terminal event")
end

local function err_03_effect_certainty()
  local unknown = candidate.effects({ code = "AGENT_CANCELLED" })
  check(unknown.effectCertainty == "unknown" and unknown.retryAuthorized == false,
    "code does not establish effects")
  local deadline = candidate.effects({ code = "AGENT_DEADLINE_EXCEEDED" })
  check(deadline.effectCertainty == "unknown" and deadline.retryAuthorized == false,
    "deadline does not establish effects")
  local committed = candidate.effects({ effect_verified = true })
  check(committed.effectCertainty == "committed" and committed.retryAuthorized == false,
    "verified effect committed without retry safety")
  local no_effect = candidate.effects({ pre_effect_verified = true })
  check(no_effect.effectCertainty == "no-effect" and no_effect.retryAuthorized == false,
    "verified pre-effect no-effect")
  local retry = candidate.effects({ effect_verified = true, retry_safe = true })
  check(retry.effectCertainty == "committed" and retry.retryAuthorized == true,
    "retry requires explicit safety")
  local retry_without_evidence = candidate.effects({ retry_safe = true })
  check(retry_without_evidence.effectCertainty == "unknown"
    and retry_without_evidence.retryAuthorized == false, "retry needs verified effect")
  local contradictory = pcall(candidate.effects, {
    effect_verified = true, pre_effect_verified = true,
  })
  check(not contradictory, "contradictory effect evidence rejected")

  local outcome = candidate.outcome({
    execution_state = "failed",
    reason_code = "AGENT_CANCELLED",
  })
  check(outcome.executionState == "failed" and outcome.reasonCode == "AGENT_CANCELLED"
    and outcome.effectCertainty == "unknown" and outcome.retryAuthorized == false,
    "outcome keeps state, reason and effects independent")
  local verified = candidate.outcome({
    execution_state = "completed",
    reason_code = "TOOL_RESULT",
    effect_verified = true,
    retry_safe = true,
  })
  check(verified.effectCertainty == "committed" and verified.retryAuthorized == true,
    "outcome explicit verified effect")
  local states = {}
  for _, state in ipairs(candidate.EXECUTION_STATES) do states[state] = true end
  check(states.failed and states.completed and states.cancelled, "execution states")
  local certainties = {}
  for _, value in ipairs(candidate.EFFECT_CERTAINTY) do certainties[value] = true end
  check(certainties.committed and certainties["no-effect"] and certainties.unknown,
    "effect certainty values")
  check(not pcall(candidate.outcome, { execution_state = "unknown", reason_code = "X" }),
    "invalid execution state rejected")
  check(not pcall(candidate.outcome, { execution_state = "failed" }),
    "missing reason code rejected")
end

local function obs_01_metric_labels()
  local labels = candidate.metric_labels({
    code = "AGENT_MAX_STEPS", category = "resource", operation = "run.execute",
  })
  check(labels.code == "AGENT_MAX_STEPS" and labels.category == "resource"
    and labels.operation == "run.execute", "bounded labels")
  for key, _ in pairs(labels) do
    check(key == "code" or key == "category" or key == "operation",
      "unexpected projected label " .. key)
  end

  local base = { code = "AGENT_MAX_STEPS", category = "resource", operation = "run.execute" }
  for _, name in ipairs({
    "run_id", "session_id", "message", "tool_name", "url", "arguments", "cause",
  }) do
    local value = {}
    for key, item in pairs(base) do value[key] = item end
    value[name] = "unbounded"
    check(not pcall(candidate.metric_labels, value), "rejected metric label " .. name)
  end
  local missing = { code = "AGENT_MAX_STEPS", category = "resource" }
  check(not pcall(candidate.metric_labels, missing), "missing metric label rejected")
  local wrong_category = {
    code = "AGENT_MAX_STEPS", category = "governance", operation = "run.execute",
  }
  check(not pcall(candidate.metric_labels, wrong_category), "mismatched category rejected")
  local wrong_operation = {
    code = "AGENT_MAX_STEPS", category = "resource", operation = "tool.invoke",
  }
  check(not pcall(candidate.metric_labels, wrong_operation), "mismatched operation rejected")
  local unknown = {
    code = "NOT_A_CATALOG_CODE", category = "internal", operation = "run.execute",
  }
  check(not pcall(candidate.metric_labels, unknown), "unknown metric code rejected")
end

run("EXEC-01 effective call history", exec_01_effective_history)
run("EXEC-01 HITL edit history", exec_01_hitl_history)
run("EXEC-01 batch history", exec_01_batch_history)
run("EXEC-02 model middleware ordering", exec_02_model_middleware_order)
run("EXEC-03 batch outcome observation", exec_03_batch_outcomes)
run("EXEC-04 cancellation commit ordering", exec_04_cancel_commit)
run("EXEC-05 primary error precedence", exec_05_primary_survives)
run("EXEC-06 completion delivery", exec_06_completion_delivery)
run("ERR-03 effect certainty", err_03_effect_certainty)
run("OBS-01 bounded metric labels", obs_01_metric_labels)
