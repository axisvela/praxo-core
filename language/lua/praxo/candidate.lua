local agent = require("praxo.agent")
local runner = require("praxo.candidate.runner")
local Boundary = require("praxo.candidate.errors")

local M = {}

M.VERSION = "0.12.0"
M.TARGET_SPEC_VERSION = "0.3.0"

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
  if options.tools and type(options.tools.tools) == "table" then
    for name in pairs(options.tools.tools) do names[#names + 1] = name end
  end
  table.sort(names)
  options.allowed_tools = names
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

return M
