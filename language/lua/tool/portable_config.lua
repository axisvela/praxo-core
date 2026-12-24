local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local json = require("praxo.json")
local models = require("praxo.models")

local M = {}
M.SUPPORTED_CONTRACT = "0.3.0"

local API_VERSION = "praxo.config/v1"
local SUPPORTED_CONTRACT = "0.3.0"
local MAX_PORTABLE_INT = 2147483647
local MAX_INPUT_BYTES = 1 << 20
local MAX_DEPTH = 64

local function diagnostic(stage, code, path, message)
  return { stage = stage, code = code, path = path, message = message }
end

local function config_error(diagnostics)
  return { diagnostics = diagnostics }
end

local function semver(value)
  return type(value) == "string" and value:match("^%d+%.%d+%.%d+$") ~= nil
end

local function env_name(value)
  return type(value) == "string" and value:match("^[A-Za-z_][A-Za-z0-9_]*$") ~= nil
end

local function requirement_id(value)
  return type(value) == "string" and value:match("^[a-z0-9][a-z0-9%.%-]*$") ~= nil
end

local function extension_id(value)
  if type(value) ~= "string" then return false end
  local major = value:match("%.v(%d+)$")
  if not major then return false end
  local middle = value:sub(1, #value - #major - 2)
  if middle == "" or middle:sub(1, 1) == "." or middle:sub(-1) == "." or
      middle:find("..", 1, true) then
    return false
  end
  local segments = {}
  for segment in middle:gmatch("[^.]+") do
    segments[#segments + 1] = segment
  end
  if #segments < 2 then return false end
  for index, segment in ipairs(segments) do
    local pattern = index == 1 and "^[a-z][a-z0-9%-]*$" or "^[a-z0-9][a-z0-9%-]*$"
    if not segment:match(pattern) then return false end
  end
  return true
end

local function portable_int(value)
  return math.type(value) == "integer" and value >= 1 and value <= MAX_PORTABLE_INT
end

local function nonempty(value)
  return type(value) == "string" and value ~= ""
end

local function binding_safe(value)
  return nonempty(value) and value:sub(1, 1) ~= "." and
    not value:find("://", 1, true) and not value:find("/", 1, true) and
    not value:find("\\", 1, true) and not value:find(" ", 1, true) and
    not value:find("\t", 1, true) and not value:find("\n", 1, true)
end

local function has_null(value)
  if json.is_null(value) then return true end
  if type(value) == "table" then
    if json.is_array(value) then
      for _, item in ipairs(value) do
        if has_null(item) then return true end
      end
    else
      for _, item in pairs(value) do
        if has_null(item) then return true end
      end
    end
  end
  return false
end

local function has_nonfinite(value)
  if type(value) == "number" then
    return value ~= value or value == math.huge or value == -math.huge
  end
  if type(value) == "table" then
    for _, item in pairs(value) do
      if has_nonfinite(item) then return true end
    end
  end
  return false
end

local function scan(text)
  local stack = {}
  local index = 1
  local length = #text
  local finished = false
  local function space(character)
    return character == " " or character == "\n" or character == "\r" or character == "\t"
  end
  while index <= length do
    local character = text:sub(index, index)
    if finished then
      if not space(character) then return "trailing" end
      index = index + 1
    elseif character == '"' then
      local start = index
      local finish = index + 1
      while finish <= length do
        local current = text:sub(finish, finish)
        if current == "\\" then
          finish = finish + 2
        elseif current == '"' then
          break
        else
          finish = finish + 1
        end
      end
      if finish > length then return "ok" end
      local raw = text:sub(start, finish)
      local ok, decoded = pcall(json.parse, raw)
      if not ok or type(decoded) ~= "string" then return "ok" end
      index = finish + 1
      local top = stack[#stack]
      if top and top.object and top.expect then
        local lookahead = index
        while lookahead <= length and space(text:sub(lookahead, lookahead)) do
          lookahead = lookahead + 1
        end
        if text:sub(lookahead, lookahead) == ":" then
          if top.keys[decoded] then return "duplicate" end
          top.keys[decoded] = true
          top.expect = false
        end
      end
    else
      if character == "{" then
        stack[#stack + 1] = { object = true, keys = {}, expect = true }
      elseif character == "[" then
        stack[#stack + 1] = { object = false, keys = {}, expect = false }
      elseif character == "}" or character == "]" then
        if #stack > 0 then stack[#stack] = nil end
        if #stack == 0 then finished = true end
      elseif character == "," then
        local top = stack[#stack]
        if top and top.object then top.expect = true end
      end
      index = index + 1
    end
    if #stack > MAX_DEPTH then return "too_deep" end
  end
  return "ok"
end

local function parse_document(data)
  if #data > MAX_INPUT_BYTES then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_TOO_LARGE", {}, "configuration exceeds the input limit") }))
  end
  if utf8.len(data) == nil then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_INVALID_UTF8", {}, "input is not valid UTF-8") }))
  end
  local status = scan(data)
  if status == "duplicate" then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_DUPLICATE_KEY", {}, "duplicate JSON object key") }))
  elseif status == "trailing" then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_TRAILING", {}, "trailing data after the JSON object") }))
  elseif status == "too_deep" then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_TOO_DEEP", {}, "configuration exceeds the nesting limit") }))
  end
  local ok, document = pcall(json.parse, data)
  if not ok then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_INVALID", {}, "configuration is not valid JSON") }))
  end
  if type(document) ~= "table" or json.is_array(document) then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_NOT_OBJECT", {}, "configuration must be a JSON object") }))
  end
  if has_nonfinite(document) then
    error(config_error({ diagnostic("parse", "CONFIG_JSON_INVALID", {}, "non-finite numbers are not supported") }))
  end
  return document
end

local function schema_add(out, path, message)
  out[#out + 1] = diagnostic("schema", "CONFIG_SCHEMA_INVALID", path, message)
end

local function unknown(out, value, allowed, path)
  if type(value) ~= "table" or json.is_array(value) then return end
  for key in pairs(value) do
    if not allowed[key] then
      local location = { table.unpack(path) }
      location[#location + 1] = tostring(key)
      schema_add(out, location, "unknown field")
    end
  end
end

local function schema(document)
  local out = {}
  unknown(out, document, {
    apiVersion = true, contractVersion = true, agent = true, extensions = true,
    mcpServers = true,
  }, {})
  if has_null(document) then
    schema_add(out, {}, "null is not a supported value")
  end
  if document.apiVersion ~= API_VERSION then
    schema_add(out, { "apiVersion" }, "unsupported apiVersion")
  end
  if not semver(document.contractVersion) then
    schema_add(out, { "contractVersion" }, "contractVersion must be a semantic version")
  end
  local agent_spec = document.agent
  if type(agent_spec) ~= "table" or json.is_array(agent_spec) then
    schema_add(out, { "agent" }, "agent is required")
    return out
  end
  unknown(out, agent_spec, {
    model = true, governance = true, tools = true, limits = true, requirements = true,
  }, { "agent" })

  local model = agent_spec.model
  if type(model) ~= "table" or json.is_array(model) then
    schema_add(out, { "agent", "model" }, "model is required")
    model = {}
  end
  unknown(out, model, {
    adapter = true, model = true, baseUrl = true, credentials = true, timeoutMs = true,
  }, { "agent", "model" })
  if not nonempty(model.adapter) then
    schema_add(out, { "agent", "model", "adapter" }, "adapter is required")
  end
  if not nonempty(model.model) then
    schema_add(out, { "agent", "model", "model" }, "model is required")
  end
  if model.baseUrl ~= nil then
    if not nonempty(model.baseUrl) or
        (model.baseUrl:sub(1, 7) ~= "http://" and model.baseUrl:sub(1, 8) ~= "https://") then
      schema_add(out, { "agent", "model", "baseUrl" }, "baseUrl must be an HTTP(S) URL")
    end
  end
  if model.credentials ~= nil then
    local credentials = model.credentials
    if type(credentials) ~= "table" or json.is_array(credentials) then
      schema_add(out, { "agent", "model", "credentials" }, "credentials must be an object")
    else
      unknown(out, credentials, { apiKeyEnv = true }, { "agent", "model", "credentials" })
      if not env_name(credentials.apiKeyEnv) then
        schema_add(out, { "agent", "model", "credentials", "apiKeyEnv" },
          "apiKeyEnv must be an environment variable name")
      end
    end
  end
  if model.timeoutMs ~= nil and not portable_int(model.timeoutMs) then
    schema_add(out, { "agent", "model", "timeoutMs" }, "timeoutMs is outside the portable range")
  end

  local governance = agent_spec.governance
  if type(governance) ~= "table" or json.is_array(governance) then
    schema_add(out, { "agent", "governance" }, "governance is required")
    governance = {}
  end
  unknown(out, governance, { policy = true, toolScope = true }, { "agent", "governance" })
  if governance.policy ~= nil then
    local policy = governance.policy
    if type(policy) ~= "table" or json.is_array(policy) then
      schema_add(out, { "agent", "governance", "policy" }, "policy must be an object")
    else
      unknown(out, policy, { mode = true, binding = true }, { "agent", "governance", "policy" })
      if policy.mode == "required" then
        if not nonempty(policy.binding) then
          schema_add(out, { "agent", "governance", "policy", "binding" },
            "required policy needs a binding")
        end
      elseif policy.mode == "none" then
        if nonempty(policy.binding) then
          schema_add(out, { "agent", "governance", "policy", "binding" },
            "no-policy mode must not set a binding")
        end
      else
        schema_add(out, { "agent", "governance", "policy", "mode" }, "unsupported policy mode")
      end
    end
  end
  local scope = governance.toolScope
  if type(scope) ~= "table" or json.is_array(scope) then
    schema_add(out, { "agent", "governance", "toolScope" }, "toolScope is required")
    scope = {}
  end
  unknown(out, scope, { mode = true, names = true }, { "agent", "governance", "toolScope" })
  if scope.mode == "none" or scope.mode == "all-registered" then
    if type(scope.names) == "table" and #scope.names > 0 then
      schema_add(out, { "agent", "governance", "toolScope", "names" },
        "names are not valid for this scope mode")
    end
  elseif scope.mode == "named" then
    local valid = type(scope.names) == "table" and #scope.names > 0
    local seen = {}
    if valid then
      for _, name in ipairs(scope.names) do
        if not nonempty(name) or seen[name] then valid = false end
        seen[name] = true
      end
    end
    if not valid then
      schema_add(out, { "agent", "governance", "toolScope", "names" },
        "named scope needs non-empty unique names")
    end
  else
    schema_add(out, { "agent", "governance", "toolScope", "mode" }, "unsupported tool scope mode")
  end

  if agent_spec.tools ~= nil then
    local tools = agent_spec.tools
    if type(tools) ~= "table" or not json.is_array(tools) then
      schema_add(out, { "agent", "tools" }, "tools must be an array")
    else
      for index, item in ipairs(tools) do
        local path = { "agent", "tools", tostring(index - 1) }
        if type(item) ~= "table" or json.is_array(item) then
          schema_add(out, path, "tool entry must be an object")
        else
          unknown(out, item, { name = true, binding = true }, path)
          if not nonempty(item.name) then
            schema_add(out, { table.unpack(path), "name" }, "tool name is required")
          end
          if not nonempty(item.binding) then
            schema_add(out, { table.unpack(path), "binding" }, "tool binding is required")
          end
        end
      end
    end
  end
  if agent_spec.limits ~= nil then
    local limits = agent_spec.limits
    if type(limits) ~= "table" or json.is_array(limits) then
      schema_add(out, { "agent", "limits" }, "limits must be an object")
    else
      unknown(out, limits, { maxSteps = true }, { "agent", "limits" })
      if limits.maxSteps ~= nil and not portable_int(limits.maxSteps) then
        schema_add(out, { "agent", "limits", "maxSteps" }, "maxSteps is outside the portable range")
      end
    end
  end
  if agent_spec.requirements ~= nil then
    local requirements = agent_spec.requirements
    if type(requirements) ~= "table" or not json.is_array(requirements) then
      schema_add(out, { "agent", "requirements" }, "requirements must be an array")
    else
      local seen = {}
      for index, requirement in ipairs(requirements) do
        local path = { "agent", "requirements", tostring(index - 1) }
        if not requirement_id(requirement) then
          schema_add(out, path, "invalid capability identifier")
        elseif seen[requirement] then
          schema_add(out, path, "duplicate capability identifier")
        else
          seen[requirement] = true
        end
      end
    end
  end
  if document.extensions ~= nil then
    local extensions = document.extensions
    if type(extensions) ~= "table" or not json.is_array(extensions) then
      schema_add(out, { "extensions" }, "extensions must be an array")
    else
      for index, extension in ipairs(extensions) do
        local path = { "extensions", tostring(index - 1) }
        if type(extension) ~= "table" or json.is_array(extension) then
          schema_add(out, path, "extension entry must be an object")
        else
          unknown(out, extension, { id = true, required = true, config = true }, path)
          if not extension_id(extension.id) then
            schema_add(out, { table.unpack(path), "id" },
              "extension id must be a versioned stable identifier")
          end
          if extension.required ~= nil and type(extension.required) ~= "boolean" then
            schema_add(out, { table.unpack(path), "required" }, "required must be a boolean")
          end
          if extension.config ~= nil and
              (type(extension.config) ~= "table" or json.is_array(extension.config)) then
            schema_add(out, { table.unpack(path), "config" },
              "extension config must be a JSON object")
          end
        end
      end
    end
  end
  if document.mcpServers ~= nil then
    local servers = document.mcpServers
    if type(servers) ~= "table" or not json.is_array(servers) then
      schema_add(out, { "mcpServers" }, "mcpServers must be an array")
    else
      local allowed_caps = { ["tools.list"] = true, ["tools.call"] = true, ["tools.read"] = true }
      for index, server in ipairs(servers) do
        local path = { "mcpServers", tostring(index - 1) }
        if type(server) ~= "table" or json.is_array(server) then
          schema_add(out, path, "MCP server entry must be an object")
        else
          unknown(out, server, {
            id = true, transport = true, required = true, capabilities = true, binding = true,
          }, path)
          if not extension_id(server.id) then
            schema_add(out, { table.unpack(path), "id" },
              "MCP server id must be a versioned stable identifier")
          end
          if server.transport ~= "host-bound" then
            schema_add(out, { table.unpack(path), "transport" },
              "only host-bound MCP transport is supported")
          end
          if server.required ~= nil and type(server.required) ~= "boolean" then
            schema_add(out, { table.unpack(path), "required" }, "required must be a boolean")
          end
          if not nonempty(server.binding) then
            schema_add(out, { table.unpack(path), "binding" }, "MCP server binding is required")
          end
          if server.capabilities ~= nil then
            local caps = server.capabilities
            if type(caps) ~= "table" or not json.is_array(caps) then
              schema_add(out, { table.unpack(path), "capabilities" }, "capabilities must be an array")
            else
              local seen = {}
              for cap_index, capability in ipairs(caps) do
                local cap_path = { table.unpack(path), "capabilities", tostring(cap_index - 1) }
                if type(capability) ~= "string" or not allowed_caps[capability] then
                  schema_add(out, cap_path, "unsupported MCP capability")
                elseif seen[capability] then
                  schema_add(out, cap_path, "duplicate MCP capability")
                else
                  seen[capability] = true
                end
              end
            end
          end
        end
      end
    end
  end
  return out
end

local function semantic_add(out, code, path, message)
  out[#out + 1] = diagnostic("semantics", code, path, message)
end

local function semantics(document, allow_no_policy)
  local out = {}
  local agent_spec = type(document.agent) == "table" and document.agent or {}
  local governance = type(agent_spec.governance) == "table" and agent_spec.governance or {}
  local policy = governance.policy
  if type(policy) ~= "table" then
    semantic_add(out, "CONFIG_POLICY_REQUIRED", { "agent", "governance", "policy" },
      "policy must be explicitly configured or explicitly opted out")
  else
    if policy.mode == "none" and not allow_no_policy then
      semantic_add(out, "CONFIG_POLICY_NOT_PERMITTED",
        { "agent", "governance", "policy", "mode" },
        "no-policy mode requires a trusted host opt-in")
    end
    if nonempty(policy.binding) and not binding_safe(policy.binding) then
      semantic_add(out, "CONFIG_BINDING_INVALID",
        { "agent", "governance", "policy", "binding" },
        "binding must be a stable identifier, not a URL or path")
    end
  end
  local declared = {}
  local tools = type(agent_spec.tools) == "table" and agent_spec.tools or {}
  for index, tool in ipairs(tools) do
    if type(tool) == "table" and not json.is_array(tool) then
      if nonempty(tool.name) then declared[tool.name] = true end
      if nonempty(tool.binding) and not binding_safe(tool.binding) then
        semantic_add(out, "CONFIG_BINDING_INVALID",
          { "agent", "tools", tostring(index - 1), "binding" },
          "binding must be a stable identifier, not a URL or path")
      end
    end
  end
  local counts = {}
  for index, tool in ipairs(tools) do
    if type(tool) == "table" and nonempty(tool.name) then
      counts[tool.name] = (counts[tool.name] or 0) + 1
    end
  end
  for _name, count in pairs(counts) do
    if count > 1 then
      semantic_add(out, "CONFIG_DUPLICATE_TOOL", { "agent", "tools" }, "duplicate tool name")
    end
  end
  local scope = governance.toolScope
  if type(scope) == "table" and scope.mode == "named" and type(scope.names) == "table" then
    for index, name in ipairs(scope.names) do
      if nonempty(name) and not declared[name] then
        semantic_add(out, "CONFIG_SCOPE_UNKNOWN_TOOL",
          { "agent", "governance", "toolScope", "names", tostring(index - 1) },
          "named scope references an undeclared tool")
      end
    end
  end
  local extension_counts = {}
  local extensions = type(document.extensions) == "table" and document.extensions or {}
  for _, extension in ipairs(extensions) do
    if type(extension) == "table" and nonempty(extension.id) then
      extension_counts[extension.id] = (extension_counts[extension.id] or 0) + 1
    end
  end
  for _id, count in pairs(extension_counts) do
    if count > 1 then
      semantic_add(out, "CONFIG_DUPLICATE_EXTENSION", { "extensions" }, "duplicate extension id")
    end
  end
  local server_counts = {}
  local servers = type(document.mcpServers) == "table" and document.mcpServers or {}
  for index, server in ipairs(servers) do
    if type(server) == "table" then
      if nonempty(server.id) then
        server_counts[server.id] = (server_counts[server.id] or 0) + 1
      end
      if nonempty(server.binding) and not binding_safe(server.binding) then
        semantic_add(out, "CONFIG_BINDING_INVALID",
          { "mcpServers", tostring(index - 1), "binding" },
          "binding must be a stable identifier, not a URL or path")
      end
    end
  end
  for _id, count in pairs(server_counts) do
    if count > 1 then
      semantic_add(out, "CONFIG_DUPLICATE_MCP_SERVER", { "mcpServers" }, "duplicate MCP server id")
    end
  end
  return out
end

local function stage_order(stage)
  if stage == "parse" then return 0 end
  if stage == "schema" then return 1 end
  if stage == "semantics" then return 2 end
  if stage == "binding" then return 3 end
  return 4
end

function M.validate(data, options)
  options = options or {}
  local ok, result = pcall(parse_document, data)
  if not ok then
    if type(result) == "table" and result.diagnostics then return result.diagnostics end
    return { diagnostic("parse", "CONFIG_JSON_INVALID", {}, "configuration is not valid JSON") }
  end
  local diagnostics = {}
  for _, item in ipairs(schema(result)) do diagnostics[#diagnostics + 1] = item end
  for _, item in ipairs(semantics(result, options.allow_no_policy == true)) do
    diagnostics[#diagnostics + 1] = item
  end
  table.sort(diagnostics, function(left, right)
    local left_stage = stage_order(left.stage)
    local right_stage = stage_order(right.stage)
    if left_stage ~= right_stage then return left_stage < right_stage end
    local left_path = table.concat(left.path, ".")
    local right_path = table.concat(right.path, ".")
    if left_path ~= right_path then return left_path < right_path end
    return left.code < right.code
  end)
  return diagnostics
end

function M.validate_file(path, options)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read(MAX_INPUT_BYTES + 1)
  handle:close()
  return M.validate(data, options)
end

local function failure(code, path, message)
  return config_error({ diagnostic("semantics", code, path, message) })
end

local function binding_failure(code, path, message)
  return config_error({ diagnostic("binding", code, path, message) })
end

function M.load(data, bindings, options)
  options = options or {}
  local diagnostics = M.validate(data, options)
  if #diagnostics > 0 then error(config_error(diagnostics)) end
  local ok, document = pcall(parse_document, data)
  if not ok then error(document) end
  if document.contractVersion ~= SUPPORTED_CONTRACT then
    error(config_error({ diagnostic("semantics", "CONFIG_CONTRACT_UNSUPPORTED",
      { "contractVersion" }, "execution contract is not supported by this implementation") }))
  end
  local agent_spec = document.agent
  local report = {
    extensions = {}, skipped_extensions = {}, mcp_servers = {}, skipped_mcp_servers = {},
  }

  local resolver = bindings.mcp_server or function(_id, _binding) return nil end
  for index, server in ipairs(document.mcpServers or {}) do
    local required = server.required ~= false
    local instance = resolver(server.id, server.binding)
    local matched = type(instance) == "table" and instance.id == server.id
      and instance.binding == server.binding
    if not matched then
      if required then
        error(binding_failure("CONFIG_BINDING_UNRESOLVED",
          { "mcpServers", tostring(index - 1) },
          "MCP server binding is not supplied by the host"))
      end
      report.skipped_mcp_servers[#report.skipped_mcp_servers + 1] = server.id
    else
      local supplied = {}
      for _, capability in ipairs(instance.capabilities or {}) do supplied[capability] = true end
      local missing = false
      for _, capability in ipairs(server.capabilities or {}) do
        if not supplied[capability] then missing = true end
      end
      if missing then
        if required then
          error(binding_failure("CONFIG_BINDING_UNRESOLVED",
            { "mcpServers", tostring(index - 1), "capabilities" },
            "MCP server capability is not supplied by the host"))
        end
        report.skipped_mcp_servers[#report.skipped_mcp_servers + 1] = server.id
      else
        report.mcp_servers[#report.mcp_servers + 1] = server.id
      end
    end
  end

  for _, requirement in ipairs(agent_spec.requirements or {}) do
    if not bindings.supports_capability(requirement) then
      error(failure("CONFIG_CAPABILITY_UNSUPPORTED", { "agent", "requirements" },
        "mandatory capability is not supported by the selected implementation"))
    end
  end
  local pending_extensions = {}
  for _, extension in ipairs(document.extensions or {}) do
    local id = extension.id
    local required = extension.required ~= false
    if not bindings.supports_extension(id) then
      if required then
        error(failure("CONFIG_EXTENSION_UNSUPPORTED", { "extensions" },
          "required extension is not supported by the selected implementation"))
      end
      report.skipped_extensions[#report.skipped_extensions + 1] = id
    else
      pending_extensions[#pending_extensions + 1] = { id, extension.config or {} }
    end
  end

  local model = bindings.model(agent_spec.model.adapter, agent_spec.model.model)
  local registry = agent.tool_registry()
  for _, item in ipairs(agent_spec.tools or {}) do
    local tool = bindings.tool(item.name, item.binding)
    if tool.name ~= item.name then
      error(failure("CONFIG_BINDING_UNRESOLVED", { "agent", "tools" },
        "declared tool binding is not supplied by the host"))
    end
    agent.register_tool(registry, tool)
  end

  local governance = agent_spec.governance
  local policy_spec = governance.policy
  local policy = nil
  if type(policy_spec) == "table" and policy_spec.mode == "required" then
    policy = bindings.policy(policy_spec.binding)
    if policy == nil then
      error(failure("CONFIG_BINDING_UNRESOLVED", { "agent", "governance", "policy" },
        "policy binding is not supplied by the host"))
    end
  end

  for _, pending in ipairs(pending_extensions) do
    local resolved = pcall(bindings.extension, pending[1], pending[2])
    if not resolved then
      error(failure("CONFIG_EXTENSION_UNRESOLVED", { "extensions" },
        "extension binding is not supplied by the host"))
    end
    report.extensions[#report.extensions + 1] = pending[1]
  end

  local result = candidate.options(model)
  result.tools = registry
  result.policy = policy
  local scope = governance.toolScope
  if scope.mode == "none" then
    result.allowed_tools = {}
  elseif scope.mode == "named" then
    result.allowed_tools = scope.names
  else
    result.allowed_tools = nil
    result.allow_all_tools = true
  end
  result.allow_no_policy = type(policy_spec) == "table" and policy_spec.mode == "none"
  local limit = agent_spec.limits and agent_spec.limits.maxSteps
  if limit == nil then limit = 8 end
  if options.max_steps_ceiling and limit > options.max_steps_ceiling then
    error(failure("CONFIG_LIMIT_EXCEEDS_CEILING", { "agent", "limits", "maxSteps" },
      "maxSteps exceeds the host ceiling"))
  end
  result.max_steps = limit
  return { options = result, report = report }
end

return M
