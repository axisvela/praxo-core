local agent = require("praxo.agent")
local candidate = require("praxo.candidate")
local js = require("praxo.contract04.json_strict")
local sha256 = require("praxo.contract04.sha256")
local lifecycle = require("praxo.contract04.lifecycle")
local config_validate = require("praxo.contract04.config_validate")
local preflight = require("praxo.contract04.config_preflight")

local M = {}

M.CONTRACT_VERSION = "0.4.0"
M.SUPPORTED_CONTRACT = "0.4.0"
M.CLEANUP_FAILED = lifecycle.CLEANUP_FAILED
M.CLEANUP_INCOMPLETE = lifecycle.CLEANUP_INCOMPLETE

local function new_report()
  local report = {
    extensions = {},
    skipped_extensions = {},
    mcp_servers = {},
    skipped_mcp_servers = {},
  }
  report.Extensions = report.extensions
  report.SkippedExtensions = report.skipped_extensions
  report.SkippedMcpServers = report.skipped_mcp_servers
  report.mcpServers = report.mcp_servers
  report.skippedMcpServers = report.skipped_mcp_servers
  return report
end

local function join_diags(primary_list, secondary_list)
  local out = {}
  for _, item in ipairs(primary_list or {}) do out[#out + 1] = item end
  for _, item in ipairs(secondary_list or {}) do out[#out + 1] = item end
  return out
end

local function copy_list(list)
  local out = {}
  for index = 1, #list do out[index] = list[index] end
  return out
end

M.validate = config_validate.validate
M.validate_document = config_validate.validate_document
M.semantic_diagnostics = config_validate.semantic_diagnostics
M.load_schema = config_validate.load_schema

function M.load_document(data)
  return config_validate.parse_document(data)
end
M.parse_document = config_validate.parse_document

local function normalize_options(options, max_steps_ceiling)
  if type(options) == "boolean" then
    options = { host_allow_no_policy = options }
  elseif type(options) ~= "table" then
    options = {}
  end
  if max_steps_ceiling ~= nil and options.max_steps_ceiling == nil then
    options.max_steps_ceiling = max_steps_ceiling
  end
  return options
end

function M.assemble(data, bindings, options, max_steps_ceiling)
  local opts = normalize_options(options, max_steps_ceiling)
  local report = new_report()
  local lifetime, bound_err = lifecycle.new(opts)
  if not lifetime then
    return nil, report, { preflight.diag("binding", "CONFIG_BINDING_UNRESOLVED", {},
      "candidate preparation bounds are unavailable") }
  end
  if bound_err then
    return nil, report, { preflight.diag("binding", "CONFIG_BINDING_UNRESOLVED", {},
      "candidate preparation context is unavailable") }
  end
  if lifetime:is_cancelled() then
    lifetime:attach(report)
    return nil, report, { preflight.diag("binding", "CONFIG_BINDING_UNRESOLVED", {},
      "candidate preparation was canceled") }
  end

  local document, parse_diags = config_validate.parse_document(data)
  if not document then
    lifetime:attach(report)
    return nil, report, parse_diags
  end
  local allow_no_policy = opts.host_allow_no_policy == true or opts.allow_no_policy == true
  local diagnostics = config_validate.validate_document(document, {
    host_allow_no_policy = allow_no_policy,
    schema = opts.schema,
    schema_path = opts.schema_path,
  })
  if #diagnostics > 0 then
    lifetime:attach(report)
    return nil, report, diagnostics
  end

  local revision = sha256.hex(data)
  report.revision = revision
  report.Revision = revision
  report.target_spec_version = M.CONTRACT_VERSION
  report.definition_digest = sha256.hex(require("praxo.json").encode(document))

  local plan, preflight_failure = preflight.run(document, bindings, opts, report)
  if not plan then
    lifetime:attach(report)
    return nil, report, { preflight_failure }
  end

  local function build_options()
    local registry = agent.tool_registry()
    local bound = {}
    local specs = {}
    for _, tool in ipairs(plan.tools) do
      agent.register_tool(registry, tool)
      bound[tool.name] = tool
      specs[tool.name] = {
        name = tool.name,
        description = tool.description,
        parameters = js.deep_copy(tool.parameters),
        risk = tool.risk,
      }
    end
    local run_opts = candidate.options(plan.model)
    run_opts.tools = registry
    run_opts.policy = plan.policy
    run_opts.allowed_tools = copy_list(plan.allowed_tools)
    run_opts.allow_all_tools = false
    run_opts.allow_no_policy = plan.allow_no_policy
    run_opts.max_steps = plan.max_steps
    run_opts._praxo_assembly_tools = { tools = bound, specs = specs }
    run_opts.revision = revision
    return run_opts
  end

  for _, mcp_plan in ipairs(plan.mcp_plans) do
    if mcp_plan.open ~= nil then
      local ok, open_failure = lifetime:open_transport(mcp_plan.path, mcp_plan.open, opts.open_timeout)
      if not ok then
        lifetime:attach(report)
        local cleanup_diags = lifetime:release()
        return nil, report, join_diags({ open_failure }, cleanup_diags)
      end
    end
  end

  local installer = plan.installer
  for _, entry in ipairs(plan.extensions) do
    local function fail_extension(message)
      lifetime:attach(report)
      local cleanup_diags = lifetime:release()
      return nil, report, join_diags({
        preflight.diag("binding", "CONFIG_EXTENSION_UNRESOLVED", { "extensions" }, message),
      }, cleanup_diags)
    end

    if lifetime:is_cancelled() then
      return fail_extension("candidate preparation was canceled")
    end
    local r_status, r1, r2 = lifecycle.bounded_call(
      lifetime, installer.install, { entry.plan }, opts.open_timeout)
    local installed, install_err = nil, nil
    if r_status == "ok" then
      installed, install_err = r1, r2
    else
      if r1 ~= nil and type(r1) ~= "string" then installed = r1 end
      install_err = r1 or r_status
    end
    if installed ~= nil and type(installer.cleanup) == "function" then
      local owned = installed
      lifetime:own({ "extensions" }, function(ctx)
        return installer.cleanup(owned, ctx)
      end)
    end
    if install_err ~= nil or r_status ~= "ok" or installed == nil then
      return fail_extension("extension installation is not supplied by the host")
    end

    local a_status, a1 = lifecycle.bounded_call(
      lifetime, installer.activate, { installed }, opts.open_timeout)
    if a_status ~= "ok" or a1 == false then
      return fail_extension("extension activation is not supplied by the host")
    end
    report.extensions[#report.extensions + 1] = entry.plan.id
  end

  if lifetime:is_cancelled() then
    lifetime:attach(report)
    local cleanup_diags = lifetime:release()
    return nil, report, join_diags({
      preflight.diag("binding", "CONFIG_BINDING_UNRESOLVED", {}, "candidate preparation was canceled"),
    }, cleanup_diags)
  end

  lifetime:attach(report)
  local handle = {
    options = build_options(),
    report = report,
    revision = revision,
    definition_digest = report.definition_digest,
    lifetime = lifetime,
  }

  local function run_fn(a, b, c)
    local session, prompt
    if a == handle then session, prompt = b, c else session, prompt = a, b end
    return candidate.run(build_options(), session, prompt)
  end
  handle.run = run_fn
  handle.release = function() return lifetime:release() end
  handle.release_context = handle.release
  return handle, report, {}
end

function M.load(data, bindings, options, max_steps_ceiling)
  local handle, report, diagnostics = M.assemble(data, bindings, options, max_steps_ceiling)
  if not handle then
    error({ diagnostics = diagnostics, report = report }, 0)
  end
  return handle
end

return M
