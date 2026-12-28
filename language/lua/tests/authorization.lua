package.path = table.concat({ "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", package.path }, ";")

local agent = require("praxo.agent")
local errors = require("praxo.errors")
local json = require("praxo.json")
local models = require("praxo.models")
local runtime = require("praxo.runtime")

local function run_batch_case(mode)
  local effects, authorizations, batches = 0, 0, 0
  local generated = false
  local options = agent.agent_options({ generate = function()
    if generated then return models.response({ message = models.message_assistant("done") }) end
    generated = true
    return models.response({ message = models.message_assistant("", {
      models.tool_call({ id = "c1", name = "safe", arguments = {
        nested = { value = "public" }, items = json.array({ { enabled = true } }),
      } }),
    }) })
  end })
  options.tools = agent.tool_registry()
  for _, name in ipairs({ "safe", "forbidden" }) do
    agent.register_tool(options.tools, agent.func_tool(name, "", function(arguments)
      effects = effects + 1
      assert(arguments.nested.value == "public", "event changed execution")
      return "ok"
    end))
  end
  options.allowed_tools = { "safe" }
  options.policy = function(action)
    if action.kind ~= "tool.invoke" then return { allowed = true } end
    authorizations = authorizations + 1
    local permitted = action.arguments.nested.value == "public"
      and action.arguments.items[1].enabled == true
    return { allowed = permitted }
  end
  if mode == "middleware" or mode == "equal" then
    options.middleware = { { before_tool = function(call)
      if mode == "equal" then
        call.arguments = json.parse(json.encode(call.arguments))
      else
        call.arguments.nested.value = "private"
      end
      return call
    end } }
  end
  options.interrupt_on = { "safe" }
  options.on_interrupt_decision = function(interrupt)
    if mode == "hitl" then interrupt.call.arguments.nested.value = "private" end
    if mode == "boolean" then interrupt.call.arguments.items[1].enabled = 1 end
    if mode == "rename" then interrupt.call.name = "forbidden" end
    return models.interrupt_decision({ action = models.INTERRUPT_APPROVE })
  end
  options.events = { emit = function(event)
    if mode == "event" and (event.type == "tool.call" or event.type == "tool.interrupt") then
      event.data.arguments.nested.value = "private"
    end
  end }
  options.batch_invoke = function(entries)
    batches = batches + 1
    local values = {}
    for _, entry in ipairs(entries) do values[#values + 1] = entry.tool.invoke(entry.call.arguments) end
    return values
  end
  local ok, err = pcall(agent.run_agent, options, models.session({ id = "authorization" }), "go")
  local denied = mode == "middleware" or mode == "hitl" or mode == "rename" or mode == "boolean"
  if denied then
    assert(not ok, mode .. " must fail")
    local expected = mode == "middleware" and "AGENT_POLICY_DENIED" or "AGENT_APPROVAL_DENIED"
    assert(errors.code(err) == expected,
      mode .. ": " .. tostring(err))
    assert(effects == 0 and batches == 0, mode .. " must have zero effects")
    assert(authorizations == (mode == "middleware" and 2 or 1), mode .. " authorization count")
  else
    assert(ok, tostring(err))
    assert(effects == 1 and batches == 1 and authorizations == 1, mode .. " unchanged authorization count")
  end
end

for _, mode in ipairs({ "unchanged", "equal", "middleware", "hitl", "rename", "event", "boolean" }) do
  run_batch_case(mode)
end

local function run_event_sequential()
  local effects, authorizations = 0, 0
  local generated = false
  local options = agent.agent_options({ generate = function()
    if generated then return models.response({ message = models.message_assistant("done") }) end
    generated = true
    return models.response({ message = models.message_assistant("", {
      models.tool_call({ id = "c1", name = "safe", arguments = { nested = { value = "public" } } }),
    }) })
  end })
  options.tools = agent.tool_registry()
  agent.register_tool(options.tools, agent.func_tool("safe", "", function(arguments)
    effects = effects + 1
    assert(arguments.nested.value == "public", "event changed execution")
    return "ok"
  end))
  options.allowed_tools = { "safe" }
  options.policy = function(action)
    if action.kind ~= "tool.invoke" then return { allowed = true } end
    authorizations = authorizations + 1
    return { allowed = action.arguments.nested.value == "public" }
  end
  options.events = { emit = function(event)
    if event.type == "tool.call" or event.type == "tool.interrupt" then
      event.data.arguments.nested.value = "private"
    end
  end }
  assert(agent.run_agent(options, models.session({ id = "authorization" }), "go"))
  assert(effects == 1 and authorizations == 1, "sequential event isolation")
end
run_event_sequential()

for _, case in ipairs({
  { "allowed", "allowed/secret", true },
  { "allowed", "../allowed/secret", false },
  { "allowed", "../../allowed/secret", false },
  { "../allowed", "allowed/secret", false },
  { "allowed", "allowed/../allowed/secret", true },
}) do
  local checker = runtime.path_checker({ { root = case[1], access = "read" } })
  assert(runtime.path_allowed(checker, case[2], "read") == case[3], case[1] .. " -> " .. case[2])
end

do
  local function rejects(grants)
    local ok = pcall(runtime.path_checker, grants)
    assert(not ok, "invalid path grant must be rejected")
  end
  rejects({ { root = "", access = "read" } })
  rejects({ { root = "safe", access = "execute" } })
  local cwd = runtime.path_checker({ { root = ".", access = "read" } })
  assert(runtime.path_allowed(cwd, "inside/file", "read"))
  assert(not runtime.path_allowed(cwd, "../outside", "read"))
  assert(not runtime.path_allowed(cwd, "/outside", "read"))
  local root = runtime.path_checker({ { root = "/", access = "read" } })
  assert(runtime.path_allowed(root, "/outside", "read"))
  local drive = runtime.path_checker({ { root = "C:/safe", access = "read" } })
  assert(runtime.path_allowed(drive, "C:/safe/file", "read"))
  assert(not runtime.path_allowed(drive, "C:safe/file", "read"))
  assert(not runtime.path_allowed(drive, "C:/outside", "read"))
end

local function malformed_decisions()
  local cases = {
    { "nil", function() return nil end },
    { "raw boolean", function() return true end },
    { "string false", function() return { allowed = "false" } end },
    { "string true", function() return { allowed = "true" } end },
    { "number one", function() return { allowed = 1 } end },
    { "missing allowed", function() return { reason = "bad" } end },
    { "table allowed", function() return { allowed = {} } end },
    { "array decision", function() return {} end },
    { "non-string reason", function() return { allowed = true, reason = {} } end },
    { "model decision coercion", function() return models.decision({ allowed = "false" }) end },
  }
  for _, case in ipairs(cases) do
    local effects, generated = 0, 0
    local options = agent.agent_options({
      generate = function()
        generated = generated + 1
        return models.response({ message = models.message_assistant("done") })
      end,
    })
    options.tools = agent.tool_registry()
    agent.register_tool(options.tools, agent.func_tool("safe", "", function()
      effects = effects + 1
      return "ok"
    end))
    options.allowed_tools = { "safe" }
    options.policy = case[2]
    local ok, err = pcall(agent.run_agent, options, models.session({ id = "malformed" }), "go")
    assert(not ok and errors.code(err) == "POLICY_ERROR",
      case[1] .. " must be rejected as POLICY_ERROR: " .. tostring(err))
    assert(effects == 0 and generated == 0, case[1] .. " must have zero effects")
  end
  local denied_options = agent.agent_options({
    generate = function()
      error("model must not run after policy denial")
    end,
  })
  denied_options.tools = agent.tool_registry()
  agent.register_tool(denied_options.tools, agent.func_tool("safe", "", function()
    error("tool must not run after policy denial")
  end))
  denied_options.allowed_tools = { "safe" }
  denied_options.policy = function(_action) return models.decision({ allowed = false }) end
  local denied_ok, denied_err = pcall(
    agent.run_agent, denied_options, models.session({ id = "denied" }), "go"
  )
  assert(not denied_ok and errors.code(denied_err) == "AGENT_POLICY_DENIED",
    "valid false decision must remain AGENT_POLICY_DENIED")
end
malformed_decisions()

print("lua authorization regressions passed")
