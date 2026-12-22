local agent = require("praxo.agent")
local runner = require("praxo.candidate.runner")
local Boundary = require("praxo.candidate.errors")
local outcome = require("praxo.candidate.outcome")
local execution = require("praxo.execution")

local M = {}

M.VERSION = "0.20.0"
M.TARGET_SPEC_VERSION = "0.3.0"
M.RELEASED_SPEC_VERSION = "0.3.0"
M.EFFECT_CERTAINTY = outcome.EFFECT_CERTAINTY
M.EXECUTION_STATES = outcome.EXECUTION_STATES

function M.options(model)
  local options = agent.agent_options(model)
  options.allowed_tools = nil
  options.allow_no_policy = false
  options.allow_all_tools = false
  options._candidate = true
  return options
end

function M.all_registered_tools(options)
  local names = {}
  local bound = {}
  local specs = {}
  if options.tools and type(options.tools.tools) == "table" then
    for name, tool in pairs(options.tools.tools) do
      names[#names + 1] = name
      bound[name] = tool
    end
    table.sort(names)
    for _, spec in ipairs(agent.tool_specs(options.tools)) do
      specs[spec.name] = spec
    end
  end
  options.allowed_tools = names
  options._praxo_assembly_tools = { tools = bound, specs = specs }
  return options
end

function M.run(options, session, prompt)
  return runner.run(options, session, prompt)
end

function M.classify(value, operation)
  return Boundary.classify(value, operation)
end

function M.project(value, operation)
  return Boundary.project(value, operation)
end

function M.effects(args)
  return outcome.effects(args)
end

function M.outcome(args)
  return outcome.outcome(args)
end

function M.metric_labels(args)
  return outcome.metric_labels(args)
end

function M.memory_outcome_ledger()
  return execution.memory_outcome_ledger()
end

function M.validate_outcome(record)
  return execution.validate_outcome(record)
end

function M.record_outcome(ledger, record)
  return execution.record_outcome(ledger, record)
end

function M.current_deadline()
  return execution.current_deadline()
end

function M.remaining_time()
  return execution.remaining_time()
end

function M.deadline_expired()
  return execution.deadline_expired()
end

function M.deadline_owned()
  return execution.deadline_owned()
end

return M
