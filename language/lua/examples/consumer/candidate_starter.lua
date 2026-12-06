local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local models = require("praxo.models")

local M = {}

local function fixture_model(target)
  return {
    generate = function(request)
      local last = request.messages[#request.messages]
      if last.role == models.TOOL then
        return models.response({ message = models.message_assistant("recorded") })
      end
      return models.response({
        message = models.message_assistant("", {
          models.tool_call({
            id = "record-1", name = "record", arguments = { target = target },
          }),
        }),
      })
    end,
  }
end

function M.run_scenario(target)
  local calls = 0
  local registry = agent.tool_registry()
  agent.register_tool(registry, agent.func_tool("record", "Record a target.", function(_arguments)
    calls = calls + 1
    return "recorded"
  end))

  local options = candidate.options(fixture_model(target))
  options.tools = registry
  options.allowed_tools = { "record" }
  options.policy = function(action)
    if action.kind == "model.generate" then
      return models.decision({ allowed = true })
    elseif action.kind == "tool.invoke" then
      return models.decision({
        allowed = action.tool_name == "record" and action.arguments.target == "public",
      })
    end
    return models.decision({ allowed = false })
  end

  local ok, result = pcall(candidate.run, options,
    models.session({ id = "candidate-consumer-" .. target }), "Record the target.")
  if not ok then
    return "", calls, errors.code(result)
  end
  return result.output, calls, nil
end

function M.run()
  local output, calls, code = M.run_scenario("public")
  assert(code == nil and output == "recorded" and calls == 1, "allow verification failed")
  print("allow: recorded; effects=1")

  local _, deny_calls, deny_code = M.run_scenario("private")
  assert(deny_code == "AGENT_POLICY_DENIED" and deny_calls == 0, "deny verification failed")
  print("deny: policy rejected; effects=0")
end

return M
