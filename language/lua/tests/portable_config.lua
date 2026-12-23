local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local errors = require("praxo.errors")
local json = require("praxo.json")
local models = require("praxo.models")
local portable = require("tool.portable_config")

local function resolve_root()
  for _, prefix in ipairs({ "", "../../" }) do
    local path = prefix .. "spec/proposals/portable-config"
    local handle = io.open(path .. "/fixtures/manifest.json", "rb")
    if handle ~= nil then
      handle:close()
      return path
    end
  end
  return "spec/proposals/portable-config"
end

local ROOT = resolve_root()

local function check(condition, message)
  if not condition then error(message) end
end

local function read_file(path)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("*a")
  handle:close()
  return data
end

for _, manifest_name in ipairs({ "manifest.json", "mcp-manifest.json" }) do
  local manifest = json.parse(read_file(ROOT .. "/fixtures/" .. manifest_name))
  for _, case in ipairs(manifest.cases) do
    local diagnostics = portable.validate_file(ROOT .. "/" .. case.file, {
      allow_no_policy = case.hostAllowNoPolicy == true,
    })
    local keys = {}
    for _, item in ipairs(diagnostics) do
      keys[item.stage .. "/" .. item.code] = true
    end
    local detail = {}
    for _, item in ipairs(diagnostics) do
      detail[#detail + 1] = item.stage .. "/" .. item.code .. ":" .. table.concat(item.path, ".")
    end
    check((#diagnostics == 0) == (case.valid == true),
      "portable config manifest " .. case.file .. " " .. table.concat(detail, ","))
    for _, expected in ipairs(case.expect or {}) do
      local key = expected.stage .. "/" .. expected.code
      check(keys[key], "portable config manifest " .. case.file .. " missing " .. key)
    end
  end
end

local function allow_policy()
  return function(_action)
    return models.decision({ allowed = true })
  end
end

local function deny_policy()
  return function(action)
    return models.decision({ allowed = action.kind ~= "tool.invoke", reason = "denied" })
  end
end

local calls = 0
local step = 0
local model = {
  generate = function(_request)
    step = step + 1
    if step == 1 then
      return models.response({
        message = models.message_assistant("", {
          models.tool_call({ id = "c1", name = "catalog.lookup", arguments = {} }),
        }),
      })
    end
    return models.response({ message = models.message_assistant("done") })
  end,
}
local tool = agent.func_tool("catalog.lookup", "catalog.lookup", function(arguments)
  calls = calls + 1
  return arguments
end)
local bindings = {
  model = function(_adapter, _name) return model end,
  tool = function(_name, _binding) return tool end,
  policy = function(_binding) return allow_policy() end,
  supports_capability = function(id) return id == "final-tool-reauthorization" end,
  supports_extension = function(_id) return false end,
  extension = function(_id, _config) end,
}
local loaded = portable.load(read_file(ROOT .. "/example.catalog-read.json"), bindings)
local result = candidate.run(loaded.options, models.session({ id = "s" }), "go")
check(result.output == "done", "portable config tool loop output")
check(calls == 1, "portable config tool loop calls")

local denied_calls = 0
local denied_step = 0
local denied_model = {
  generate = function(_request)
    denied_step = denied_step + 1
    if denied_step == 1 then
      return models.response({
        message = models.message_assistant("", {
          models.tool_call({ id = "c1", name = "catalog.lookup", arguments = {} }),
        }),
      })
    end
    return models.response({ message = models.message_assistant("done") })
  end,
}
local denied_tool = agent.func_tool("catalog.lookup", "catalog.lookup", function(arguments)
  denied_calls = denied_calls + 1
  return arguments
end)
local denied_bindings = {
  model = function(_adapter, _name) return denied_model end,
  tool = function(_name, _binding) return denied_tool end,
  policy = function(_binding) return deny_policy() end,
  supports_capability = function(id) return id == "final-tool-reauthorization" end,
  supports_extension = function(_id) return false end,
  extension = function(_id, _config) end,
}
local denied_loaded = portable.load(read_file(ROOT .. "/example.catalog-read.json"), denied_bindings)
local ok, err = pcall(candidate.run, denied_loaded.options, models.session({ id = "s" }), "go")
check(not ok and errors.code(err) == "AGENT_POLICY_DENIED", "portable config policy denial")
check(denied_calls == 0, "portable config policy denial effects")

local extension_data = read_file(ROOT .. "/valid/with-extensions.json")
local function extension_bindings(supports)
  return {
    model = function(_adapter, _name)
      return agent.static_model("done")
    end,
    tool = function(_name, _binding)
      return agent.func_tool("catalog.lookup", "catalog.lookup", function(arguments)
        return arguments
      end)
    end,
    policy = function(_binding) return allow_policy() end,
    supports_capability = function(_id) return false end,
    supports_extension = supports,
    extension = function(_id, _config) end,
  }
end

local missing_ok, missing_error = pcall(portable.load, extension_data,
  extension_bindings(function(_id) return false end))
check(not missing_ok and type(missing_error) == "table", "portable config required extension")
local has_unsupported = false
for _, item in ipairs(missing_error.diagnostics or {}) do
  if item.code == "CONFIG_EXTENSION_UNSUPPORTED" then has_unsupported = true end
end
check(has_unsupported, "portable config required extension code")

local optional = portable.load(extension_data, extension_bindings(function(id)
  return id == "middleware.pii-redaction.v1"
end))
check(optional.report.extensions[1] == "middleware.pii-redaction.v1",
  "portable config optional extension resolved")
check(optional.report.skipped_extensions[1] == "memory.vector.v1",
  "portable config optional extension skipped")

local resolved = portable.load(extension_data, extension_bindings(function(id)
  return id == "middleware.pii-redaction.v1" or id == "memory.vector.v1"
end))
check(#resolved.report.skipped_extensions == 0, "portable config resolved extension skips none")
check(resolved.report.extensions[2] == "memory.vector.v1",
  "portable config resolved extension present")

local too_large = portable.validate(string.rep(" ", (1 << 20) + 1), {})
local has_large = false
for _, item in ipairs(too_large) do
  if item.code == "CONFIG_JSON_TOO_LARGE" then has_large = true end
end
check(has_large, "portable config input limit")
local oversized_path = os.tmpname()
local oversized_handle = assert(io.open(oversized_path, "wb"))
oversized_handle:write(string.rep(" ", (1 << 20) + 1))
oversized_handle:close()
local oversized_file = portable.validate_file(oversized_path, {})
os.remove(oversized_path)
local file_has_large = false
for _, item in ipairs(oversized_file) do
  if item.code == "CONFIG_JSON_TOO_LARGE" then file_has_large = true end
end
check(file_has_large, "portable config file limit")

local deep = '{"agent":' .. string.rep("[", 65) .. string.rep("]", 65) .. '}'
local too_deep = portable.validate(deep, {})
local has_deep = false
for _, item in ipairs(too_deep) do
  if item.code == "CONFIG_JSON_TOO_DEEP" then has_deep = true end
end
check(has_deep, "portable config depth limit")

local no_limits = '{"apiVersion":"praxo.config/v1","contractVersion":"0.3.0",'
  .. '"agent":{"model":{"adapter":"reference","model":"fixture"},'
  .. '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}'
local ceiling_ok, ceiling_error = pcall(portable.load, no_limits, bindings, {
  allow_no_policy = true,
  max_steps_ceiling = 4,
})
local ceiling_rejected = false
if not ceiling_ok and type(ceiling_error) == "table" then
  for _, item in ipairs(ceiling_error.diagnostics or {}) do
    if item.code == "CONFIG_LIMIT_EXCEEDS_CEILING" then ceiling_rejected = true end
  end
end
check(ceiling_rejected, "portable config default maxSteps ceiling")

local mcp_data = read_file(ROOT .. "/valid/with-mcp-servers.json")
local function mcp_bindings(resolver)
  local value = extension_bindings(function(_id) return false end)
  value.supports_capability = function(id) return id == "final-tool-reauthorization" end
  value.mcp_server = resolver
  return value
end
local mcp_ok, mcp_error = pcall(portable.load, mcp_data,
  mcp_bindings(function(_id, _binding) return nil end))
local mcp_rejected = false
if not mcp_ok and type(mcp_error) == "table" then
  for _, item in ipairs(mcp_error.diagnostics or {}) do
    if item.stage == "binding" and item.code == "CONFIG_BINDING_UNRESOLVED" then
      mcp_rejected = true
    end
  end
end
check(mcp_rejected, "portable config required MCP binding")
local mcp_loaded = portable.load(mcp_data, mcp_bindings(function(id, binding)
  if id == "calendar.calendar-read.v1" and binding == "calendar.remote.v1" then
    return {
      id = id, binding = binding,
      capabilities = { "tools.list", "tools.call" },
    }
  end
  return nil
end))
check(mcp_loaded.report.mcp_servers[1] == "calendar.calendar-read.v1",
  "portable config MCP binding resolved")
local optional_mcp = json.parse(mcp_data)
optional_mcp.mcpServers[1].required = false
local optional_mcp_loaded = portable.load(json.encode(optional_mcp),
  mcp_bindings(function(_id, _binding) return nil end))
check(#optional_mcp_loaded.report.mcp_servers == 0,
  "portable config optional MCP skipped")
check(optional_mcp_loaded.report.skipped_mcp_servers[1] == "calendar.calendar-read.v1",
  "portable config optional MCP reported")
