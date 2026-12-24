package.path = table.concat({
  "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", "./?/init.lua", package.path,
}, ";")

local support = require("tests.contract04_support")
local config = require("praxo.contract04.config")
local legacy = require("tool.portable_config")
local spec = require("praxo.spec")
local candidate = require("praxo.candidate")
local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")

local check = support.check
local prop_dir = support.find_file("spec/proposals/portable-config/v1.schema.json"):gsub("v1%.schema%.json$", "")
local manifest_path = support.find_file("spec/proposals/0.4.0/config-manifest.json")
local manifest = support.read_json(manifest_path)

local function legacy_bindings()
  return {
    model = function(_adapter, _name)
      return { generate = function() return { message = { role = "assistant", content = "done", tool_calls = {} }, usage = {} } end }
    end,
    tool = function(name, _binding)
      return { name = name, invoke = function(args) return args end }
    end,
    policy = function(_binding) return function(_action) return { allowed = true } end end,
    supports_capability = function(_id) return true end,
    supports_extension = function(_id) return true end,
    extension = function(_id, _config) return true end,
    mcp_server = function(id, binding)
      return { id = id, binding = binding, capabilities = { "tools.list", "tools.call" } }
    end,
  }
end

local function diag_summary(diagnostics)
  local out = {}
  for _, d in ipairs(diagnostics) do out[#out + 1] = d.stage .. "/" .. d.code end
  return out
end

local function test_manifest_40()
  check(manifest.targetSpecVersion == "0.4.0", "manifest target spec version")
  check(#manifest.cases == 40, "manifest must have 40 cases, got " .. #manifest.cases)
  local covered = {}
  for _, case in ipairs(manifest.cases) do
    covered[case.source] = (covered[case.source] or 0) + 1
  end
  check(covered["fixtures/manifest.json"] == 32, "fixture manifest source count")
  check(covered["fixtures/mcp-manifest.json"] == 6, "mcp manifest source count")
  check(covered["strict-numeric/manifest.json"] == 2, "strict numeric source count")

  for _, case in ipairs(manifest.cases) do
    local label = case.source .. "/" .. case.file
    local raw = support.to_04_json(prop_dir .. case.file)
    local allow = case.hostAllowNoPolicy == true
    local vdiags = config.validate(raw, { host_allow_no_policy = allow })
    check((#vdiags == 0) == case.valid, "validate valid mismatch for " .. label)

    local doc = config.parse_document(raw)
    local bindings, state = support.full_bindings(doc)
    local handle, report, diagnostics = config.assemble(raw, bindings, { host_allow_no_policy = allow })
    if case.valid then
      check(handle ~= nil and #diagnostics == 0,
        "valid case rejected: " .. label .. " " .. table.concat(diag_summary(diagnostics or {}), ","))
      check(handle.revision == report.revision and #handle.revision == 64, "revision digest " .. label)
      local rok, result = pcall(handle.run, handle, support.session("manifest"), "go")
      check(rok and result.output == "configured",
        "assembled agent run output " .. label .. " " .. tostring(rok and result or result))
      check(handle:release() ~= nil, "release diagnostics table")
      if report.release then
        local again = report.release()
        check(#again == 0, "release should be clean")
      end
    else
      check(handle == nil and #diagnostics > 0, "invalid case accepted: " .. label)
      local got = support.codes_set(diagnostics)
      for _, expected in ipairs(case.expect) do
        check(got[expected.stage .. "/" .. expected.code] == true,
          "missing " .. expected.stage .. "/" .. expected.code .. " for " .. label)
      end
      local first = diagnostics[1]
      if case.expect[1] and case.expect[1].stage == "parse" then
        check(first.stage == "parse" and first.code == case.expect[1].code,
          "parse stage primary diagnostic for " .. label)
        check(state.model_factory_calls == 0 and state.opens == 0, "parse failure had side effects")
      end
      if first and first.stage == "schema" then
        check(state.model_factory_calls == 0 and state.opens == 0, "schema failure had side effects")
      end
    end
  end
end

local function test_strict_parser_and_negatives()
  local raw = support.to_04_json(prop_dir .. "example.catalog-read.json")
  local function expect_code(text, code)
    local doc, diags = config.load_document(text)
    check(doc == nil, "expected parse failure " .. code)
    check(diags[1].stage == "parse" and diags[1].code == code,
      "expected " .. code .. " got " .. tostring(diags[1] and diags[1].code))
  end

  expect_code('{"a":{"k":1,"k":2},"agent":{}}', "CONFIG_JSON_DUPLICATE_KEY")
  expect_code('{"a":"\\u0061","a":"b"}', "CONFIG_JSON_DUPLICATE_KEY")
  expect_code('{"a":1} trailing', "CONFIG_JSON_TRAILING")
  local ws_doc = config.load_document('{"a":1}   \n\t')
  check(ws_doc ~= nil and ws_doc.a == 1, "trailing whitespace must be allowed by JSON parser")
  expect_code('{"a":NaN}', "CONFIG_JSON_INVALID")
  expect_code('{"a":Infinity}', "CONFIG_JSON_INVALID")
  expect_code('{"a":-Infinity}', "CONFIG_JSON_INVALID")
  expect_code('{"extensions":[{"id":"x","config":{"v":1e999}}]}', "CONFIG_JSON_INVALID")
  expect_code('{"extensions":[{"id":"x","config":{"v":-1e999}}]}', "CONFIG_JSON_INVALID")
  expect_code('{"a":01}', "CONFIG_JSON_INVALID")
  expect_code('{"a":0x10}', "CONFIG_JSON_INVALID")
  expect_code('{"a":1,}', "CONFIG_JSON_INVALID")
  expect_code('{"a":"\\ud800"}', "CONFIG_JSON_INVALID")
  expect_code('{"a":"\\udc00"}', "CONFIG_JSON_INVALID")
  expect_code('{"a":"' .. string.char(0xC0, 0xAF) .. '"}', "CONFIG_JSON_INVALID_UTF8")
  expect_code(string.rep(" ", 1048577), "CONFIG_JSON_TOO_LARGE")
  expect_code('[]', "CONFIG_JSON_NOT_OBJECT")
  expect_code('', "CONFIG_JSON_INVALID")
  expect_code('{"a":}', "CONFIG_JSON_INVALID")
  check(config.validate('{}', {}).length ~= 0 or #config.validate('{}', {}) > 0, "empty object fails schema")

  local function schema_bad(field_json)
    local text, count = support.replace_literal(raw, '"maxSteps": 8', field_json)
    check(count > 0, "maxSteps field not found in catalog fixture")
    local diags = config.validate(text, {})
    check(support.has_diag(diags, "schema", "CONFIG_SCHEMA_INVALID"),
      "expected schema rejection for " .. field_json)
  end
  schema_bad('"maxSteps": true')
  schema_bad('"maxSteps": "4"')
  schema_bad('"maxSteps": 1.5')
  schema_bad('"maxSteps": 0')
  schema_bad('"maxSteps": 2147483648')

  local mcp_raw = support.to_04_json(prop_dir .. "valid/with-mcp-servers.json")
  local mcp_doc = js.parse(mcp_raw)
  mcp_doc.mcpServers[1].id = "catalog.v1"
  local mcp_bindings, mcp_state = support.full_bindings(mcp_doc)
  local mcp_handle, _, mcp_diags = config.assemble(json.encode(mcp_doc), mcp_bindings, {})
  check(mcp_handle ~= nil and #mcp_diags == 0, "schema-valid MCP id catalog.v1 rejected")
  mcp_handle:release()
  mcp_doc.extensions = json.array({ { id = "catalog.v1", required = false } })
  local ext_bindings = support.full_bindings(mcp_doc)
  local ext_handle, _, ext_diags = config.assemble(json.encode(mcp_doc), ext_bindings, {})
  check(ext_handle == nil and support.has_diag(ext_diags, "schema", "CONFIG_SCHEMA_INVALID"),
    "extension id grammar was widened")
  check(mcp_state ~= nil and mcp_raw ~= nil, "state kept")
end

local function test_legacy_isolation()
  check(spec.version == "0.4.0", "active spec version must be 0.4.0")
  check(config.SUPPORTED_CONTRACT == "0.4.0", "0.4.0 loader SUPPORTED_CONTRACT")
  check(legacy.SUPPORTED_CONTRACT == "0.3.0", "legacy loader SUPPORTED_CONTRACT")
  check(candidate.TARGET_SPEC_VERSION == "0.3.0" and candidate.RELEASED_SPEC_VERSION == "0.3.0",
    "legacy candidate spec constants")

  local legacy_raw = support.read_file(prop_dir .. "example.catalog-read.json")
  local loaded = legacy.load(legacy_raw, legacy_bindings(), {})
  check(loaded ~= nil and loaded.options ~= nil, "legacy 0.3.0 doc must load on legacy loader")

  local upgraded = support.to_04_json(prop_dir .. "example.catalog-read.json")
  local ok, err = pcall(legacy.load, upgraded, legacy_bindings(), {})
  check(not ok and type(err) == "table", "legacy loader accepted 0.4.0 document")
  local has_contract = false
  for _, d in ipairs(err.diagnostics or {}) do
    if d.code == "CONFIG_CONTRACT_UNSUPPORTED" and d.stage == "semantics" then has_contract = true end
  end
  check(has_contract, "legacy loader contract rejection code")

  local doc = js.parse(upgraded)
  local handle03, _, diags03 = config.assemble(legacy_raw, support.full_bindings(js.parse(legacy_raw)), {})
  check(handle03 == nil and support.has_diag(diags03, "semantics", "CONFIG_CONTRACT_UNSUPPORTED"),
    "0.4.0 loader accepted legacy 0.3.0 document")
  check(support.full_bindings(doc) ~= nil, "bindings builder")
end

local function test_mcp_scenarios()
  local mcp_doc = js.parse(support.to_04_json(prop_dir .. "valid/with-mcp-servers.json"))
  local cfg_path = support.find_file("spec/proposals/0.4.0/configuration.json")
  local fixture = support.read_json(cfg_path)
  check(fixture.targetSpecVersion == "0.4.0" and #fixture.cases == 8, "8 MCP scenarios expected")

  for _, case in ipairs(fixture.cases) do
    local document = js.deep_copy(fixture.document)
    local server = document.mcpServers[1]
    if case.required ~= nil then server.required = case.required end
    if case.inlineCommand ~= nil then server.command = case.inlineCommand end

    local state = support.new_state()
    local bindings, bstate = support.full_bindings(document, state)
    bstate.model_factory_calls = 0
    local capabilities = case.hostCapabilities or { "final-tool-reauthorization" }
    local cap_set = {}
    for _, capability in ipairs(capabilities) do cap_set[capability] = true end
    bindings.supports_capability = function(id) return cap_set[id] == true end
    bstate.caps = cap_set

    local mode = case.bindings
    bindings.mcp_planner = function(_id, _binding)
      if mode == "absent" then return nil end
      local binding = js.deep_copy(fixture.binding)
      if mode == "mismatched" then binding.binding = "mcp.other.v1"
      elseif mode == "missing-capability" then binding.capabilities = { "tools.list" }
      elseif mode ~= "matching" then error("unknown scenario " .. mode) end
      return binding
    end

    local raw = json.encode(document)
    local handle, report, diags = config.assemble(raw, bindings, {
      installed_contract = case.installedContract or "0.4.0",
    })
    local decision = "accepted"
    if handle == nil then
      local first_code = diags[1] and diags[1].code or ""
      local map = {
        CONFIG_CONTRACT_UNSUPPORTED = "contract-denied",
        CONFIG_CAPABILITY_UNSUPPORTED = "capability-denied",
        CONFIG_BINDING_UNRESOLVED = "binding-denied",
        CONFIG_SCHEMA_INVALID = "schema-denied",
      }
      decision = map[first_code] or ("unexpected:" .. first_code)
    end
    local skipped = report.skipped_mcp_servers or {}
    check(decision == case.expect.decision, case.id .. " decision got " .. decision)
    check(json.equals(skipped, case.expect.skipped),
      case.id .. " skipped mismatch: got " .. json.encode(skipped))
    check(state.model_calls == 0, "model ran during assembly")

    if decision == "accepted" then
      check(handle ~= nil, "accepted without handle")
      local result = handle:run(support.session(case.id), "run")
      check(result.output == "configured" and state.model_calls == 1, "native accepted run")
      handle:release()
    else
      check(handle == nil and state.model_factory_calls == 0 and state.opens == 0,
        "rejected candidate resolved model or opened transport")
      check(report.release == nil, "preflight rejection should not own resources")
    end
  end

  local mcp_doc = js.parse(support.to_04_json(prop_dir .. "valid/with-mcp-servers.json"))
  mcp_doc.mcpServers[1].required = false
  for _, scenario in ipairs({ "absent", "resolver-error", "absent-with-value", "identity", "binding", "capability", "valid" }) do
    local state = support.new_state()
    local bindings = support.full_bindings(mcp_doc, state)
    local base_instance = { id = mcp_doc.mcpServers[1].id, binding = mcp_doc.mcpServers[1].binding,
      capabilities = { "tools.list", "tools.call" } }
    bindings.mcp_planner = function()
      if scenario == "absent" then return nil end
      if scenario == "resolver-error" then error("resolver failed") end
      local inst = js.deep_copy(base_instance)
      if scenario == "absent-with-value" then return { binding = inst, open = function() error("no") end }, "absent" end
      if scenario == "identity" then inst.id = "wrong" end
      if scenario == "binding" then inst.binding = "wrong" end
      if scenario == "capability" then inst.capabilities = { "tools.list" } end
      return inst
    end
    local handle, report, diags = config.assemble(json.encode(mcp_doc), bindings, {})
    if scenario == "absent" or scenario == "valid" then
      check(handle ~= nil and #diags == 0, "optional scenario should accept: " .. scenario)
      check((#report.skipped_mcp_servers == 1) == (scenario == "absent"), "skip count " .. scenario)
      handle:release()
    else
      check(handle == nil and support.has_diag(diags, "binding", "CONFIG_BINDING_UNRESOLVED"),
        "optional present problem must reject: " .. scenario)
      check(state.model_factory_calls == 0 and state.opens == 0, "optional mismatch model calls")
    end
  end
end

local function test_limits_and_overflow_before_bindings()
  local base = '{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",'
    .. '"agent":{"model":{"adapter":"reference","model":"fixture"},'
    .. '"governance":{"policy":{"mode":"none"},"toolScope":{"mode":"none"}}}}'
  local state = support.new_state()
  local doc = js.parse(base)
  local bindings = support.full_bindings(doc, state)
  local handle, _, diags = config.assemble(base, bindings, { host_allow_no_policy = true, max_steps_ceiling = 4 })
  check(handle == nil and support.has_diag(diags, "semantics", "CONFIG_LIMIT_EXCEEDS_CEILING"),
    "default maxSteps ceiling rejection")
  check(state.model_factory_calls == 0 and state.opens == 0, "ceiling failure side effects")

  local handle_ok, _, diags_ok = config.assemble(base, support.full_bindings(doc), { host_allow_no_policy = true })
  check(handle_ok ~= nil and #diags_ok == 0, "no-policy with host opt-in accepted")
  handle_ok:release()

  local denied, _, denied_diags = config.assemble(base, support.full_bindings(doc), {})
  check(denied == nil and support.has_diag(denied_diags, "semantics", "CONFIG_POLICY_NOT_PERMITTED"),
    "no-policy without host opt-in rejected")

  for _, bad in ipairs({ -1, 0, "4", 1.5 }) do
    local h, _, d = config.assemble(base, support.full_bindings(doc), { host_allow_no_policy = true, max_steps_ceiling = bad })
    check(h == nil and support.has_diag(d, "semantics", "CONFIG_HOST_LIMIT_INVALID"),
      "invalid host ceiling accepted: " .. tostring(bad))
  end

  local catalog_raw = support.to_04_json(prop_dir .. "example.catalog-read.json")
  local body = catalog_raw:match("^%s*(.*)$")
  local overflow = '{"extensions":[{"id":"example.numeric.v1","required":false,"config":{"nested":[1e999]}}],'
    .. body:sub(2)
  local st = support.new_state()
  local hb, _, db = config.assemble(overflow, support.full_bindings(js.parse(catalog_raw), st), {})
  check(hb == nil and support.has_diag(db, "parse", "CONFIG_JSON_INVALID"), "nested overflow rejected")
  check(st.model_factory_calls == 0, "nested overflow reached model factory")

  for _, timeout in ipairs({ "0", "-1", "bad" }) do
    local opts = { host_allow_no_policy = true, [timeout == "0" and "open_timeout" or "cleanup_timeout"] = tonumber(timeout) }
    if timeout == "bad" then opts.open_timeout = "bad" end
    local h, _, d = config.assemble(catalog_raw, support.full_bindings(js.parse(catalog_raw)), opts)
    check(h == nil and #d > 0 and d[1].code == "CONFIG_BINDING_UNRESOLVED", "invalid timeout bound rejected")
  end
end

test_manifest_40()
test_strict_parser_and_negatives()
test_legacy_isolation()
test_mcp_scenarios()
test_limits_and_overflow_before_bindings()
print("lua contract04 config tests passed")
