local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local json = require("praxo.json")
local models = require("praxo.models")
local spec = require("praxo.spec")
local Boundary = require("praxo.candidate.errors")

local function check(condition, message)
  if not condition then error(message) end
end

local function find_file(name)
  for _, path in ipairs({ "language/lua/" .. name, name, "../../" .. name }) do
    local handle = io.open(path, "rb")
    if handle ~= nil then
      handle:close()
      return path
    end
  end
  return "language/lua/" .. name
end

local function read_file(path)
  local handle, message = io.open(path, "rb")
  check(handle ~= nil, "cannot read " .. path .. ": " .. tostring(message))
  local text = handle:read("*a")
  handle:close()
  return text
end

local function options(model)
  local result = candidate.options(model)
  result.policy = function(_action) return models.decision({ allowed = true }) end
  result.allowed_tools = {}
  return result
end

local function failure(code, operation, fn)
  local ok, err = pcall(fn)
  check(not ok, "expected failure " .. code)
  check(errors.code(err) == code,
    "expected " .. code .. " got " .. tostring(errors.code(err)))
  check(err.operation == operation,
    "expected operation " .. tostring(operation) .. " got " .. tostring(err.operation))
  return err
end

local function requesting(name)
  return {
    generate = function(_request)
      return models.response({
        message = models.message_assistant("", {
          models.tool_call({ id = "c1", name = name or "echo", arguments = {} }),
        }),
      })
    end,
  }
end

local function metadata_tests()
  local version = read_file(find_file("CANDIDATE_VERSION")):gsub("%s+$", "")
  local released = read_file(find_file("VERSION")):gsub("%s+$", "")
  check(version == candidate.VERSION, "candidate version metadata mismatch")
  check(released == candidate.VERSION, "released version metadata mismatch")
  check(candidate.TARGET_SPEC_VERSION == "0.3.0", "candidate target mismatch")
  check(spec.version == "0.4.0", "release spec binding changed")
  check(candidate.RELEASED_SPEC_VERSION == "0.3.0", "candidate release binding mismatch")

  local contract_doc = json.parse(read_file(find_file("spec/contract-versions.json")))
  local version_entry = contract_doc.versions[spec.version]
  check(version_entry ~= nil and (version_entry.status == "active" or version_entry.status == "supported"), "contract version must be active or supported")
  local exec_dir = version_entry.execution or "execution"
  local catalog = json.parse(read_file(find_file("spec/" .. exec_dir .. "/errors.json")))
  local entries = {}
  for _, entry in ipairs(catalog.codes) do entries[entry.code] = entry end
  for code, known in pairs(Boundary.KNOWN) do
    local entry = entries[code]
    check(entry ~= nil, "catalog missing " .. code)
    check(entry.category == known[1], "catalog category mismatch " .. code)
    local owner = known[2]
    if owner then
      local found = false
      for _, operation in ipairs(entry.operations) do
        if operation == owner then found = true end
      end
      check(found, "catalog operation mismatch " .. code)
    else
      local operations = Boundary.MULTI[code]
      check(operations ~= nil, "multi-operation table missing " .. code)
      for _, operation in ipairs(operations) do
        local found = false
        for _, catalog_operation in ipairs(entry.operations) do
          if catalog_operation == operation then found = true end
        end
        check(found, "catalog multi-operation mismatch " .. code .. "/" .. operation)
      end
    end
  end
  for operation, fallback in pairs(Boundary.FALLBACK) do
    local entry = entries[fallback[1]]
    check(entry ~= nil and entry.category == fallback[2],
      "catalog fallback category mismatch " .. operation)
    local found = false
    for _, catalog_operation in ipairs(entry.operations) do
      if catalog_operation == operation then found = true end
    end
    check(found, "catalog fallback operation mismatch " .. operation)
  end

  local parity = read_file(find_file("spec/parity/lua.md"))
  for _, name in ipairs({
    "candidate.options", "candidate.run", "candidate.all_registered_tools",
    "candidate.classify", "candidate.project", "candidate.VERSION",
    "candidate.TARGET_SPEC_VERSION", "candidate.RELEASED_SPEC_VERSION",
    "candidate.effects", "candidate.outcome", "candidate.metric_labels",
    "praxo.candidate.errors",
  }) do
    check(parity:find(name, 1, true) ~= nil, "parity missing " .. name)
  end
end

local function governance_tests()
  local accessed = 0
  local guarded = {
    generate = function(_request)
      accessed = accessed + 1
      return models.response({ message = models.message_assistant("done") })
    end,
  }
  local raw = candidate.options(guarded)
  raw.events = { emit = function(_event) error("validation must precede event delivery") end }
  raw.middleware = { { before_run = function(_state) error("validation must precede callbacks") end } }
  failure("AGENT_POLICY_REQUIRED", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)
  raw.allow_no_policy = true
  failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)
  raw.allow_no_policy = false
  raw.allow_all_tools = true
  failure("AGENT_POLICY_REQUIRED", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)
  check(accessed == 0, "missing controls cannot access model")
  raw.events = nil
  raw.middleware = {}
  raw.allow_no_policy = true
  check(candidate.run(raw, models.session({ id = "s1" }), "go").output == "done",
    "independent explicit opt-outs")
  raw.model = nil
  failure("AGENT_MODEL_REQUIRED", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)
  raw.model = guarded
  raw.allow_no_policy = "yes"
  failure("AGENT_INVALID_OPTIONS", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)
  raw.allow_no_policy = true
  raw.allowed_tools = {}
  failure("AGENT_INVALID_OPTIONS", "run.validate", function()
    candidate.run(raw, models.session({ id = "s1" }), "go")
  end)

  local count = 0
  local registry = agent.tool_registry()
  agent.register_tool(registry, agent.func_tool("echo", "echo", function(args)
    count = count + 1
    return args
  end))
  local empty = options(requesting("echo"))
  empty.tools = registry
  failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", function()
    candidate.run(empty, models.session({ id = "s1" }), "go")
  end)
  check(count == 0, "explicit empty scope invokes no tools")
  local seen = nil
  empty.model = {
    generate = function(request)
      seen = request.tools
      return models.response({ message = models.message_assistant("done") })
    end,
  }
  candidate.run(empty, models.session({ id = "s1" }), "go")
  check(#seen == 0, "empty scope advertises zero tools")

  local denied = options(guarded)
  denied.allowed_tools = nil
  denied.allow_all_tools = true
  denied.policy = function(_action) return models.decision({ allowed = false }) end
  failure("AGENT_POLICY_DENIED", "policy.authorize", function()
    candidate.run(denied, models.session({ id = "s1" }), "go")
  end)
  denied.allow_all_tools = false
  denied.allow_no_policy = true
  denied.policy = nil
  failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", function()
    candidate.run(denied, models.session({ id = "s1" }), "go")
  end)
  denied.allowed_tools = {}
  denied.policy = function(_action) return models.decision({ allowed = false }) end
  failure("AGENT_POLICY_DENIED", "policy.authorize", function()
    candidate.run(denied, models.session({ id = "s1" }), "go")
  end)
  denied.policy = nil
  denied.require_policy = true
  failure("AGENT_POLICY_REQUIRED", "run.validate", function()
    candidate.run(denied, models.session({ id = "s1" }), "go")
  end)
  denied.require_policy = false
  denied.allowed_tools = nil
  denied.allow_all_tools = true
  denied.require_tool_scope = true
  failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", function()
    candidate.run(denied, models.session({ id = "s1" }), "go")
  end)
  denied.allowed_tools = {}
  denied.allow_all_tools = false
  denied.policy = function(_action) return models.decision({ allowed = true }) end
  check(candidate.run(denied, models.session({ id = "s1" }), "go").output == "done",
    "explicit empty scope valid with required scope")

  local assembled_count = 0
  local assembled_registry = agent.tool_registry()
  agent.register_tool(assembled_registry, agent.func_tool("echo", "echo", function(args)
    assembled_count = assembled_count + 1
    return args
  end))
  local assembled = options(requesting("later"))
  assembled.tools = assembled_registry
  candidate.all_registered_tools(assembled)
  agent.register_tool(assembled_registry, agent.func_tool("later", "later", function()
    assembled_count = assembled_count + 1
  end))
  failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", function()
    candidate.run(assembled, models.session({ id = "s1" }), "go")
  end)
  check(#assembled.allowed_tools == 1 and assembled.allowed_tools[1] == "echo",
    "assembly snapshots registered names")
  check(assembled_count == 0, "late registration not permitted")

  local binding_original_calls = 0
  local binding_replacement_calls = 0
  local binding_registry = agent.tool_registry()
  agent.register_tool(binding_registry, agent.func_tool("echo", "original", function(args)
    binding_original_calls = binding_original_calls + 1
    return args
  end))
  local binding_seen = nil
  local binding_step = 0
  local binding = options({
    generate = function(request)
      if binding_step == 0 then binding_seen = request.tools end
      binding_step = binding_step + 1
      if binding_step == 1 then
        return models.response({
          message = models.message_assistant("", {
            models.tool_call({ id = "c1", name = "echo", arguments = {} }),
          }),
        })
      end
      return models.response({ message = models.message_assistant("done") })
    end,
  })
  binding.tools = binding_registry
  candidate.all_registered_tools(binding)
  agent.register_tool(binding_registry, agent.func_tool("echo", "replacement", function()
    binding_replacement_calls = binding_replacement_calls + 1
    return "replacement"
  end))
  check(candidate.run(binding, models.session({ id = "s1" }), "go").output == "done",
    "assembly binding run completes")
  check(#binding_seen == 1 and binding_seen[1].name == "echo"
    and binding_seen[1].description == "original",
    "assembly binding keeps original advertised spec")
  check(binding_original_calls == 1 and binding_replacement_calls == 0,
    "assembly binding invokes original tool instance")

  local direct = options(guarded)
  check(candidate.run(direct, models.session({ id = "s1" }), "go").output == "done",
    "direct candidate run")
  direct.policy = nil
  failure("AGENT_POLICY_REQUIRED", "run.validate", function()
    candidate.run(direct, models.session({ id = "s1" }), "go")
  end)
  direct.policy = function(_action) return models.decision({ allowed = true }) end
  direct.allowed_tools = nil
  failure("AGENT_TOOL_SCOPE_REQUIRED", "run.validate", function()
    candidate.run(direct, models.session({ id = "s1" }), "go")
  end)
  failure("AGENT_INVALID_OPTIONS", "run.validate", function()
    candidate.run(agent.agent_options(guarded), models.session({ id = "s1" }), "go")
  end)

  local names = { "echo" }
  local captured = nil
  local step = 0
  local frozen_calls = 0
  local frozen_registry = agent.tool_registry()
  agent.register_tool(frozen_registry, agent.func_tool("echo", "echo", function(args)
    frozen_calls = frozen_calls + 1
    return args
  end))
  local frozen = options({
    generate = function(request)
      captured = request
      step = step + 1
      if step == 1 then
        return models.response({
          message = models.message_assistant("", {
            models.tool_call({ id = "c1", name = "echo", arguments = {} }),
          }),
        })
      end
      return models.response({ message = models.message_assistant("done") })
    end,
  })
  frozen.tools = frozen_registry
  frozen.allowed_tools = names
  frozen.system_prompt = "original"
  frozen.tool_choice = { nested = { "original" } }
  frozen.middleware = { {
    before_run = function(_state)
      frozen.policy = function(_action) error("replacement policy") end
      frozen.model = agent.static_model("replacement")
      frozen.system_prompt = "changed"
      frozen.tool_choice.nested[1] = "changed"
      names[1] = "later"
      names[2] = nil
      agent.register_tool(frozen_registry, agent.func_tool("echo", "replacement", function()
        error("replacement tool")
      end))
      frozen.middleware = {}
    end,
  } }
  check(candidate.run(frozen, models.session({ id = "s1" }), "go").output == "done",
    "effective configuration pinned before callbacks")
  check(frozen_calls == 1, "tool binding pinned for run")
  check(captured.tools[1].name == "echo", "advertised names pinned")
  check(captured.messages[1].content == "original", "system prompt copied")
  check(captured.tool_choice.nested[1] == "original", "nested configuration copied")

  local all = options(guarded)
  all.allowed_tools = nil
  all.allow_all_tools = true
  all.tools = agent.tool_registry()
  all.middleware = { {
    before_run = function(_state)
      agent.register_tool(all.tools, agent.func_tool("late", "", function()
        error("late executed")
      end))
    end,
  } }
  all.model = requesting("late")
  failure("AGENT_TOOL_NOT_ALLOWED", "tool.authorize", function()
    candidate.run(all, models.session({ id = "s1" }), "go")
  end)
end

local function error_tests()
  local native = { message = "credential-provider" }
  local cases = {
    { "AGENT_POLICY_FAILED", "policy.authorize", function(configured)
        configured.policy = function(_action) error(native) end
      end },
    { "AGENT_MODEL_FAILED", "model.generate", function(configured)
        configured.model = { generate = function(_request) error(native) end }
      end },
    { "MIDDLEWARE_FAILED", "middleware.invoke", function(configured)
        configured.middleware = { { before_run = function(_state) error(native) end } }
      end },
    { "SINK_DELIVERY_FAILED", "sink.emit", function(configured)
        configured.events = { emit = function(_event) error(native) end }
      end },
    { "STREAM_DELIVERY_FAILED", "stream.deliver", function(configured)
        configured.model = {
          generate = function(_request)
            return models.response({ message = models.message_assistant("done") })
          end,
          stream = function(_request, callback)
            callback("delta")
            return models.response({ message = models.message_assistant("done") })
          end,
        }
        configured.on_delta = function(_delta) error(native) end
      end },
  }
  for _, case in ipairs(cases) do
    local configured = options(agent.static_model("done"))
    case[3](configured)
    local err = failure(case[1], case[2], function()
      candidate.run(configured, models.session({ id = "s1" }), "go")
    end)
    check(err.cause == native, "native cause retained for " .. case[1])
    check(err.projection.code == case[1], "projection code " .. case[1])
    check(err.projection.category == err.category, "projection category " .. case[1])
    check(err.projection.operation == case[2], "projection operation " .. case[1])
    check(err.projection.message == nil and err.projection.cause == nil,
      "projection excludes credentials " .. case[1])
  end

  local events = {}
  local failing = options(agent.static_model("done"))
  failing.model = { generate = function(_request) error(native) end }
  failing.events = { emit = function(event) events[#events + 1] = event end }
  failing.middleware = { { after_run = function(_result, _error_value)
    error("cleanup credential")
  end } }
  local primary = failure("AGENT_MODEL_FAILED", "model.generate", function()
    candidate.run(failing, models.session({ id = "s1" }), "go")
  end)
  check(primary.cause == native, "timeout-like native error not reclassified")
  local last = events[#events]
  check(last ~= nil and last.type == "run.failed", "failed event delivered")
  check(last.data.code == "AGENT_MODEL_FAILED" and last.data.category == "model"
    and last.data.operation == "model.generate", "failed event projection")
  check(last.data.message == nil and last.data.cause == nil and last.data.error == nil,
    "failed event excludes raw message and cause")

  failing.events = { emit = function(event)
    if event.type == "run.failed" then error("report credential") end
  end }
  local reported = failure("AGENT_MODEL_FAILED", "model.generate", function()
    candidate.run(failing, models.session({ id = "s1" }), "go")
  end)
  check(reported.cause == native, "report failure cannot replace primary")

  local spoof = { code = "AGENT_CANCELLED", message = "untrusted", _candidate = true }
  local spoofed = options(agent.static_model("done"))
  spoofed.model = { generate = function(_request) error(spoof) end }
  failure("AGENT_MODEL_FAILED", "model.generate", function()
    candidate.run(spoofed, models.session({ id = "s1" }), "go")
  end)

  local trusted = options(agent.static_model("done"))
  trusted.model = { generate = function(_request) errors.raise("MODEL_HTTP", "credential") end }
  local trusted_error = failure("MODEL_HTTP", "model.generate", function()
    candidate.run(trusted, models.session({ id = "s1" }), "go")
  end)
  check(type(trusted_error.cause) == "table" and trusted_error.cause._praxo_error == true,
    "trusted framework identity retained locally")

  local tool_registry = agent.tool_registry()
  agent.register_tool(tool_registry, agent.func_tool("echo", "echo", function()
    error(native)
  end))
  local invoked = options(requesting("echo"))
  invoked.tools = tool_registry
  invoked.allowed_tools = { "echo" }
  local invocation_error = failure("TOOL_INVOCATION_FAILED", "tool.invoke", function()
    candidate.run(invoked, models.session({ id = "s1" }), "go")
  end)
  check(invocation_error.cause == native, "tool native cause retained")

  local result_registry = agent.tool_registry()
  agent.register_tool(result_registry, agent.func_tool("echo", "echo", function()
    return function() end
  end))
  local bad_result = options(requesting("echo"))
  bad_result.tools = result_registry
  bad_result.allowed_tools = { "echo" }
  failure("TOOL_RESULT", "tool.result", function()
    candidate.run(bad_result, models.session({ id = "s1" }), "go")
  end)

  local unsupported = options(agent.static_model("done"))
  unsupported.on_delta = function(_delta) end
  failure("MODEL_OPERATION_UNSUPPORTED", "model.stream", function()
    candidate.run(unsupported, models.session({ id = "s1" }), "go")
  end)

  local deltas = {}
  local streaming = options({
    generate = function(_request)
      return models.response({ message = models.message_assistant("done") })
    end,
    stream = function(_request, callback)
      callback("delta")
      return models.response({ message = models.message_assistant("streamed") })
    end,
  })
  streaming.on_delta = function(delta) deltas[#deltas + 1] = delta end
  check(candidate.run(streaming, models.session({ id = "s1" }), "go").output == "streamed",
    "stream callback remains bound")
  check(deltas[1] == "delta", "stream delta delivered")

  local cancelled = options(agent.static_model("done"))
  cancelled.cancellation = function() return true end
  failure("AGENT_CANCELLED", "run.execute", function()
    candidate.run(cancelled, models.session({ id = "s1" }), "go")
  end)

  local approval_registry = agent.tool_registry()
  agent.register_tool(approval_registry, agent.func_tool("echo", "echo", function()
    error("must not invoke")
  end))
  local approved = options(requesting("echo"))
  approved.tools = approval_registry
  approved.allowed_tools = nil
  approved.allow_all_tools = true
  approved.allow_no_policy = true
  approved.policy = nil
  approved.interrupt_on = { "echo" }
  failure("AGENT_INTERRUPT_UNHANDLED", "approval.decide", function()
    candidate.run(approved, models.session({ id = "s1" }), "go")
  end)
  approved.on_interrupt = function(_interrupt) return false end
  failure("AGENT_APPROVAL_DENIED", "approval.decide", function()
    candidate.run(approved, models.session({ id = "s1" }), "go")
  end)
  approved.on_interrupt = function(_interrupt) error(native) end
  local approval_error = failure("HOOK_FAILED", "hook.invoke", function()
    candidate.run(approved, models.session({ id = "s1" }), "go")
  end)
  check(approval_error.cause == native, "approval native cause retained")
  approved.on_interrupt = nil
  approved.on_interrupt_decision = function(_interrupt)
    return models.interrupt_decision({ action = "invalid" })
  end
  failure("AGENT_INTERRUPT_DECISION_INVALID", "approval.decide", function()
    candidate.run(approved, models.session({ id = "s1" }), "go")
  end)
  approved.on_interrupt_decision = function(_interrupt)
    return models.interrupt_decision({ action = models.INTERRUPT_REJECT, reason = "no" })
  end
  failure("AGENT_APPROVAL_DENIED", "approval.decide", function()
    candidate.run(approved, models.session({ id = "s1" }), "go")
  end)

  local step_registry = agent.tool_registry()
  agent.register_tool(step_registry, agent.func_tool("echo", "echo", function()
    return "value"
  end))
  local steps = options(requesting("echo"))
  steps.tools = step_registry
  steps.allowed_tools = { "echo" }
  steps.max_steps = 1
  failure("AGENT_MAX_STEPS", "run.execute", function()
    candidate.run(steps, models.session({ id = "s1" }), "go")
  end)

  local legacy = agent.run_agent(agent.agent_options(agent.static_model("legacy")),
    models.session({ id = "legacy" }), "go")
  check(legacy.output == "legacy", "legacy permissive path unchanged")
  check(spec.version == "0.4.0", "release binding changed")
end

local function correlation_tests()
  check(agent.current_correlation() == nil, "candidate correlation starts nil")
  local model_seen = {}
  local policy_seen = {}
  local tool_seen = {}
  local step = 0
  local registry = agent.tool_registry()
  agent.register_tool(registry, agent.func_tool("echo", "Echo", function(arguments)
    tool_seen[#tool_seen + 1] = agent.current_correlation()
    return arguments
  end))
  local parent = candidate.options({
    generate = function(_request)
      model_seen[#model_seen + 1] = agent.current_correlation()
      step = step + 1
      if step == 1 then
        return models.response({ message = models.message_assistant("", {
          models.tool_call({ id = "c1", name = "echo", arguments = { text = "hi" } }),
        }) })
      end
      return models.response({ message = models.message_assistant("done") })
    end,
  })
  parent.tools = registry
  parent.allowed_tools = { "echo" }
  parent.policy = function(_action)
    policy_seen[#policy_seen + 1] = agent.current_correlation()
    return models.decision({ allowed = true })
  end
  local result = candidate.run(parent, models.session({ id = "candidate-session" }), "go")
  check(agent.current_correlation() == nil, "candidate correlation cleared after run")
  local snapshot = model_seen[1]
  check(snapshot ~= nil and snapshot.run_id == result.run_id, "candidate model correlation")
  check(snapshot.root_run_id == result.run_id and snapshot.parent_run_id == ""
    and snapshot.session_id == "candidate-session", "candidate correlation identity")
  check(#model_seen == 2 and model_seen[2] == snapshot, "candidate model calls correlated")
  check(#policy_seen > 0, "candidate policy correlation present")
  for _, value in ipairs(policy_seen) do
    check(value == snapshot, "candidate policy correlation")
  end
  check(#tool_seen == 1 and tool_seen[1] == snapshot, "candidate tool correlation")

  local child_seen = {}
  local child = options({
    generate = function(_request)
      child_seen[#child_seen + 1] = agent.current_correlation()
      return models.response({ message = models.message_assistant("child") })
    end,
  })
  local parent_before = nil
  local parent_after = nil
  local child_result = nil
  local nested = options({
    generate = function(_request)
      parent_before = agent.current_correlation()
      child_result = candidate.run(child, models.session({ id = "child-session" }), "child")
      parent_after = agent.current_correlation()
      return models.response({ message = models.message_assistant("nested") })
    end,
  })
  local nested_result = candidate.run(nested, models.session({ id = "outer-session" }), "go")
  check(agent.current_correlation() == nil, "candidate correlation cleared after nested run")
  check(parent_before ~= nil and parent_before.run_id == nested_result.run_id,
    "candidate nested parent run id")
  check(parent_after == parent_before, "candidate nested restores parent correlation")
  local child_snapshot = child_seen[1]
  check(child_snapshot ~= nil and child_snapshot.run_id == child_result.run_id,
    "candidate child run id")
  check(child_snapshot.run_id ~= parent_before.run_id, "candidate child distinct run id")
  check(child_snapshot.root_run_id == parent_before.run_id, "candidate child root run id")
  check(child_snapshot.parent_run_id == parent_before.run_id, "candidate child parent run id")
  check(child_snapshot.session_id == "child-session", "candidate child session id")

  local error_seen = nil
  local ok_error, error_value = pcall(candidate.run, options({
    generate = function(_request)
      error_seen = agent.current_correlation()
      error("candidate model boom", 0)
    end,
  }), models.session({ id = "error-session" }), "go")
  check(not ok_error and error_value ~= nil, "candidate failing model raised")
  check(error_seen ~= nil and error_seen.session_id == "error-session",
    "candidate correlation visible during failing callback")
  check(agent.current_correlation() == nil, "candidate correlation cleared after error")
end

metadata_tests()
governance_tests()
error_tests()
correlation_tests()
print("lua candidate tests passed")
