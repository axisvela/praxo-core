local json = require("praxo.json")
local js = require("praxo.contract04.json_strict")
local schema_mod = require("praxo.contract04.schema")

local M = {}

M.MAX_INPUT_BYTES = 1048576
M.SCHEMA_REL_PATH = "spec/proposals/portable-config/v1.schema.json"

local STAGE_ORDER = { parse = 0, schema = 1, semantics = 2 }

local PARSE_MESSAGES = {
  CONFIG_JSON_TOO_LARGE = "configuration exceeds the input limit",
  CONFIG_JSON_INVALID_UTF8 = "configuration is not valid UTF-8",
  CONFIG_JSON_DUPLICATE_KEY = "duplicate JSON key",
  CONFIG_JSON_TRAILING = "trailing data after the JSON object",
  CONFIG_JSON_NOT_OBJECT = "configuration must be a JSON object",
  CONFIG_JSON_INVALID = "configuration is not valid JSON",
}

function M.find_file(relative)
  local candidates = {
    relative,
    "../../" .. relative,
    "../" .. relative,
  }
  local info = debug.getinfo(1, "S").source or ""
  local dir = (info:sub(1, 1) == "@" and info:sub(2) or ""):gsub("\\", "/"):match("^(.*)/[^/]+$")
  if dir then
    candidates[#candidates + 1] = dir .. "/../../../../" .. relative
    candidates[#candidates + 1] = dir .. "/../../../" .. relative
  end
  for _, path in ipairs(candidates) do
    local handle = io.open(path, "rb")
    if handle then
      handle:close()
      return path
    end
  end
  return nil
end

function M.read_file(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local data = handle:read(M.MAX_INPUT_BYTES + 1)
  handle:close()
  return data
end

local cached_schema = nil

function M.load_schema(options)
  options = options or {}
  if type(options.schema) == "table" then return options.schema end
  if options.schema_path then
    local raw = M.read_file(options.schema_path)
    if not raw then error("cannot read schema " .. tostring(options.schema_path), 0) end
    return js.parse(raw)
  end
  if cached_schema then return cached_schema end
  local path = M.find_file(M.SCHEMA_REL_PATH)
  local raw = path and M.read_file(path) or nil
  if not raw then error("cannot locate portable-config v1.schema.json", 0) end
  cached_schema = js.parse(raw)
  return cached_schema
end

local function parse_diag(code)
  return {
    stage = "parse",
    code = code,
    path = json.array(),
    message = PARSE_MESSAGES[code] or PARSE_MESSAGES.CONFIG_JSON_INVALID,
  }
end

function M.parse_document(data)
  if type(data) ~= "string" then
    return nil, { parse_diag("CONFIG_JSON_INVALID") }
  end
  if #data > M.MAX_INPUT_BYTES then
    return nil, { parse_diag("CONFIG_JSON_TOO_LARGE") }
  end
  local ok, result = pcall(js.parse, data)
  if not ok then
    local code = type(result) == "table" and result.code or nil
    if PARSE_MESSAGES[code] then
      return nil, { parse_diag(code) }
    end
    return nil, { parse_diag("CONFIG_JSON_INVALID") }
  end
  return result, nil
end

local function mapping(value)
  return js.is_object(value) and value or {}
end

local function sequence(value)
  return js.is_array(value) and value or json.array()
end

local function binding_safe(value)
  if type(value) ~= "string" or value == "" or value:sub(1, 1) == "." then
    return false
  end
  return value:find("://", 1, true) == nil
    and value:find("/", 1, true) == nil
    and value:find("\\", 1, true) == nil
    and value:find(" ", 1, true) == nil
    and value:find("\t", 1, true) == nil
    and value:find("\n", 1, true) == nil
end

local function semantic_add(out, code, path, message)
  out[#out + 1] = { stage = "semantics", code = code, path = path, message = message }
end

function M.semantic_diagnostics(document, host_allow_no_policy)
  local out = {}
  local agent = mapping(document.agent)
  local governance = mapping(agent.governance)
  if governance.policy == nil or json.is_null(governance.policy) then
    semantic_add(out, "CONFIG_POLICY_REQUIRED", { "agent", "governance", "policy" },
      "policy must be explicitly configured or explicitly opted out")
  end
  local policy = mapping(governance.policy)
  if policy.mode == "none" and not host_allow_no_policy then
    semantic_add(out, "CONFIG_POLICY_NOT_PERMITTED", { "agent", "governance", "policy", "mode" },
      "no-policy mode requires a trusted host opt-in")
  end
  local policy_binding = policy.binding
  if type(policy_binding) == "string" and not binding_safe(policy_binding) then
    semantic_add(out, "CONFIG_BINDING_INVALID", { "agent", "governance", "policy", "binding" },
      "binding must be a stable identifier, not a URL or path")
  end

  local tools = sequence(agent.tools)
  local declarations, duplicate_names, dup_order = {}, {}, {}
  for index = 1, #tools do
    local entry = mapping(tools[index])
    local name = entry.name
    if type(name) == "string" then
      if declarations[name] ~= nil then
        if not duplicate_names[name] then
          duplicate_names[name] = true
          dup_order[#dup_order + 1] = name
        end
      else
        declarations[name] = index - 1
      end
    end
    local binding = entry.binding
    if type(binding) == "string" and not binding_safe(binding) then
      semantic_add(out, "CONFIG_BINDING_INVALID", { "agent", "tools", index - 1, "binding" },
        "binding must be a stable identifier, not a URL or path")
    end
  end
  table.sort(dup_order)
  for _, name in ipairs(dup_order) do
    semantic_add(out, "CONFIG_DUPLICATE_TOOL", { "agent", "tools" },
      "duplicate tool name " .. name)
  end

  local scope = mapping(governance.toolScope)
  if scope.mode == "named" then
    local names = sequence(scope.names)
    for index = 1, #names do
      local name = names[index]
      if type(name) == "string" and declarations[name] == nil then
        semantic_add(out, "CONFIG_SCOPE_UNKNOWN_TOOL",
          { "agent", "governance", "toolScope", "names", index - 1 },
          "named scope references undeclared tool " .. name)
      end
    end
  end

  local declared_ext, dup_ext = {}, {}
  for _, entry in ipairs(sequence(document.extensions)) do
    local ext_id = mapping(entry).id
    if type(ext_id) == "string" then
      if declared_ext[ext_id] then dup_ext[ext_id] = true else declared_ext[ext_id] = true end
    end
  end
  if next(dup_ext) ~= nil then
    semantic_add(out, "CONFIG_DUPLICATE_EXTENSION", { "extensions" }, "duplicate extension id")
  end

  local declared_srv, dup_srv = {}, {}
  local servers = sequence(document.mcpServers)
  for index = 1, #servers do
    local server = mapping(servers[index])
    local server_id = server.id
    if type(server_id) == "string" then
      if declared_srv[server_id] then dup_srv[server_id] = true else declared_srv[server_id] = true end
    end
    local binding = server.binding
    if type(binding) == "string" and binding ~= "" and not binding_safe(binding) then
      semantic_add(out, "CONFIG_BINDING_INVALID", { "mcpServers", index - 1, "binding" },
        "binding must be a stable identifier, not a URL or path")
    end
  end
  if next(dup_srv) ~= nil then
    semantic_add(out, "CONFIG_DUPLICATE_MCP_SERVER", { "mcpServers" }, "duplicate MCP server id")
  end
  return out
end

local function compare_paths(left, right)
  local count = math.max(#left, #right)
  for index = 1, count do
    local a, b = left[index], right[index]
    if a == nil and b == nil then return false end
    if a == nil then return true end
    if b == nil then return false end
    if a ~= b then
      if type(a) == "number" and type(b) == "number" then return a < b end
      return tostring(a) < tostring(b)
    end
  end
  return false
end

local function diag_less(left, right)
  local ls = STAGE_ORDER[left.stage] or 9
  local rs = STAGE_ORDER[right.stage] or 9
  if ls ~= rs then return ls < rs end
  if #left.path ~= #right.path then
    local shared = math.min(#left.path, #right.path)
    for index = 1, shared do
      if left.path[index] ~= right.path[index] then
        return compare_paths(left.path, right.path)
      end
    end
    return #left.path < #right.path
  end
  if compare_paths(left.path, right.path) then return true end
  local pr = compare_paths(right.path, left.path)
  if pr then return false end
  return left.code < right.code
end

function M.sort_diagnostics(diagnostics)
  table.sort(diagnostics, diag_less)
  return diagnostics
end

function M.validate_document(document, options)
  if type(options) == "boolean" then options = { host_allow_no_policy = options } end
  options = options or {}
  local allow = options.host_allow_no_policy == true or options.allow_no_policy == true
  local out = schema_mod.validate(document, M.load_schema(options))
  for _, item in ipairs(M.semantic_diagnostics(document, allow)) do
    out[#out + 1] = item
  end
  return M.sort_diagnostics(out)
end

function M.validate(data, options)
  local document, parse_diags = M.parse_document(data)
  if not document then return parse_diags end
  return M.validate_document(document, options)
end

return M
