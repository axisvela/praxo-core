local agent = require("praxo.agent")
local models = require("praxo.models")

local function check(condition, message)
  if not condition then error(message) end
end

check(agent.current_correlation() == nil, "lua correlation starts nil")

local parent_model_seen = {}
local policy_seen = {}
local middleware_seen = {}
local tool_seen = {}
local step = 0
local model = {
  generate = function(_request)
    parent_model_seen[#parent_model_seen + 1] = agent.current_correlation()
    step = step + 1
    if step == 1 then
      return models.response({ message = models.message_assistant("", {
        models.tool_call({ id = "c1", name = "echo", arguments = { text = "hi" } }),
      }) })
    end
    return models.response({ message = models.message_assistant("done") })
  end,
}
local registry = agent.tool_registry()
agent.register_tool(registry, agent.func_tool("echo", "Echo", function(arguments)
  tool_seen[#tool_seen + 1] = agent.current_correlation()
  return arguments
end))
local options = agent.agent_options(model)
options.tools = registry
options.allowed_tools = { "echo" }
options.policy = function(_action)
  policy_seen[#policy_seen + 1] = agent.current_correlation()
  return models.decision({ allowed = true })
end
options.middleware = {
  { before_run = function(_state)
      middleware_seen[#middleware_seen + 1] = agent.current_correlation()
    end },
}
local result = agent.run_agent(options, models.session({ id = "parent-session" }), "go")
check(agent.current_correlation() == nil, "lua correlation cleared after run")
local parent = parent_model_seen[1]
check(parent ~= nil and parent.run_id == result.run_id, "lua correlation run id")
check(parent.root_run_id == result.run_id, "lua correlation root run id")
check(parent.parent_run_id == "", "lua correlation root parent")
check(parent.session_id == "parent-session", "lua correlation session id")
check(#parent_model_seen == 2 and parent_model_seen[1] == parent and parent_model_seen[2] == parent,
  "lua model correlation")
check(#policy_seen > 0, "lua policy correlation present")
for _, value in ipairs(policy_seen) do
  check(value == parent, "lua policy correlation")
end
check(#middleware_seen == 1 and middleware_seen[1] == parent, "lua middleware correlation")
check(#tool_seen == 1 and tool_seen[1] == parent, "lua tool correlation")

local child_seen = {}
local child_model = {
  generate = function(_request)
    child_seen[#child_seen + 1] = agent.current_correlation()
    return models.response({ message = models.message_assistant("child-done") })
  end,
}
local child_options = agent.agent_options(child_model)
child_options.policy = function(_action) return models.decision({ allowed = true }) end
local before_child = nil
local after_child = nil
local child_result = nil
local nested_model = {
  generate = function(_request)
    before_child = agent.current_correlation()
    child_result = agent.run_agent(child_options, models.session({ id = "child-session" }), "child")
    after_child = agent.current_correlation()
    return models.response({ message = models.message_assistant("nested-done") })
  end,
}
local nested_options = agent.agent_options(nested_model)
nested_options.policy = function(_action) return models.decision({ allowed = true }) end
local nested_result = agent.run_agent(nested_options, models.session({ id = "outer-session" }), "go")
check(agent.current_correlation() == nil, "lua correlation cleared after nested run")
check(before_child ~= nil and before_child.run_id == nested_result.run_id, "lua nested parent run id")
check(after_child == before_child, "lua nested restores parent correlation")
local child = child_seen[1]
check(child ~= nil and child.run_id == child_result.run_id, "lua child run id")
check(child.run_id ~= before_child.run_id, "lua child distinct run id")
check(child.root_run_id == before_child.run_id, "lua child root run id")
check(child.parent_run_id == before_child.run_id, "lua child parent run id")
check(child.session_id == "child-session", "lua child session id")

local ok_error, error_value = pcall(agent.run_agent, (function()
  local failing = agent.agent_options({
    generate = function(_request) error("boom", 0) end,
  })
  failing.policy = function(_action) return models.decision({ allowed = true }) end
  return failing
end)(), models.session({ id = "error-session" }), "go")
check(not ok_error and error_value ~= nil, "lua failing model raised")
check(agent.current_correlation() == nil, "lua correlation cleared after error")

local observed = {}
local after_observed = {}
local coroutines = {}
for index, session_id in ipairs({ "session-a", "session-b" }) do
  coroutines[index] = coroutine.create(function()
    local concurrent_model = {
      generate = function(_request)
        observed[index] = agent.current_correlation()
        coroutine.yield(index)
        after_observed[index] = agent.current_correlation()
        return models.response({ message = models.message_assistant("done") })
      end,
    }
    local concurrent_options = agent.agent_options(concurrent_model)
    concurrent_options.policy = function(_action)
      return models.decision({ allowed = true })
    end
    local concurrent_result = agent.run_agent(
      concurrent_options, models.session({ id = session_id }), "go")
    check(agent.current_correlation() == nil, "lua concurrent correlation cleared")
    return concurrent_result
  end)
end
local started_a, yielded_a = coroutine.resume(coroutines[1])
local started_b, yielded_b = coroutine.resume(coroutines[2])
check(started_a and yielded_a == 1, "lua concurrent first started")
check(started_b and yielded_b == 2, "lua concurrent second started")
local finished_a, result_a = coroutine.resume(coroutines[1])
local finished_b, result_b = coroutine.resume(coroutines[2])
check(finished_a and finished_b, "lua concurrent runs finished")
check(observed[1] ~= nil and observed[2] ~= nil, "lua concurrent correlations observed")
check(after_observed[1] == observed[1], "lua concurrent first restored after yield")
check(after_observed[2] == observed[2], "lua concurrent second restored after yield")
check(observed[1].run_id ~= observed[2].run_id, "lua concurrent distinct run ids")
check(observed[1].run_id == result_a.run_id, "lua concurrent first run id")
check(observed[2].run_id == result_b.run_id, "lua concurrent second run id")
check(observed[1].session_id == "session-a", "lua concurrent first session")
check(observed[2].session_id == "session-b", "lua concurrent second session")
check(agent.current_correlation() == nil, "lua concurrent main correlation unchanged")
