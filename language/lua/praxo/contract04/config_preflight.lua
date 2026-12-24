local agent = require("praxo.agent")
local js = require("praxo.contract04.json_strict")

local M = {}

M.MAX_PORTABLE_INT = 2147483647

local function diag(stage, code, path, message)
  return {
    stage = stage,
    code = code,
    path = path and js.deep_copy(path) or {},
    message = message or code,
  }
end
M.diag = diag

local function absent_error(err)
  if err == "absent" then return true end
  if type(err) == "table" and (err.code == "ABSENT" or err.code == "MCP_BINDING_ABSENT"
      or err.absent == true) then
    return true
  end
  return false
end

local function contains_value(list, target)
  if type(list) ~= "table" then return false end
  for _, item in ipairs(list) do
    if item == target then return true end
  end
  if list[target] == true then return true end
  return false
end

function M.supports_capability(bindings, id)
  if type(bindings.supports_capability) == "function" then
    local ok, result = pcall(bindings.supports_capability, id)
    return ok and result == true
  end
  if type(bindings.capabilities) == "table" then
    return contains_value(bindings.capabilities, id)
  end
  return false
end

local function empty_instance(instance)
  if instance == nil then return true end
  if type(instance) ~= "table" then return false end
  local caps = instance.capabilities
  local has_caps = type(caps) == "table" and next(caps) ~= nil
  return (instance.id == nil or instance.id == "")
    and (instance.binding == nil or instance.binding == "")
    and not has_caps and instance.value == nil
end

local function normalize_plan(raw)
  if raw == nil or type(raw) ~= "table" then return nil, nil, nil end
  local instance, open = raw, raw.open
  if type(raw.binding) == "table" then
    instance = raw.binding
    open = raw.open or instance.open
  end
  return instance, open, raw
end

local function resolve_mcp_server(server, index, bindings)
  local path = { "mcpServers", index - 1 }
  local planner = bindings.mcp_planner or bindings.mcp_server or bindings.plan_mcp_server
  local raw, err_value, err_flag = nil, nil, false
  if type(planner) == "function" then
    local res = { pcall(planner, server.id, server.binding) }
    if not res[1] then
      err_value, err_flag = res[2], true
    else
      raw, err_value = res[2], res[3]
      if err_value ~= nil then err_flag = true end
    end
  elseif type(bindings.mcp_servers) == "table" then
    raw = bindings.mcp_servers[server.binding]
    if raw == nil then raw = bindings.mcp_servers[server.id] end
  end

  local instance, open, plan_raw = normalize_plan(raw)
  if raw == nil and not err_flag then
    err_value, err_flag = "absent", true
  end
  local required = server.required ~= false
  local mismatch = err_flag or instance == nil or instance.id ~= server.id
    or instance.binding ~= server.binding
  if mismatch then
    local absent = err_flag and absent_error(err_value) and empty_instance(instance) and open == nil
    if not required and absent then
      return nil, nil, true
    end
    return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED", path), nil
  end
  local supplied = {}
  if type(instance.capabilities) == "table" then
    for _, capability in ipairs(instance.capabilities) do supplied[capability] = true end
  end
  for _, capability in ipairs(server.capabilities or {}) do
    if not supplied[capability] then
      return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED",
        { "mcpServers", index - 1, "capabilities" }), nil
    end
  end
  if open ~= nil and type(open) ~= "function" then
    return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED", path), nil
  end
  return { path = path, open = open, instance = instance, plan = plan_raw }, nil, false
end

local function find_installer(bindings)
  if type(bindings.extension_installer) == "table" then
    return bindings.extension_installer
  end
  if type(bindings.plan) == "function" and type(bindings.install) == "function" then
    return bindings
  end
  return nil
end

local function supports_extension(bindings, installer, id)
  local ext = installer or bindings
  if type(bindings.supports_extension) == "function" then
    local ok, result = pcall(bindings.supports_extension, id)
    return ok and result == true
  end
  if ext and type(ext.supports_extension) == "function" then
    local ok, result = pcall(ext.supports_extension, id)
    return ok and result == true
  end
  if type(bindings.extensions) == "table" then
    return contains_value(bindings.extensions, id)
  end
  return installer ~= nil
end

local function preflight_extensions(document, bindings, report)
  local extensions = document.extensions or {}
  if #extensions == 0 then return nil, nil end
  local installer = find_installer(bindings)
  local plans = {}
  for _, extension in ipairs(extensions) do
    local id = extension.id
    local required = extension.required ~= false
    if not supports_extension(bindings, installer, id) then
      if required then
        return nil, diag("semantics", "CONFIG_EXTENSION_UNSUPPORTED", { "extensions" },
          "required extension is not supported by the selected implementation")
      end
      report.skipped_extensions[#report.skipped_extensions + 1] = id
    else
      local has_lifecycle = installer ~= nil
        and type(installer.plan) == "function"
        and type(installer.verify) == "function"
        and type(installer.install) == "function"
        and type(installer.activate) == "function"
        and type(installer.cleanup) == "function"
      if not has_lifecycle then
        return nil, diag("binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", { "extensions" },
          "candidate extension requires planning, verification and owned cleanup")
      end
      local ok, plan = pcall(installer.plan, id, js.deep_copy(extension.config or {}))
      if not ok or plan == nil then
        if required then
          return nil, diag("semantics", "CONFIG_EXTENSION_UNSUPPORTED", { "extensions" },
            "required extension is not supported by the selected implementation")
        end
        report.skipped_extensions[#report.skipped_extensions + 1] = id
      else
        if type(plan) ~= "table" or plan.id ~= id then
          return nil, diag("binding", "CONFIG_EXTENSION_UNRESOLVED", { "extensions" },
            "extension plan does not match the declared identifier")
        end
        local vok, verified = pcall(installer.verify, plan)
        if not vok or verified == false then
          return nil, diag("binding", "CONFIG_EXTENSION_UNRESOLVED", { "extensions" },
            "extension digest or provenance verification failed")
        end
        plans[#plans + 1] = { plan = plan, config = js.deep_copy(extension.config or {}) }
      end
    end
  end
  return { installer = installer, plans = plans }, nil
end

local function freeze_tool(tool)
  return {
    name = tool.name,
    description = tool.description,
    parameters = js.deep_copy(tool.parameters),
    risk = tool.risk,
    invoke = tool.invoke,
    spec = tool.spec,
  }
end

local function normalize_policy(raw)
  if type(raw) == "function" then
    return function(action)
      local decision = raw(action)
      if type(decision) == "boolean" then return { allowed = decision } end
      return decision
    end
  end
  if type(raw) == "table" and type(raw.authorize) == "function" then
    local authorize = raw.authorize
    return function(action)
      local decision = authorize(action)
      if type(decision) == "boolean" then return { allowed = decision } end
      return decision
    end
  end
  return nil
end

function M.run(document, bindings, options, report)
  options = options or {}
  bindings = bindings or {}
  local agent_spec = document.agent
  local installed_contract = options.installed_contract or options.installedContract or "0.4.0"
  if document.contractVersion ~= installed_contract then
    return nil, diag("semantics", "CONFIG_CONTRACT_UNSUPPORTED", { "contractVersion" },
      "execution contract is not supported by this implementation")
  end

  local requirements = agent_spec.requirements or {}
  for _, requirement in ipairs(requirements) do
    if not M.supports_capability(bindings, requirement) then
      return nil, diag("semantics", "CONFIG_CAPABILITY_UNSUPPORTED", { "agent", "requirements" },
        "mandatory capability is not supported by the selected implementation")
    end
  end

  local mcp_plans = {}
  for index, server in ipairs(document.mcpServers or {}) do
    local plan, failure, skipped = resolve_mcp_server(server, index, bindings)
    if failure then return nil, failure end
    if skipped then
      report.skipped_mcp_servers[#report.skipped_mcp_servers + 1] = server.id
    else
      mcp_plans[#mcp_plans + 1] = plan
      report.mcp_servers[#report.mcp_servers + 1] = server.id
    end
  end

  local limit = (agent_spec.limits and agent_spec.limits.maxSteps) or 8
  local ceiling = options.max_steps_ceiling
  if ceiling == nil then ceiling = options.maxStepsCeiling end
  if ceiling ~= nil then
    if type(ceiling) ~= "number" or math.type(ceiling) ~= "integer" or ceiling < 1
        or ceiling > M.MAX_PORTABLE_INT then
      return nil, diag("semantics", "CONFIG_HOST_LIMIT_INVALID", { "agent", "limits", "maxSteps" },
        "host ceiling is outside the supported range")
    end
    if limit > ceiling then
      return nil, diag("semantics", "CONFIG_LIMIT_EXCEEDS_CEILING", { "agent", "limits", "maxSteps" },
        "maxSteps exceeds the host ceiling")
    end
  end

  local ext_info, ext_failure = preflight_extensions(document, bindings, report)
  if ext_failure then return nil, ext_failure end

  local tools = {}
  local declared_names = {}
  for _, item in ipairs(agent_spec.tools or {}) do
    local tool = nil
    local tok = false
    if type(bindings.tool) == "function" then
      tok, tool = pcall(bindings.tool, item.name, item.binding)
    end
    if not tok or type(tool) ~= "table" or tool.name ~= item.name or type(tool.invoke) ~= "function" then
      return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED", { "agent", "tools" },
        "declared tool binding is not supplied by the host")
    end
    tools[#tools + 1] = freeze_tool(tool)
    declared_names[#declared_names + 1] = item.name
  end

  local policy_spec = agent_spec.governance.policy
  local policy = nil
  if type(policy_spec) == "table" and policy_spec.mode == "required" then
    local policy_raw, pok = nil, false
    if type(bindings.policy) == "function" then
      pok, policy_raw = pcall(bindings.policy, policy_spec.binding)
    elseif type(bindings.policies) == "table" then
      pok, policy_raw = true, bindings.policies[policy_spec.binding]
    end
    policy = pok and normalize_policy(policy_raw) or nil
    if not policy then
      return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED",
        { "agent", "governance", "policy" }, "policy binding is not supplied by the host")
    end
  end

  local model_spec = agent_spec.model
  local model = nil
  local model_ok = false
  local credentials = model_spec.credentials
  local hints = {
    base_url = model_spec.baseUrl,
    baseUrl = model_spec.baseUrl,
    timeout_ms = model_spec.timeoutMs,
    timeoutMs = model_spec.timeoutMs,
    credential_env = credentials and credentials.apiKeyEnv or nil,
  }
  if type(bindings.model_with_hints) == "function" then
    model_ok, model = pcall(bindings.model_with_hints, model_spec.adapter, model_spec.model, hints)
  elseif type(bindings.model) == "function" then
    model_ok, model = pcall(bindings.model, model_spec.adapter, model_spec.model, hints)
  end
  if not model_ok or type(model) ~= "table" or type(model.generate) ~= "function" then
    return nil, diag("binding", "CONFIG_BINDING_UNRESOLVED", { "agent", "model" },
      "model binding is not supplied by the host")
  end

  local scope = agent_spec.governance.toolScope
  local allowed_tools = {}
  if scope.mode == "named" then
    for _, name in ipairs(scope.names or {}) do allowed_tools[#allowed_tools + 1] = name end
  elseif scope.mode == "all-registered" then
    for _, name in ipairs(declared_names) do allowed_tools[#allowed_tools + 1] = name end
  end

  local registry = agent.tool_registry()
  for _, tool in ipairs(tools) do
    agent.register_tool(registry, tool)
  end

  return {
    model = model,
    tools = tools,
    registry = registry,
    policy = policy,
    allowed_tools = allowed_tools,
    allow_no_policy = type(policy_spec) == "table" and policy_spec.mode == "none",
    max_steps = limit,
    mcp_plans = mcp_plans,
    extensions = ext_info and ext_info.plans or {},
    installer = ext_info and ext_info.installer or nil,
  }, nil
end

return M
