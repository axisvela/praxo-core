package.path = table.concat({
  "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", "./?/init.lua", package.path,
}, ";")

local agent = require("praxo.agent")
local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")

local M = {}

function M.check(condition, message)
  if not condition then error(message or "check failed", 2) end
end

function M.read_file(path)
  local handle, message = io.open(path, "rb")
  if not handle then error("cannot read " .. tostring(path) .. ": " .. tostring(message), 2) end
  local data = handle:read("*a")
  handle:close()
  return data
end

function M.find_file(relative)
  local info = debug.getinfo(1, "S").source or ""
  local dir = (info:sub(1, 1) == "@" and info:sub(2) or ""):gsub("\\", "/"):match("^(.*)/[^/]+$")
  local candidates = {
    relative,
    "../../" .. relative,
    "../../../" .. relative,
    "../" .. relative,
  }
  if dir then
    candidates[#candidates + 1] = dir .. "/../../../" .. relative
    candidates[#candidates + 1] = dir .. "/../../../../" .. relative
  end
  for _, path in ipairs(candidates) do
    local handle = io.open(path, "rb")
    if handle then
      handle:close()
      return path
    end
  end
  error("cannot locate fixture " .. relative, 2)
end

function M.read_json(path)
  return js.parse(M.read_file(path))
end

function M.replace_literal(text, needle, replacement)
  local out, from, count = {}, 1, 0
  while true do
    local first, last = text:find(needle, from, true)
    if not first then
      out[#out + 1] = text:sub(from)
      break
    end
    out[#out + 1] = text:sub(from, first - 1)
    out[#out + 1] = replacement
    from = last + 1
    count = count + 1
  end
  return table.concat(out), count
end

function M.codes_set(diagnostics)
  local set = {}
  for _, item in ipairs(diagnostics or {}) do
    set[item.stage .. "/" .. item.code] = true
  end
  return set
end

function M.has_diag(diagnostics, stage, code)
  for _, item in ipairs(diagnostics or {}) do
    if item.stage == stage and item.code == code then return true end
  end
  return false
end

function M.session(id)
  return { id = id or "s1", messages = {} }
end

function M.new_state()
  return {
    opens = 0, closes = 0, model_factory_calls = 0, model_calls = 0,
    tool_calls = 0, mcp_tool_calls = 0, installs = 0, activates = 0, ext_cleanups = 0,
    events = {},
  }
end

function M.record(state, event)
  state.events[#state.events + 1] = event
end

function M.count_events(state, prefix)
  local count = 0
  for _, event in ipairs(state.events) do
    if type(event) == "string" and event:sub(1, #prefix) == prefix then count = count + 1 end
  end
  return count
end

local function list_contains(list, value)
  if type(list) ~= "table" then return false end
  for _, item in ipairs(list) do if item == value then return true end end
  return false
end

function M.full_bindings(document, state)
  state = state or M.new_state()
  state.mcp_entries = {}
  local caps = { ["final-tool-reauthorization"] = true }
  local ext_supported = {}
  for _, item in ipairs((type(document) == "table" and document.agent and document.agent.tools) or {}) do
    caps["final-tool-reauthorization"] = true
  end
  for _, req in ipairs((type(document) == "table" and document.agent and document.agent.requirements) or {}) do
    caps[req] = true
  end
  for _, ext in ipairs((type(document) == "table" and document.extensions) or {}) do
    ext_supported[ext.id] = true
  end
  for _, server in ipairs((type(document) == "table" and document.mcpServers) or {}) do
    state.mcp_entries[server.binding] = {
      id = server.id,
      binding = server.binding,
      capabilities = js.deep_copy(server.capabilities or json.array()),
      absent = false,
      fail = false,
      open_error = nil,
      omit_open = true,
      advance_clock = nil,
    }
  end

  local bindings = {
    state = state,
    caps = caps,
    ext_supported = ext_supported,
    model = function(_adapter, _name)
      state.model_factory_calls = state.model_factory_calls + 1
      return {
        generate = function(_request)
          state.model_calls = state.model_calls + 1
          return { message = { role = "assistant", content = "configured", tool_calls = {} }, usage = {} }
        end,
      }
    end,
    tool = function(name, _binding)
      return {
        name = name,
        description = name,
        invoke = function(arguments)
          state.tool_calls = state.tool_calls + 1
          return arguments or {}
        end,
      }
    end,
    policy = function(_binding)
      return function(_action) return { allowed = true } end
    end,
    supports_capability = function(id)
      return caps[id] == true
    end,
    supports_extension = function(id)
      return ext_supported[id] == true
    end,
    mcp_planner = function(id, binding)
      local entry = state.mcp_entries[binding]
      M.record(state, "mcp-plan:" .. tostring(binding))
      if not entry or entry.absent then return nil end
      if entry.fail then error("mcp planner failed") end
      local instance = {
        id = entry.override_id or entry.id,
        binding = entry.override_binding or entry.binding,
        capabilities = entry.override_capabilities or entry.capabilities,
        value = entry.value,
      }
      local open = nil
      if entry.open then
        open = entry.open
      elseif not entry.omit_open then
        open = function(ctx)
          state.opens = state.opens + 1
          M.record(state, "open:" .. tostring(binding))
          if entry.advance_clock and ctx then entry.advance_clock() end
          local transport = {
            close = function(cctx)
              state.closes = state.closes + 1
              M.record(state, "close:" .. tostring(binding))
              if entry.close_behavior then return entry.close_behavior(cctx) end
              return true
            end,
          }
          if entry.open_error then return transport, entry.open_error end
          return transport
        end
      end
      return { binding = instance, open = open }
    end,
    extension_installer = {
      plan = function(id, _config)
        M.record(state, "ext-plan:" .. tostring(id))
        if state.fail_plan and state.fail_plan[id] then error("plan failed") end
        return { id = state.wrong_plan_id or id, version = "1.0.0", digest = "sha256:fixture" }
      end,
      verify = function(plan)
        M.record(state, "ext-verify:" .. tostring(plan.id))
        if state.fail_verify and state.fail_verify[plan.id] then return false end
        return true
      end,
      install = function(plan)
        state.installs = state.installs + 1
        M.record(state, "install:" .. tostring(plan.id))
        if state.fail_install and state.fail_install[plan.id] then
          return plan.id, "partial install"
        end
        return plan.id
      end,
      activate = function(installed)
        state.activates = state.activates + 1
        M.record(state, "activate:" .. tostring(installed))
        if state.fail_activate and state.fail_activate[installed] then
          error("activate failed")
        end
        return true
      end,
      cleanup = function(installed, _ctx)
        state.ext_cleanups = state.ext_cleanups + 1
        M.record(state, "cleanup:" .. tostring(installed))
        if state.cleanup_behavior then return state.cleanup_behavior(installed) end
        return true
      end,
    },
  }
  return bindings, state
end

function M.to_04_json(path)
  local raw = M.read_file(path)
  local patched, count = M.replace_literal(raw, '"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"')
  return patched, count
end

function M.json_equal(left, right)
  return js.deep_equal(left, right) or json.equals(left, right)
end

M.contains = list_contains

return M
