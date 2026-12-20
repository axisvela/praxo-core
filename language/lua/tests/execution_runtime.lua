local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local execution = require("praxo.execution")
local models = require("praxo.models")

local function check(condition, message)
  if not condition then error(message) end
end

local function run(name, fn)
  local ok, failure = pcall(fn)
  if not ok then error(name .. ": " .. tostring(failure), 0) end
  print("lua execution runtime test: " .. name)
end

local function options(model)
  local value = candidate.options(model)
  value.policy = function(_action) return models.decision({ allowed = true }) end
  value.allowed_tools = {}
  return value
end

local function busy_wait(seconds)
  local target = os.clock() + seconds
  while os.clock() < target do end
end

local function deadline_propagates_and_records_success()
  local seen_remaining, seen_owned = nil, nil
  local ledger = execution.memory_outcome_ledger()
  local configured = options({
    generate = function(_request)
      seen_remaining = execution.remaining_time()
      seen_owned = execution.deadline_owned()
      return models.response({ message = models.message_assistant("done") })
    end,
  })
  configured.deadline = 1.0
  configured.outcome_ledger = ledger
  local result = candidate.run(configured, models.session({ id = "s1" }), "go")
  check(result.output == "done", "deadline success output")
  check(seen_remaining ~= nil and seen_remaining > 0, "deadline remaining propagated")
  check(seen_owned == true, "deadline owned propagated")
  check(execution.current_deadline() == nil and not execution.deadline_owned()
    and not execution.deadline_expired() and execution.remaining_time() == nil,
    "deadline context cleared")
  local records = ledger.all_records()
  check(#records == 1, "success ledger count")
  check(records[1].run_id == result.run_id and records[1].session_id == "s1",
    "success ledger correlation")
  check(records[1].state == "succeeded" and records[1].reason == "OK"
    and records[1].effect_certainty == "unknown"
    and records[1].retry_authorized == false, "success ledger record")
end

local function expired_deadline_maps_and_records_failure()
  local ledger = execution.memory_outcome_ledger()
  local configured = options({
    generate = function(_request)
      busy_wait(0.05)
      return models.response({ message = models.message_assistant("late") })
    end,
  })
  configured.deadline = 0.01
  configured.outcome_ledger = ledger
  local ok, failure = pcall(candidate.run, configured, models.session({ id = "s1" }), "go")
  check(not ok, "deadline failure expected")
  check(errors.code(failure) == "AGENT_DEADLINE_EXCEEDED", "deadline code")
  check(failure.category == "lifecycle" and failure.operation == "run.execute",
    "deadline classification")
  check(execution.current_deadline() == nil and not execution.deadline_expired(),
    "deadline context cleared after expiry")
  local records = ledger.all_records()
  check(#records == 1 and records[1].state == "failed"
    and records[1].reason == "AGENT_DEADLINE_EXCEEDED"
    and records[1].effect_certainty == "unknown", "deadline ledger failure")

  local immediate_ledger = execution.memory_outcome_ledger()
  local immediate = options(agent.static_model("late"))
  immediate.deadline = 0
  immediate.outcome_ledger = immediate_ledger
  local immediate_ok, immediate_error = pcall(
    candidate.run, immediate, models.session({ id = "s2" }), "go")
  check(not immediate_ok and errors.code(immediate_error) == "AGENT_DEADLINE_EXCEEDED",
    "non-positive deadline rejected")
  check(#immediate_ledger.all_records() == 0, "non-positive deadline no ledger record")
end

local function cancellation_records_cancelled()
  local cancelled = false
  local ledger = execution.memory_outcome_ledger()
  local configured = options({
    generate = function(_request)
      cancelled = true
      return models.response({ message = models.message_assistant("done") })
    end,
  })
  configured.cancellation = function() return cancelled end
  configured.outcome_ledger = ledger
  local ok, failure = pcall(candidate.run, configured, models.session({ id = "s1" }), "go")
  check(not ok and errors.code(failure) == "AGENT_CANCELLED", "cancellation code")
  local records = ledger.all_records()
  check(#records == 1 and records[1].state == "cancelled"
    and records[1].reason == "AGENT_CANCELLED"
    and records[1].effect_certainty == "unknown", "cancellation ledger")
end

local function ledger_failure_preserves_primary()
  local primary = { code = "PRIMARY", message = "model failed", _praxo_error = true }
  local ledger_error = { code = "LEDGER", message = "ledger failed" }
  local ledger = {
    record_outcome = function(_record) error(ledger_error, 0) end,
  }
  local configured = agent.agent_options({
    generate = function(_request) error(primary, 0) end,
  })
  configured.outcome_ledger = ledger
  local ok, failure = pcall(agent.run_agent, configured, models.session({ id = "s1" }), "go")
  check(not ok, "ledger failure expected")
  check(failure == primary, "primary error identity preserved")
  check(errors.code(failure) == "PRIMARY", "primary code preserved")
  check(#errors.secondary_errors(failure) == 1
    and errors.secondary_errors(failure)[1] == ledger_error,
    "ledger failure retained as secondary")
end

local function after_run_failure_preserves_primary()
  local primary = { code = "PRIMARY", message = "model failed", _praxo_error = true }
  local cleanup = { message = "cleanup failed" }
  local ledger = execution.memory_outcome_ledger()
  local configured = agent.agent_options({
    generate = function(_request) error(primary, 0) end,
  })
  configured.middleware = {
    { after_run = function(_result, _failure) error(cleanup, 0) end },
    { after_run = function(_result, _failure) error(cleanup, 0) end },
  }
  configured.outcome_ledger = ledger
  local ok, failure = pcall(agent.run_agent, configured, models.session({ id = "s1" }), "go")
  check(not ok and failure == primary, "primary error preserved after cleanup")
  local secondary = errors.secondary_errors(failure)
  check(#secondary == 1 and secondary[1] == cleanup, "cleanup secondary deduplicated")
  local records = ledger.all_records()
  check(#records == 1 and records[1].state == "failed"
    and records[1].reason == "PRIMARY", "after-run failure records failed outcome")
end

local function outcome_validation_and_effect_certainty()
  local ledger = execution.memory_outcome_ledger()
  ledger.record_outcome({
    run_id = "r1",
    session_id = "s1",
    state = "succeeded",
    reason = "OK",
    effect_certainty = "unknown",
    retry_authorized = false,
  })
  ledger.record_outcome({
    run_id = "r2",
    session_id = "s1",
    state = "failed",
    reason = "AGENT_DEADLINE_EXCEEDED",
    effect_certainty = "committed",
    retry_authorized = true,
  })
  ledger.record_outcome({
    run_id = "r1",
    session_id = "s1",
    state = "cancelled",
    reason = "AGENT_CANCELLED",
    effect_certainty = "no-effect",
    retry_authorized = false,
  })
  local records = ledger.all_records()
  check(#records == 2 and records[1].run_id == "r1" and records[2].run_id == "r2",
    "ledger order and replacement")
  check(records[1].state == "cancelled" and records[1].effect_certainty == "no-effect",
    "ledger replacement value")
  check(ledger.load_outcome("r2").reason == "AGENT_DEADLINE_EXCEEDED",
    "ledger load outcome")

  local invalid = {
    { run_id = "", session_id = "s", state = "failed", reason = "X",
      effect_certainty = "unknown", retry_authorized = false },
    { run_id = "r", session_id = "s", state = "invalid", reason = "X",
      effect_certainty = "unknown", retry_authorized = false },
    { run_id = "r", session_id = "s", state = "failed", reason = "",
      effect_certainty = "unknown", retry_authorized = false },
    { run_id = "r", session_id = "s", state = "failed", reason = "X",
      effect_certainty = "guaranteed", retry_authorized = false },
    { run_id = "r", session_id = "s", state = "failed", reason = "X",
      effect_certainty = "unknown", retry_authorized = true },
  }
  for _, record in ipairs(invalid) do
    local ok = pcall(ledger.record_outcome, record)
    check(not ok, "invalid outcome rejected")
  end
  local effects = candidate.effects({ effect_verified = true, retry_safe = true })
  check(effects.effectCertainty == "committed" and effects.retryAuthorized == true,
    "explicit effect certainty")
  local unknown = candidate.effects({ retry_safe = true })
  check(unknown.effectCertainty == "unknown" and unknown.retryAuthorized == false,
    "unknown effect blocks retry")
  local duplicate = { message = "secondary" }
  local primary = { code = "PRIMARY", message = "primary" }
  errors.attach_secondary(primary, duplicate)
  errors.attach_secondary(primary, duplicate)
  errors.attach_secondary(primary, primary)
  check(#errors.secondary_errors(primary) == 1
    and errors.secondary_errors(primary)[1] == duplicate,
    "secondary attach deduplicated")
end

local function nested_deadline_propagation()
  local state = {}
  execution.with_deadline(0.5, function()
    state.remaining = execution.remaining_time()
    state.owned = execution.deadline_owned()
    state.current = execution.current_deadline()
    execution.with_deadline(1.0, function()
      state.inner_remaining = execution.remaining_time()
      state.inner_owned = execution.deadline_owned()
    end)
  end)
  check(state.remaining ~= nil and state.remaining > 0, "outer remaining")
  check(state.owned == true and state.current ~= nil, "outer owned")
  check(state.inner_remaining ~= nil and state.inner_remaining <= 0.5
    and state.inner_owned == true, "nested deadline bounds outer remaining")
  check(execution.current_deadline() == nil and not execution.deadline_owned(),
    "nested deadline context cleared")
end

run("deadline propagates and records success", deadline_propagates_and_records_success)
run("expired deadline maps and records failure", expired_deadline_maps_and_records_failure)
run("cancellation records cancelled", cancellation_records_cancelled)
run("ledger failure preserves primary", ledger_failure_preserves_primary)
run("after-run failure preserves primary", after_run_failure_preserves_primary)
run("outcome validation and effect certainty", outcome_validation_and_effect_certainty)
run("nested deadline propagation", nested_deadline_propagation)
