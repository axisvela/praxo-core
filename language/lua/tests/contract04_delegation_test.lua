package.path = table.concat({ "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", "./?/init.lua", package.path }, ";")

local support = require("tests.contract04_support")
local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")
local models = require("praxo.models")
local input = require("praxo.contract04.delegation_input")
local node_module = require("praxo.contract04.delegation_node")
local manager_module = require("praxo.contract04.delegation_manager")
local trace = require("praxo.contract04.delegation_trace")

local check = support.check

local function expect_reason(reason, fn)
  local ok, err = pcall(fn)
  check(not ok, "expected delegation error " .. reason)
  check(input.reason_of(err) == reason,
    "expected reason " .. reason .. ", got " .. tostring(input.reason_of(err)))
end

local function allow_policy()
  return function(_action) return models.decision({ allowed = true }) end
end

local function text_response(content)
  return models.response({ message = models.message_assistant(content or "done") })
end

local function tool_response(name)
  return models.response({
    message = models.message_assistant("", {
      models.tool_call({ id = "c1", name = name, arguments = {} }),
    }),
  })
end

local function host_model(handler)
  local self = { calls = 0 }
  self.generate = function(request)
    self.calls = self.calls + 1
    return handler(request, self)
  end
  return self
end

local function host_tool(name, counter, should_fail)
  return {
    name = name,
    description = name,
    invoke = function(arguments)
      if counter then counter[#counter + 1] = arguments end
      if should_fail then error("effect unknown") end
      return arguments or {}
    end,
  }
end

local function default_limits(child, model, tool, depth)
  return { child_runs = child or 64, model_calls = model or 128, tool_calls = tool or 64, max_depth = depth or 2 }
end

local function traces_17()
  local fixture = support.read_json(support.find_file("spec/contract-0.4.0/delegation.json"))
  check(#fixture.cases == 17, "17 delegation cases expected")
  for _, case in ipairs(fixture.cases) do
    local result = trace.replay_case(fixture.root, case)
    for index, step in ipairs(case.steps) do
      check(result.outcomes[index] == step.expect,
        case.id .. " step " .. index .. " outcome " .. tostring(result.outcomes[index])
          .. " ~= " .. tostring(step.expect))
    end
    check(#result.outcomes == #case.steps, case.id .. " outcome count")
    check(js.deep_equal(result.consumed, case.expect.consumed),
      case.id .. " consumed mismatch: " .. json.encode(result.consumed))
    check(result.effects == case.expect.effects,
      case.id .. " effects " .. tostring(result.effects) .. " ~= " .. tostring(case.expect.effects))
  end
end

local function strict_limits_and_launch_input()
  local valid = { childRuns = 0, modelCalls = 1, toolCalls = 2, maxDepth = 3 }
  local parsed = input.parse_limits(valid)
  check(parsed.child_runs == 0 and parsed.model_calls == 1
    and parsed.tool_calls == 2 and parsed.max_depth == 3, "parse_limits valid")
  local parsed_json = input.parse_limits(json.encode(valid))
  check(parsed_json.max_depth == 3, "parse_limits json parity")
  local bad_values = { true, false, -1, 1.5, 2.0, 2147483648, "1", {}, { 1 } }
  for _, key in ipairs({ "childRuns", "modelCalls", "toolCalls", "maxDepth" }) do
    for _, bad in ipairs(bad_values) do
      local doc = {}
      for k, v in pairs(valid) do doc[k] = v end
      doc[key] = bad
      expect_reason("input-denied", function() input.parse_limits(doc) end)
    end
    local missing = {}
    for k, v in pairs(valid) do if k ~= key then missing[k] = v end end
    expect_reason("input-denied", function() input.parse_limits(missing) end)
  end
  local bad_jsons = {
    '{"childRuns":0,"childRuns":1,"modelCalls":1,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3} {}',
    '{"childRuns":0,"modelCalls":1e0,"toolCalls":2,"maxDepth":3}',
    '{"childRuns":0,"modelCalls":1,"toolCalls":2,"maxDepth":3,"extra":0}',
  }
  for _, raw in ipairs(bad_jsons) do
    expect_reason("input-denied", function() input.parse_limits(raw) end)
  end
  local root_ok = { limits = { childRuns = 2, modelCalls = 3, toolCalls = 4 }, maxDepth = 1 }
  check(input.limits_from_root(root_ok).max_depth == 1, "limits_from_root valid")
  for _, bad in ipairs({ true, 1.0, -1, 2147483648, "2" }) do
    local bad_root = {
      limits = { childRuns = 2, modelCalls = 3, toolCalls = bad }, maxDepth = 1,
    }
    expect_reason("input-denied", function() input.limits_from_root(bad_root) end)
  end
  expect_reason("input-denied", function()
    input.limits_from_root({ limits = { childRuns = 2, modelCalls = 3 }, maxDepth = 1 })
  end)
  for _, key in ipairs({
    "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry",
  }) do
    local payload = { prompt = "x", tools = {}, [key] = 0 }
    expect_reason("reset-denied", function() input.parse_launch(payload) end)
  end
  local prompt, scope = input.parse_launch({ prompt = "read", tools = {} })
  check(prompt == "read" and #scope == 0, "parse_launch valid")
  local bad_launches = {
    '{"prompt":"x","tools":null}',
    '{"prompt":"x","tools":[],"extra":1}',
    '[1,2]',
  }
  for _, raw in ipairs(bad_launches) do
    expect_reason("input-denied", function() input.parse_launch(raw) end)
  end
end

local function named_reservations_and_cancel_semantics()
  local counter = {}
  local root = node_module.new_root(
    { generate = function() return text_response("done") end },
    { host_tool("read", counter) }, { "read" }, { "read" }, allow_policy(),
    default_limits(2, 2, 2, 2)
  )
  local ledger = root.ledger
  ledger:reserve_named(root, "modelCalls", "r1")
  expect_reason("reservation-denied", function()
    ledger:reserve_named(root, "modelCalls", "r1")
  end)
  ledger:release_named("r1")
  expect_reason("reservation-denied", function()
    ledger:reserve_named(root, "modelCalls", "r1")
  end)
  expect_reason("reservation-denied", function() ledger:release_named("missing") end)
  expect_reason("reservation-denied", function() ledger:dispatch_named("missing") end)
  ledger:reserve_named(root, "modelCalls", "r2")
  ledger:dispatch_named("r2")
  expect_reason("reservation-denied", function() ledger:release_named("r2") end)
  expect_reason("reservation-denied", function() ledger:dispatch_named("r2") end)
  check(js.deep_equal(root:usage(), { 0, 1, 0 }), "named reservation usage")

  local child = root:child({ "read" })
  local prepared = child:prepare_tool("read", {})
  child:cancel()
  local ok, err = pcall(function() prepared:dispatch() end)
  check(not ok and (input.reason_of(err) == "cancelled"
    or input.reason_of(err) == "reservation-denied"), "cancelled between reserve and dispatch")
  check(#counter == 0 and root:usage()[3] == 0, "cancelled reservation produced effect")

  local tool_call = root:prepare_tool("read", {})
  tool_call:dispatch()
  check(#counter == 1 and root:usage()[3] == 1, "native tool call dispatch effect")
  expect_reason("reservation-denied", function() tool_call.reservation:release() end)
  root:cancel()
end

local function admission_depth_and_forged_handles()
  local root = node_module.new_root(
    { generate = function() return text_response("done") end },
    {}, {}, {}, allow_policy(), default_limits(32, 0, 0, 1)
  )
  local manager = manager_module.new(root, { workers = 8, capacity = 64 })
  local admitted, denied = {}, 0
  for index = 1, 64 do
    local ok, handle = pcall(function()
      return manager:launch(manager:root(), "run", {})
    end)
    if ok then
      admitted[#admitted + 1] = handle
    elseif input.reason_of(handle) == "budget-denied" then
      denied = denied + 1
    else
      error("unexpected admission error: " .. tostring(input.reason_of(handle)))
    end
  end
  check(#admitted == 32 and denied == 32,
    "64 admissions must split 32/32, got " .. #admitted .. "/" .. denied)
  for _, handle in ipairs(admitted) do
    expect_reason("depth-denied", function() manager:launch(handle, "nested", {}) end)
  end
  check(js.deep_equal(root:usage(), { 32, 0, 0 }), "admission usage")
  manager:cancel(admitted[1])
  expect_reason("budget-denied", function()
    manager:launch(manager:root(), "after cancel", {})
  end)
  check(js.deep_equal(root:usage(), { 32, 0, 0 }), "admission not refunded on cancel")

  local foreign_root = node_module.new_root(
    { generate = function() return text_response("done") end },
    {}, {}, {}, allow_policy(), default_limits(1, 1, 1, 1)
  )
  local foreign_manager = manager_module.new(foreign_root, { workers = 1, capacity = 1 })
  local forged_values = {
    nil, "root", { manager = manager, node = root, id = "root" },
    manager_module.new(root, { workers = 1, capacity = 1 }):root(),
  }
  for _, forged in ipairs(forged_values) do
    expect_reason("parent-denied", function() manager:launch(forged, "x", {}) end)
    expect_reason("parent-denied", function() manager:cancel(forged) end)
  end
  manager:close()
  foreign_manager:close()

  expect_reason("input-denied", function()
    manager_module.new(root, { workers = 0, capacity = 1 })
  end)
  expect_reason("input-denied", function()
    manager_module.new(root, { workers = 1025, capacity = 1 })
  end)
  expect_reason("input-denied", function()
    manager_module.new(root, { workers = 1, capacity = 65537 })
  end)
  local fresh_root = node_module.new_root(
    { generate = function() return text_response("done") end },
    {}, {}, {}, allow_policy(), default_limits(1, 1, 1, 1)
  )
  local child = fresh_root:child({})
  expect_reason("input-denied", function()
    manager_module.new(child, { workers = 1, capacity = 1 })
  end)
  fresh_root:cancel()
end

local function real_agent_shared_model_budget()
  local source = host_model(function() return text_response("done") end)
  local counter = {}
  local root = node_module.new_root(
    source, { host_tool("read", counter) }, { "read" }, { "read" }, allow_policy(),
    default_limits(32, 1, 1, 2)
  )
  local manager = manager_module.new(root, { workers = 8, capacity = 32 })
  local handles = {}
  for index = 1, 32 do
    handles[index] = manager:launch(manager:root(), "read", { "read" })
  end
  local completed, failed = 0, 0
  for _, handle in ipairs(handles) do
    local task = manager:wait(handle)
    if task.status == manager_module.STATUS_COMPLETED then
      completed = completed + 1
    elseif task.status == manager_module.STATUS_FAILED then
      failed = failed + 1
    end
  end
  check(completed == 1 and failed == 31,
    "shared model budget completed=" .. completed .. " failed=" .. failed)
  check(source.calls == 1 and #counter == 0, "shared model source calls/effects")
  check(js.deep_equal(root:usage(), { 32, 1, 0 }), "shared model usage")
  manager:close()

  local source2 = host_model(function(request)
    local has_tool = false
    for _, message in ipairs(request.messages or {}) do
      if message.role == models.TOOL then has_tool = true end
    end
    if has_tool then return text_response("done") end
    return tool_response("read")
  end)
  local counter2 = {}
  local root2 = node_module.new_root(
    source2, { host_tool("read", counter2) }, { "read" }, { "read" }, allow_policy(),
    default_limits(64, 128, 1, 1)
  )
  local manager2 = manager_module.new(root2, { workers = 16, capacity = 64 })
  local handles2 = {}
  for index = 1, 16 do
    handles2[index] = manager2:launch(manager2:root(), "read", { "read" })
  end
  local completed2 = 0
  for _, handle in ipairs(handles2) do
    if manager2:wait(handle).status == manager_module.STATUS_COMPLETED then
      completed2 = completed2 + 1
    end
  end
  check(completed2 == 1 and #counter2 == 1, "concurrent tool budget effects")
  check(js.deep_equal(root2:usage(), { 16, 17, 1 }), "concurrent tool usage")
  manager2:close()
end

local function policy_inheritance_and_argument_isolation()
  for _, denied_at in ipairs({ "none", "root", "child", "grandchild" }) do
    local model = host_model(function(request)
      for _, message in ipairs(request.messages or {}) do
        if message.role == models.TOOL then return text_response("done") end
      end
      return tool_response("read")
    end)
    local counter = {}
    local deny_hook = function(_action)
      return models.decision({ allowed = false })
    end
    local root_hook = (denied_at == "root") and deny_hook or allow_policy()
    local root = node_module.new_root(
      model, { host_tool("read", counter) }, { "read" }, { "read" }, root_hook,
      default_limits(2, 8, 1, 2)
    )
    local child = root:child({ "read" }, denied_at == "child" and deny_hook or nil)
    local grandchild = child:child({ "read" }, denied_at == "grandchild" and deny_hook or nil)
    local ok, _ = pcall(function()
      grandchild:run(models.session({ id = "gc" }), "read")
    end)
    local expected = (denied_at == "none") and 1 or 0
    check(#counter == expected and root:usage()[3] == expected
      and ok == (denied_at == "none"),
      "policy inheritance " .. denied_at .. " effects=" .. #counter)
    root:cancel()
  end

  local parent_hook = function(action)
    action.arguments.nested.value = "mutated"
    action.arguments.number = 0
    return models.decision({ allowed = true })
  end
  local inspecting = function(action)
    return models.decision({
      allowed = action.arguments.nested.value == "original" and action.arguments.number == 9007199254740993,
    })
  end
  local root = node_module.new_root(
    { generate = function() return text_response("done") end },
    { host_tool("read", {}) }, { "read" }, { "read" }, parent_hook, default_limits(2, 2, 2, 2)
  )
  local scoped_child = root:child({ "read" }, inspecting)
  local custom = models.action({
    kind = "tool.invoke", session_id = "s", tool_name = "read",
    arguments = { nested = { value = "original" }, number = 9007199254740993 },
  })
  local decision = scoped_child:authorize(custom)
  check(decision.allowed == true, "policy mutation leaked into sibling policy")
  check(custom.arguments.nested.value == "original", "caller action arguments mutated")
end

local function frozen_and_empty_scope_and_cancellation()
  local counter = {}
  local effect = host_tool("read", counter)
  local model = host_model(function(request)
    for _, message in ipairs(request.messages or {}) do
      if message.role == models.TOOL then return text_response("done") end
    end
    return tool_response("read")
  end)
  local root = node_module.new_root(
    model, { effect }, { "read" }, { "read" }, allow_policy(), default_limits(4, 8, 4, 2)
  )
  local manager = manager_module.new(root, { workers = 2, capacity = 8 })
  expect_reason("scope-denied", function() manager:launch(manager:root(), "write", { "write" }) end)
  local names = { "read" }
  local handle = manager:launch(manager:root(), "read", names)
  names[1] = "write"
  check(handle.node.scope.write == nil and handle.node.scope.read ~= nil, "scope not frozen")
  local task = manager:wait(handle)
  check(task.status == manager_module.STATUS_COMPLETED and #counter == 1, "frozen scope run failed")
  manager:close()

  local done_model = host_model(function() return text_response("done") end)
  local empty_root = node_module.new_root(
    done_model, { effect }, { "read" }, { "read" }, allow_policy(), default_limits(2, 2, 2, 2)
  )
  local empty_child = empty_root:child({})
  check(empty_child:run(models.session({ id = "empty" }), "read").output == "done",
    "empty scope model run")
  check(empty_root:usage()[3] == 0, "empty scope tool budget used")
  local before_calls = #counter
  local eager_model = host_model(function()
    return tool_response("read")
  end)
  local locked_root = node_module.new_root(
    eager_model, { effect }, { "read" }, { "read" }, allow_policy(), default_limits(2, 2, 2, 2)
  )
  local empty_locked = locked_root:child({})
  local ok_empty = pcall(function()
    empty_locked:run(models.session({ id = "empty2" }), "read")
  end)
  check(not ok_empty and #counter == before_calls, "empty scope executed tool call")

  local entered = {}
  local runner = {
    run = function(_self, request)
      entered[#entered + 1] = request.parent_session_id
      return { output = "ok" }
    end,
  }
  local cancel_root = node_module.new_root(
    host_model(function() return text_response("done") end),
    { effect }, { "read" }, { "read" }, allow_policy(), default_limits(1, 1, 1, 1)
  )
  local cancel_manager = manager_module.new(cancel_root, {
    workers = 1, capacity = 4, runner = runner,
  })
  local queued = cancel_manager:launch(cancel_manager:root(), "run", {})
  cancel_manager:cancel(queued)
  local cancelled = cancel_manager:wait(queued)
  check(cancelled.status == manager_module.STATUS_CANCELED, "queued task status not canceled")
  expect_reason("budget-denied", function()
    cancel_manager:launch(cancel_manager:root(), "again", {})
  end)
  cancel_manager:close()
  check(#entered == 0, "queued cancel entered runner")
  check(js.deep_equal(cancel_root:usage(), { 1, 0, 0 }), "queued cancel usage changed")
end

local function inflight_cancellation_and_no_refund()
  local manager_holder = {}
  local child_handle
  local cancel_once = true
  local source = host_model(function(_request, _self)
    if cancel_once then
      cancel_once = false
      manager_holder[1]:cancel(child_handle)
    end
    return text_response("done")
  end)
  local root = node_module.new_root(
    source, {}, {}, {}, allow_policy(), default_limits(3, 3, 1, 2)
  )
  local manager = manager_module.new(root, { workers = 2, capacity = 8 })
  manager_holder[1] = manager
  child_handle = manager:launch(manager:root(), "hold", {})
  local other = manager:launch(manager:root(), "again", {})
  local r1 = manager:wait(child_handle)
  check(r1.status == manager_module.STATUS_CANCELED, "inflight cancellation not observed")
  local r2 = manager:wait(other)
  check(r2.status == manager_module.STATUS_COMPLETED, "sibling task should complete")
  check(js.deep_equal(root:usage(), { 2, 2, 0 }), "inflight usage")
  manager:close()

  local bad_model = host_model(function() error("model unavailable") end)
  local bad_root = node_module.new_root(
    bad_model, {}, {}, {}, allow_policy(), default_limits(4, 1, 1, 1)
  )
  local bad_manager = manager_module.new(bad_root, { workers = 1, capacity = 4 })
  local failed = bad_manager:wait(bad_manager:launch(bad_manager:root(), "fail", {}))
  check(failed.status == manager_module.STATUS_FAILED, "bad model task not failed")
  check(js.deep_equal(bad_root:usage(), { 1, 1, 0 }), "failed model refunded")
  bad_manager:close()

  local counter = {}
  local model2 = host_model(function(request)
    for _, message in ipairs(request.messages or {}) do
      if message.role == models.TOOL then return text_response("done") end
    end
    return tool_response("read")
  end)
  local root2 = node_module.new_root(
    model2, { host_tool("read", counter, true) }, { "read" }, { "read" }, allow_policy(),
    default_limits(4, 4, 1, 1)
  )
  local manager2 = manager_module.new(root2, { workers = 1, capacity = 4 })
  local failed_tool = manager2:wait(manager2:launch(manager2:root(), "fail", { "read" }))
  check(failed_tool.status == manager_module.STATUS_FAILED, "bad tool task not failed")
  check(#counter == 1 and root2:usage()[3] == 1, "failed tool refunded or missing effect")
  manager2:close()
end

local function queue_capacity_and_close()
  local root = node_module.new_root(
    host_model(function() return text_response("done") end),
    {}, {}, {}, allow_policy(), default_limits(3, 3, 3, 1)
  )
  local manager = manager_module.new(root, { workers = 1, capacity = 2 })
  manager:launch(manager:root(), "first", {})
  manager:launch(manager:root(), "second", {})
  expect_reason("queue-full", function()
    manager:launch(manager:root(), "third", {})
  end)
  check(js.deep_equal(root:usage(), { 2, 0, 0 }), "queue rejection charged admission")
  check(manager:close() == true, "manager close returns true")
end

local function queued_cancel_releases_capacity_without_refund()
  local entered = {}
  local runner = {
    run = function(_self, request)
      entered[#entered + 1] = request.prompt
      return { output = "ran:" .. tostring(request.prompt) }
    end,
  }
  local root = node_module.new_root(
    host_model(function() return text_response("done") end),
    {}, {}, {}, allow_policy(), default_limits(2, 2, 0, 1)
  )
  local manager = manager_module.new(root, {
    workers = 1, capacity = 1, runner = runner,
  })
  local first = manager:launch(manager:root(), "first", {})
  expect_reason("queue-full", function()
    manager:launch(manager:root(), "second", {})
  end)
  check(js.deep_equal(root:usage(), { 1, 0, 0 }),
    "queue-full does not charge admission")
  manager:cancel(first)
  local canceled = manager:wait(first)
  check(canceled.status == manager_module.STATUS_CANCELED
    and canceled.output == "" and canceled.error == "", "queued cancel snapshot")
  local third = manager:launch(manager:root(), "third", {})
  local completed = manager:wait(third)
  check(completed.status == manager_module.STATUS_COMPLETED
    and completed.output == "ran:third", "queue capacity reused after cancel")
  check(#entered == 1 and entered[1] == "third",
    "canceled queued task never entered runner")
  expect_reason("budget-denied", function()
    manager:launch(manager:root(), "fourth", {})
  end)
  check(js.deep_equal(root:usage(), { 2, 0, 0 }),
    "queued cancel keeps childRuns debit")
  manager:close()
end

local function cancel_child_tree_releases_queued_capacity()
  local entered = {}
  local runner = {
    run = function(_self, request)
      entered[#entered + 1] = request.prompt
      return { output = "ran" }
    end,
  }
  local root = node_module.new_root(
    host_model(function() return text_response("done") end),
    {}, {}, {}, allow_policy(), default_limits(3, 3, 0, 2)
  )
  local manager = manager_module.new(root, {
    workers = 1, capacity = 2, runner = runner,
  })
  local parent = manager:launch(manager:root(), "parent", {})
  local child = manager:launch(parent, "child", {})
  expect_reason("queue-full", function()
    manager:launch(manager:root(), "blocked", {})
  end)
  manager:cancel(parent)
  local parent_task = manager:wait(parent)
  local child_task = manager:wait(child)
  check(parent_task.status == manager_module.STATUS_CANCELED
    and child_task.status == manager_module.STATUS_CANCELED,
    "child tree cancel propagates")
  local fresh = manager:launch(manager:root(), "fresh", {})
  local fresh_task = manager:wait(fresh)
  check(fresh_task.status == manager_module.STATUS_COMPLETED,
    "tree cancel releases queue slots")
  check(#entered == 1 and entered[1] == "fresh",
    "canceled tree never entered runner")
  check(js.deep_equal(root:usage(), { 3, 0, 0 }),
    "tree cancel does not refund childRuns")
  manager:close()
end

local function running_cancel_lifecycle_and_terminal_preservation()
  local manager_ref = {}
  local hold_handle
  local observed_status = nil
  local close_inside = nil
  local runner = {
    run = function(_self, request)
      if request.prompt == "hold" then
        manager_ref[1]:cancel(hold_handle)
        observed_status = manager_ref[1].tasks[hold_handle.id].task.status
        return { output = "late output", error = "late error" }
      elseif request.prompt == "fail" then
        error("late failure")
      elseif request.prompt == "close" then
        close_inside = manager_ref[1]:close(50)
        return { output = "ignored after close" }
      end
      return { output = "completed:" .. tostring(request.prompt) }
    end,
  }
  local root = node_module.new_root(
    host_model(function() return text_response("done") end),
    {}, {}, {}, allow_policy(), default_limits(8, 8, 0, 1)
  )
  local manager = manager_module.new(root, {
    workers = 1, capacity = 4, runner = runner,
  })
  manager_ref[1] = manager
  hold_handle = manager:launch(manager:root(), "hold", {})
  local canceled = manager:wait(hold_handle)
  check(observed_status == manager_module.STATUS_RUNNING,
    "running cancel stays running until runner exits")
  check(canceled.status == manager_module.STATUS_CANCELED
    and canceled.output == "" and canceled.error == "",
    "late output and error suppressed")
  local completed_handle = manager:launch(manager:root(), "ok", {})
  local completed_snapshot = manager:wait(completed_handle)
  check(completed_snapshot.status == manager_module.STATUS_COMPLETED
    and completed_snapshot.output == "completed:ok", "baseline completed task")
  manager:cancel(completed_handle)
  local after_completed_cancel = manager:wait(completed_handle)
  check(after_completed_cancel.status == manager_module.STATUS_COMPLETED
    and after_completed_cancel.output == completed_snapshot.output
    and after_completed_cancel.error == completed_snapshot.error,
    "cancel does not overwrite completed snapshot")
  local failed_handle = manager:launch(manager:root(), "fail", {})
  local failed_snapshot = manager:wait(failed_handle)
  check(failed_snapshot.status == manager_module.STATUS_FAILED,
    "baseline failed task")
  manager:cancel(failed_handle)
  local after_failed_cancel = manager:wait(failed_handle)
  check(after_failed_cancel.status == manager_module.STATUS_FAILED
    and after_failed_cancel.output == failed_snapshot.output
    and after_failed_cancel.error == failed_snapshot.error,
    "cancel does not overwrite failed snapshot")
  local close_handle = manager:launch(manager:root(), "close", {})
  local closed_task = manager:wait(close_handle)
  check(close_inside == false, "close reports active runner truthfully")
  check(closed_task.status == manager_module.STATUS_CANCELED
    and closed_task.output == "" and closed_task.error == "",
    "close suppresses late output and error")
  check(manager:close(50) == true, "close returns true after runner exits")
end

traces_17()
strict_limits_and_launch_input()
named_reservations_and_cancel_semantics()
admission_depth_and_forged_handles()
real_agent_shared_model_budget()
policy_inheritance_and_argument_isolation()
frozen_and_empty_scope_and_cancellation()
inflight_cancellation_and_no_refund()
queue_capacity_and_close()
queued_cancel_releases_capacity_without_refund()
cancel_child_tree_releases_queued_capacity()
running_cancel_lifecycle_and_terminal_preservation()
print("lua contract04 delegation tests passed")
