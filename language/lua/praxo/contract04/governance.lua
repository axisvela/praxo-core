local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local js = require("praxo.contract04.json_strict")
local models = require("praxo.models")

local M = {}

M.SUPPORTED_SEAMS = {}
M.SEAM_REASON = {
  ["on-tool-call"] = "lua has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
}

local function list_contains(list, value)
  for _, item in ipairs(list or {}) do
    if item == value then return true end
  end
  return false
end

local function deep_update(target, patch)
  for key, value in pairs(patch or {}) do
    if type(value) == "table" and not js.is_array(value)
        and type(target[key]) == "table" and not js.is_array(target[key]) then
      deep_update(target[key], value)
    else
      target[key] = js.deep_copy(value)
    end
  end
end

local function nested_value(arguments, path)
  local current = arguments
  local found = true
  for part in tostring(path):gmatch("[^%.]+") do
    if type(current) ~= "table" or current[part] == nil then
      found = false
      break
    end
    current = current[part]
  end
  if not found then return nil, false end
  return current, true
end

local function script_model(steps)
  local copied = js.deep_copy(steps or {})
  local index = 0
  return {
    generate = function(_request)
      index = index + 1
      local step = copied[index]
      if step == nil then error({ message = "governance candidate: script exhausted" }) end
      local calls = {}
      for _, call in ipairs(step.toolCalls or {}) do
        calls[#calls + 1] = models.tool_call({
          id = call.id or "",
          name = call.name or "",
          arguments = js.deep_copy(call.arguments or {}),
        })
      end
      return models.response({
        message = models.message_assistant(step.content or "", calls),
      })
    end,
  }
end

local function candidate_policy(spec, error_tool)
  spec = spec or {}
  local policy = {
    tool_names = {},
    allow_argument = spec.allowArgument,
    allow_nested_path = spec.allowNestedPath,
    allow_values = spec.allowValues or {},
    deny_tools = spec.denyTools or {},
    error_tool = error_tool,
  }
  function policy:call(action)
    if action.kind == "model.generate" then
      return models.decision({ allowed = true })
    end
    if action.kind ~= "tool.invoke" then
      return models.decision({ allowed = false, reason = "unsupported action" })
    end
    self.tool_names[#self.tool_names + 1] = action.tool_name
    if self.error_tool ~= nil and action.tool_name == self.error_tool then
      errors.raise("POLICY_ERROR", "policy backend unavailable")
    end
    if list_contains(self.deny_tools, action.tool_name) then
      return models.decision({ allowed = false, reason = "candidate deny" })
    end
    local args = action.arguments or {}
    if self.allow_nested_path ~= nil then
      local value, found = nested_value(args, self.allow_nested_path)
      local allowed = found and list_contains(self.allow_values, value)
      return models.decision({ allowed = allowed, reason = "candidate nested value denied" })
    end
    if self.allow_argument ~= nil then
      local value = args[self.allow_argument]
      local allowed = value ~= nil and list_contains(self.allow_values, value)
      return models.decision({ allowed = allowed, reason = "candidate value denied" })
    end
    return models.decision({ allowed = true })
  end
  policy.authorize = function(self, action) return self:call(action) end
  return policy
end

local function build_middleware(patch, deep_patch, rename)
  return {
    before_tool = function(call)
      if patch ~= nil then
        for key, value in pairs(patch) do call.arguments[key] = js.deep_copy(value) end
      end
      if deep_patch ~= nil then deep_update(call.arguments, deep_patch) end
      if rename ~= nil then call.name = rename end
      return call
    end,
  }
end

local function decision_handler(vector)
  return function(_interrupt)
    local action = vector.interrupt
    if action == "approve" then
      return models.interrupt_decision({ action = models.INTERRUPT_APPROVE })
    elseif action == "edit" then
      return models.interrupt_decision({
        action = models.INTERRUPT_EDIT,
        arguments = js.deep_copy(vector.interruptArguments or {}),
      })
    elseif action == "reject" then
      return models.interrupt_decision({
        action = models.INTERRUPT_REJECT, reason = "candidate reject",
      })
    elseif action == "respond" then
      return models.interrupt_decision({
        action = models.INTERRUPT_RESPOND, response = "human answer",
      })
    end
    error({ message = "unknown interrupt " .. tostring(action) })
  end
end

local function run_vector(vector)
  local result = {
    vector_id = vector.id,
    error = nil,
    output = nil,
    invocations = {},
    events = {},
    policy_tool_names = {},
  }
  local registry = agent.tool_registry()
  for _, name in ipairs(vector.tools or {}) do
    agent.register_tool(registry, agent.func_tool(name, name, function(args)
      result.invocations[#result.invocations + 1] = { name, js.deep_copy(args) }
      return js.deep_copy(args)
    end))
  end
  local sink = {
    emit = function(event)
      result.events[#result.events + 1] = event.type
    end,
  }
  local policy = candidate_policy(vector.policy or {}, vector.policyErrorOnTool)
  result.policy_tool_names = policy.tool_names
  local options = candidate.options(script_model(vector.script or {}))
  options.tools = registry
  options.events = sink
  options.policy = function(action) return policy:call(action) end
  options.max_steps = tonumber(vector.maxSteps) or 8
  local tool_names = {}
  for index, name in ipairs(vector.tools or {}) do tool_names[index] = name end
  options.allowed_tools = tool_names
  if vector.beforeToolPatch ~= nil or vector.beforeToolDeepPatch ~= nil
      or vector.beforeToolRename ~= nil then
    options.middleware = {
      build_middleware(vector.beforeToolPatch, vector.beforeToolDeepPatch, vector.beforeToolRename),
    }
  end
  if vector.interrupt ~= nil then
    local tool_name = vector.interruptTool or (vector.tools and vector.tools[1])
    options.interrupt_on = { tool_name }
    local approval_patch = vector.approvalCallbackPatch
    local base_decision = decision_handler(vector)
    options.on_interrupt_decision = function(interrupt)
      if approval_patch ~= nil then
        for key, value in pairs(approval_patch) do
          interrupt.call.arguments[key] = js.deep_copy(value)
        end
      end
      return base_decision(interrupt)
    end
  end
  local ok, run_result = pcall(candidate.run, options, models.session({ id = "s1" }), "go")
  if ok then
    result.output = run_result.output
  else
    result.error = run_result
  end
  return result
end

local function error_message(error_value)
  local parts = {}
  local current = error_value
  local seen = {}
  while type(current) == "table" and not seen[current] do
    seen[current] = true
    local message = current.message
    if type(message) == "string" and message ~= "" and message ~= current.code then
      parts[#parts + 1] = message
    end
    current = current.cause
  end
  if #parts > 0 then return table.concat(parts, " | ") end
  if type(error_value) == "table" and error_value.message ~= nil then
    return tostring(error_value.message)
  end
  return tostring(error_value)
end

local function outcome_problem(outcome, result)
  local err = result.error
  if outcome.error == true then
    if err == nil then return "expected an error" end
    local contains = outcome.errorContains
    if contains ~= nil and not error_message(err):find(tostring(contains), 1, true) then
      return "error " .. error_message(err) .. " lacks " .. tostring(contains)
    end
    local code = outcome.errorCode
    if code ~= nil and errors.code(err) ~= code then
      return "error code " .. tostring(errors.code(err)) .. " ~= " .. tostring(code)
    end
  elseif err ~= nil then
    return "unexpected error " .. error_message(err)
  end
  if outcome.output ~= nil and result.output ~= outcome.output then
    return "output mismatch"
  end
  local expected_invocations = 0
  if outcome.toolInvocations ~= nil then expected_invocations = outcome.toolInvocations end
  if #result.invocations ~= expected_invocations then
    return "invocations " .. tostring(#result.invocations) .. " ~= " .. tostring(expected_invocations)
  end
  if outcome.invokedArguments ~= nil then
    for index, expected in ipairs(outcome.invokedArguments) do
      local actual = result.invocations[index]
      if actual == nil or not js.deep_equal(actual[2], expected) then
        return "invoked arguments mismatch"
      end
    end
  end
  if outcome.events ~= nil and not js.deep_equal(result.events, outcome.events) then
    return "events mismatch"
  end
  if outcome.invokedToolNames ~= nil then
    for index, expected in ipairs(outcome.invokedToolNames) do
      local actual = result.invocations[index]
      if actual == nil or actual[1] ~= expected then
        return "invoked tool names mismatch"
      end
    end
  end
  if outcome.lastAuthorizedToolName ~= nil then
    local names = result.policy_tool_names
    if names[#names] ~= outcome.lastAuthorizedToolName then
      return "last authorized tool mismatch"
    end
  end
  return nil
end

local function vector_problems(vector, result)
  local expect = vector.expect or {}
  local accepted = expect.acceptedOutcomes
  if accepted ~= nil and #accepted > 0 then
    local problems = {}
    for _, outcome in ipairs(accepted) do
      local problem = outcome_problem(outcome, result)
      if problem == nil then return {} end
      problems[#problems + 1] = tostring(outcome.name) .. ": " .. problem
    end
    return { "no accepted outcome matched: " .. table.concat(problems, "; ") }
  end
  local problems = {}
  local problem = outcome_problem(expect, result)
  if problem ~= nil then problems[#problems + 1] = problem end
  return problems
end

function M.common_vectors(fixture)
  local out = {}
  for _, vector in ipairs(fixture.vectors or {}) do
    if vector.scope == "common" then out[#out + 1] = vector end
  end
  return out
end

function M.run_vector(vector)
  return run_vector(vector)
end

function M.vector_problems(vector, result)
  return vector_problems(vector, result)
end

function M.evaluate_fixture(fixture)
  local passed, skipped, failures = {}, {}, {}
  for _, vector in ipairs(fixture.vectors or {}) do
    local seam = vector.requiresSeam
    if seam ~= nil and not list_contains(M.SUPPORTED_SEAMS, seam) then
      if M.SEAM_REASON[seam] == nil then
        error({ message = "missing seam reason for " .. tostring(seam) })
      end
      skipped[#skipped + 1] = vector.id
    elseif vector.scope == "common" then
      if seam ~= nil then
        error({ message = "common vector declares unsupported seam" })
      end
      local result = run_vector(vector)
      local problems = vector_problems(vector, result)
      if #problems == 0 then
        passed[#passed + 1] = vector.id
      else
        failures[#failures + 1] = { id = vector.id, problems = problems }
      end
    end
  end
  return { passed = passed, skipped = skipped, failures = failures }
end

function M.run_common_vectors(fixture)
  local common = M.common_vectors(fixture)
  if #common ~= 11 then
    error({ message = "expected 11 common vectors, got " .. tostring(#common) })
  end
  local report = M.evaluate_fixture(fixture)
  if #report.failures ~= 0 then
    error({ message = "governance vectors failed: " .. tostring(report.failures[1].id) })
  end
  return report
end

return M
