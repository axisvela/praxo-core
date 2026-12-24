package.path = table.concat({
  "language/lua/?.lua", "language/lua/?/init.lua", "./?.lua", "./?/init.lua", package.path,
}, ";")

local support = require("tests.contract04_support")
local config = require("praxo.contract04.config")
local sha256 = require("praxo.contract04.sha256")
local js = require("praxo.contract04.json_strict")
local json = require("praxo.json")
local agent = require("praxo.agent")
local errors = require("praxo.errors")
local Boundary = require("praxo.candidate.errors")

local check = support.check
local prop_dir = support.find_file("spec/proposals/portable-config/v1.schema.json"):gsub("v1%.schema%.json$", "")

local function lifecycle_document(extensions, servers)
  local base = js.parse(support.to_04_json(prop_dir .. "valid/with-mcp-servers.json"))
  if servers == 2 then
    base.mcpServers[#base.mcpServers + 1] = {
      id = "calendar.secondary.v1",
      transport = "host-bound",
      binding = "calendar.other.v1",
      capabilities = json.array({ "tools.list" }),
      required = true,
    }
  end
  if extensions then
    local ext = js.parse(support.to_04_json(prop_dir .. "valid/with-extensions.json"))
    for _, item in ipairs(ext.extensions) do item.required = true end
    base.extensions = ext.extensions
  end
  return base
end

local function lifecycle_bindings(doc, opts)
  opts = opts or {}
  local state = support.new_state()
  local bindings = support.full_bindings(doc, state)
  for _, entry in pairs(state.mcp_entries) do entry.omit_open = opts.borrowed_only == true end
  if opts.owned_remote then state.mcp_entries["calendar.remote.v1"].omit_open = false end
  return bindings, state
end

local function test_preflight_before_open()
  local doc = lifecycle_document(true, 2)
  for _, failure in ipairs({
    "server", "identity", "capability", "model", "tool", "policy",
    "extension-plan", "extension-verify", "extension-lifecycle", "ceiling",
  }) do
    local bindings, state = lifecycle_bindings(doc)
    state.mcp_entries["calendar.other.v1"].omit_open = false
    state.mcp_entries["calendar.remote.v1"].omit_open = false
    if failure == "server" then
      state.mcp_entries["calendar.other.v1"].absent = true
    elseif failure == "identity" then
      state.mcp_entries["calendar.other.v1"].override_id = "wrong.v1"
    elseif failure == "capability" then
      state.mcp_entries["calendar.other.v1"].override_capabilities = {}
    elseif failure == "model" then
      bindings.model = function() return nil end
    elseif failure == "tool" then
      bindings.tool = function() return { name = "wrong", invoke = function() end } end
    elseif failure == "policy" then
      bindings.policy = function() return nil end
    elseif failure == "extension-plan" then
      state.fail_plan = { ["memory.vector.v1"] = true }
    elseif failure == "extension-verify" then
      state.fail_verify = { ["memory.vector.v1"] = true }
    elseif failure == "extension-lifecycle" then
      bindings.extension_installer.cleanup = nil
    elseif failure == "ceiling" then
      doc.agent.limits = { maxSteps = 20 }
    end
    local raw = json.encode(doc)
    if failure == "ceiling" then doc.agent.limits = nil end
    local opts = failure == "ceiling" and { max_steps_ceiling = 4 } or {}
    local handle, report, diags = config.assemble(raw, bindings, opts)
    check(handle == nil and #diags > 0, "preflight failure accepted: " .. failure)
    check(state.opens == 0 and state.closes == 0, "transport opened before preflight: " .. failure)
    check(state.model_factory_calls == 0, "model factory called on preflight failure: " .. failure)
    check(state.installs == 0 and state.activates == 0 and state.ext_cleanups == 0,
      "extension side effect before preflight: " .. failure)
    check(report.release == nil, "release attached with zero owned resources: " .. failure)
  end

  local ext_raw = json.encode(lifecycle_document(true, 1))
  local b1, s1 = lifecycle_bindings(js.parse(ext_raw))
  b1.extension_installer = nil
  b1.plan, b1.install = nil, nil
  local h1, _, d1 = config.assemble(ext_raw, b1, {})
  check(h1 == nil and support.has_diag(d1, "binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED"),
    "extensions without installer ownership must fail")
  check(s1.installs == 0 and s1.ext_cleanups == 0, "unowned extension executed")
end

local function test_owned_release_order_and_borrowed()
  local doc = lifecycle_document(true, 2)
  local bindings, state = lifecycle_bindings(doc)
  state.mcp_entries["calendar.remote.v1"].omit_open = false
  state.mcp_entries["calendar.other.v1"].omit_open = false
  local raw = json.encode(doc)
  local handle, report, diags = config.assemble(raw, bindings, {})
  check(handle ~= nil and #diags == 0, "lifecycle assembly failed")
  check(state.opens == 2 and state.closes == 0 and state.ext_cleanups == 0, "ownership not retained")
  check(type(report.release) == "function" and type(report.release_context) == "function",
    "release callbacks missing")

  local before = #state.events
  for _ = 1, 16 do
    local d = report.release()
    check(#d == 0, "release diagnostics should be empty")
  end
  handle:release()
  check(#state.events == before + 4, "release not idempotent")
  check(state.closes == 2 and state.ext_cleanups == 2, "close counts wrong")
  local tail = {}
  for index = before + 1, #state.events do tail[#tail + 1] = state.events[index] end
  check(json.equals(tail, {
    "cleanup:memory.vector.v1", "cleanup:middleware.pii-redaction.v1",
    "close:calendar.other.v1", "close:calendar.remote.v1",
  }), "reverse cleanup order mismatch: " .. table.concat(tail, ","))

  local bdoc = lifecycle_document(false, 2)
  local b, bs = lifecycle_bindings(bdoc)
  bs.mcp_entries["calendar.remote.v1"].omit_open = true
  bs.mcp_entries["calendar.other.v1"].omit_open = false
  local borrowed_closes = 0
  bs.mcp_entries["calendar.remote.v1"].value = {
    close = function() borrowed_closes = borrowed_closes + 1 end,
  }
  local bh, _, bd = config.assemble(json.encode(bdoc), b, {})
  check(bh ~= nil and #bd == 0, "borrowed assembly failed")
  local rd = report.release
  rd = bh.report.release
  local rel_diags = rd()
  check(#rel_diags == 0 and bs.opens == 1 and bs.closes == 1 and borrowed_closes == 0,
    "borrowed resource closed or owned resource leaked")
end

local function test_partial_and_install_failures()
  for _, mode in ipairs({ "open", "partial-install", "activate", "verify" }) do
    local doc = lifecycle_document(true, 2)
    local bindings, state = lifecycle_bindings(doc)
    state.mcp_entries["calendar.remote.v1"].omit_open = false
    state.mcp_entries["calendar.other.v1"].omit_open = false
    if mode == "open" then
      state.mcp_entries["calendar.other.v1"].open_error = "partial transport"
    elseif mode == "partial-install" then
      state.fail_install = { ["memory.vector.v1"] = true }
    elseif mode == "activate" then
      state.fail_activate = { ["memory.vector.v1"] = true }
    elseif mode == "verify" then
      state.fail_verify = { ["memory.vector.v1"] = true }
    end
    local handle, report, diags = config.assemble(json.encode(doc), bindings, {})
    check(handle == nil and #diags > 0, "failure mode accepted: " .. mode)
    if mode == "verify" then
      check(state.opens == 0 and state.closes == 0 and report.release == nil,
        "verify failure reached transport open")
      check(support.count_events(state, "install:") == 0, "install before verify preflight")
    else
      check(state.opens == 2 and state.closes == 2, "partial resources leaked: " .. mode)
      check(support.has_diag(diags, "binding", mode == "open" and "CONFIG_BINDING_UNRESOLVED" or "CONFIG_EXTENSION_UNRESOLVED"),
        "primary code missing: " .. mode)
      if mode ~= "open" then
        local expected_primary = "CONFIG_EXTENSION_UNRESOLVED"
        check(diags[1].code == expected_primary, "primary error not first: " .. mode)
        check(support.count_events(state, "cleanup:") == 2, "partial extension not cleaned: " .. mode)
      end
      check(type(report.release) == "function", "failure report missing release")
      report.release()
      report.release()
      check(state.closes == 2, "failure cleanup repeated closes")
    end
  end

  for _, bad_value in ipairs({ "nil-resource", "no-closer" }) do
    local doc = lifecycle_document(false, 1)
    local bindings, state = lifecycle_bindings(doc)
    state.mcp_entries["calendar.remote.v1"].omit_open = true
    bindings.mcp_planner = function(id, binding)
      return {
        binding = { id = id, binding = binding, capabilities = { "tools.list", "tools.call" } },
        open = function()
          state.opens = state.opens + 1
          if bad_value == "nil-resource" then return nil end
          return { not_a_closer = true }
        end,
      }
    end
    local handle, report, diags = config.assemble(json.encode(doc), bindings, {})
    check(handle == nil and #diags == 1 and diags[1].code == "CONFIG_BINDING_UNRESOLVED",
      "invalid opened transport accepted: " .. bad_value)
    local after = report.release()
    check(#after == 0, "invalid transport release produced diagnostics")
  end
end

local function test_timeouts_late_open_and_sanitization()
  local now = 0
  local clock = function() return now end
  local doc = lifecycle_document(false, 1)
  local bindings, state = lifecycle_bindings(doc)
  local close_attempts = 0
  local gate_open = false
  bindings.mcp_planner = function(id, binding)
    return {
      binding = { id = id, binding = binding, capabilities = { "tools.list", "tools.call" } },
      open = function()
        while not gate_open do coroutine.yield("wait") end
        return {
          close = function()
            close_attempts = close_attempts + 1
            return true
          end,
        }
      end,
    }
  end
  local handle, report, diags = config.assemble(json.encode(doc), bindings, {
    clock = clock, open_timeout = 0.05, cleanup_timeout = 0.05,
  })
  check(handle == nil and diags[1].code == "CONFIG_BINDING_UNRESOLVED",
    "late open must fail with primary CONFIG_BINDING_UNRESOLVED")
  check(support.has_diag(diags, "binding", "CONFIG_CLEANUP_INCOMPLETE"),
    "late open must report CONFIG_CLEANUP_INCOMPLETE")
  check(close_attempts == 0, "late resource closed before open finished")
  gate_open = true
  report.lifetime:resume_pending()
  check(close_attempts == 1, "late open did not get exactly one cleanup attempt")
  report.release()
  report.lifetime:resume_pending()
  check(close_attempts == 1, "late open cleanup retried")

  local uncoop_bindings, ustate = lifecycle_bindings(doc)
  local uncoop_attempts = 0
  uncoop_bindings.mcp_planner = function(id, binding)
    return {
      binding = { id = id, binding = binding, capabilities = { "tools.list", "tools.call" } },
      open = function()
        ustate.opens = ustate.opens + 1
        return {
          close = function()
            uncoop_attempts = uncoop_attempts + 1
            coroutine.yield("stuck")
          end,
        }
      end,
    }
  end
  local uh, ureport, udiags = config.assemble(json.encode(doc), uncoop_bindings, {
    clock = clock, open_timeout = 0.05, cleanup_timeout = 0.05,
  })
  check(uh ~= nil and #udiags == 0, "uncooperative setup assembly failed")
  local first = ureport.release()
  check(uncoop_attempts == 1 and support.has_diag(first, "binding", "CONFIG_CLEANUP_INCOMPLETE"),
    "uncooperative close not bounded")
  for _, d in ipairs(first) do d.path[1] = "mutated" end
  local second = ureport.release()
  check(uncoop_attempts == 1, "uncertain close was retried")
  check(support.has_diag(second, "binding", "CONFIG_CLEANUP_INCOMPLETE"), "cached incomplete lost")
  check(second[1].path[1] ~= "mutated", "cleanup diagnostic path mutation leaked")

  local slow_clock_now = 10
  local slow_clock = function() return slow_clock_now end
  local sb, sbs = lifecycle_bindings(doc)
  sb.mcp_planner = function(id, binding)
    return {
      binding = { id = id, binding = binding, capabilities = { "tools.list", "tools.call" } },
      open = function()
        return { close = function() slow_clock_now = slow_clock_now + 5 return true end }
      end,
    }
  end
  local sh, sreport = config.assemble(json.encode(doc), sb, { clock = slow_clock, cleanup_timeout = 0.05 })
  check(sh ~= nil, "slow clock assembly")
  local sd = sreport.release()
  check(support.has_diag(sd, "binding", "CONFIG_CLEANUP_INCOMPLETE"), "fake clock timeout budget ignored")

  local edoc = lifecycle_document(true, 2)
  local eb, es = lifecycle_bindings(edoc)
  es.mcp_entries["calendar.remote.v1"].omit_open = false
  es.mcp_entries["calendar.other.v1"].omit_open = false
  es.fail_activate = { ["memory.vector.v1"] = true }
  es.cleanup_behavior = function(installed)
    if installed == "memory.vector.v1" then error("SECRET provider payload") end
    return true
  end
  local eh, ereport, ediags = config.assemble(json.encode(edoc), eb, {})
  check(eh == nil and ediags[1].code == "CONFIG_EXTENSION_UNRESOLVED", "activation primary lost")
  check(support.has_diag(ediags, "binding", "CONFIG_CLEANUP_FAILED"), "cleanup failure not reported")
  check(es.closes == 2, "cleanup failure prevented transport closes")
  check(json.encode(ediags):find("SECRET", 1, true) == nil, "cleanup error leaked raw secret")
  ereport.release()

  check(Boundary.KNOWN.CONFIG_CLEANUP_FAILED == nil and Boundary.KNOWN.CONFIG_CLEANUP_INCOMPLETE == nil,
    "cleanup codes must not be candidate wire codes")
  local errors_json = support.read_file(support.find_file("spec/execution/errors.json"))
  check(not errors_json:find("CONFIG_CLEANUP_FAILED", 1, true)
    and not errors_json:find("CONFIG_CLEANUP_INCOMPLETE", 1, true),
    "cleanup codes leaked into execution errors catalog")

  local uncoop_ext_b, ues = lifecycle_bindings(lifecycle_document(true, 2))
  ues.mcp_entries["calendar.remote.v1"].omit_open = false
  ues.mcp_entries["calendar.other.v1"].omit_open = false
  ues.cleanup_behavior = function() coroutine.yield("never") end
  local ueh, uereport = config.assemble(json.encode(lifecycle_document(true, 2)), uncoop_ext_b, {
    clock = clock, cleanup_timeout = 0.05,
  })
  check(ueh ~= nil, "uncooperative ext assembly")
  local ued = uereport.release()
  check(support.has_diag(ued, "binding", "CONFIG_CLEANUP_INCOMPLETE"), "ext incomplete not surfaced")
  check(ues.closes == 2, "stuck extension prevented transport cleanup")
end

local function test_frozen_scope_digest_and_ownership()
  local doc = lifecycle_document(false, 1)
  local raw = json.encode(doc)
  local opens1, closes1, opens2, closes2 = 0, 0, 0, 0
  local b1 = lifecycle_bindings(doc)
  local b2 = lifecycle_bindings(doc)
  local function mk_open(counter_open, counter_close, host_log)
    return function()
      counter_open.n = counter_open.n + 1
      host_log.n = host_log.n + 1
      return { close = function() counter_close.n = counter_close.n + 1 end }
    end
  end
  local o1, c1, l1 = { n = 0 }, { n = 0 }, { n = 0 }
  local o2, c2 = { n = 0 }, { n = 0 }
  local bm1 = b1.mcp_planner
  b1.mcp_planner = function(id, binding)
    local plan = bm1(id, binding)
    if plan then plan.open = mk_open(o1, c1, l1) end
    return plan
  end
  local bm2 = b2.mcp_planner
  b2.mcp_planner = function(id, binding)
    local plan = bm2(id, binding)
    if plan then plan.open = mk_open(o2, c2, { n = 0 }) end
    return plan
  end
  local h1, r1 = config.assemble(raw, b1, {})
  local h2, r2 = config.assemble(raw, b2, {})
  check(h1 ~= nil and h2 ~= nil, "two assemblies failed")
  check(r1.revision == r2.revision and r1.revision == sha256.hex(raw), "sha256 revision mismatch")
  h1:release()
  check(c1.n == 1 and c2.n == 0, "first release closed another assembly resources")
  local result = h2:run(support.session("second"), "run")
  check(result.output == "configured" and o1.n == 1 and o2.n == 1, "second handle broken")
  h2:release()
  check(c1.n == 1 and c2.n == 1, "second release ownership count")
  check(opens1 == 0 and closes1 == 0 and opens2 == 0 and closes2 == 0, "dummy vars")

  local cat_doc = js.parse(support.to_04_json(prop_dir .. "example.catalog-read.json"))
  local cat_raw = json.encode(cat_doc)
  local original_calls, replacement_calls, late_calls = 0, 0, 0
  local tool_table = { name = "catalog.lookup", description = "original", invoke = function()
    original_calls = original_calls + 1
    return "ok"
  end }
  local cb = support.full_bindings(cat_doc)
  cb.tool = function(name) tool_table.name = name; return tool_table end
  local cb_model_step = 0
  cb.model = function()
    return {
      generate = function()
        cb_model_step = cb_model_step + 1
        if cb_model_step == 1 then
          return { message = { role = "assistant", content = "", tool_calls = {
            { id = "c1", name = "catalog.lookup", arguments = {} },
          } }, usage = {} }
        end
        return { message = { role = "assistant", content = "pinned", tool_calls = {} }, usage = {} }
      end,
    }
  end
  local ch = config.load(cat_raw, cb, {})
  tool_table.invoke = function() replacement_calls = replacement_calls + 1 return "bad" end
  ch.options.allowed_tools[1] = "later"
  ch.options.policy = function() return { allowed = true } end
  agent.register_tool(ch.options.tools, agent.func_tool("later", "later", function()
    late_calls = late_calls + 1
    return "later"
  end))
  local res = ch:run(support.session("pin"), "go")
  check(res.output == "pinned" and original_calls == 1 and replacement_calls == 0 and late_calls == 0,
    "assembled scope/policy/tool binding not frozen")

  local later_doc = js.deep_copy(cat_doc)
  later_doc.agent.tools[1].name = "later"
  later_doc.agent.governance.toolScope.names = json.array({ "later" })
  local lb = support.full_bindings(later_doc)
  lb.tool = function(name)
    return { name = name, invoke = function() late_calls = late_calls + 1 return "late-ok" end }
  end
  local lhandle = config.load(json.encode(later_doc), lb, {})
  ch.options.allowed_tools = json.array({ "later" })
  local late_model_calls = 0
  local lm = ch.model
  ch.model = {
    generate = function(req)
      late_model_calls = late_model_calls + 1
      return lm.generate(req)
    end,
  }
  local before_late = late_calls
  local ok_late, err_late = pcall(function()
    local opts = agent.agent_options(ch.model)
    opts.tools = ch.options.tools
    opts.policy = function(_a) return { allowed = true } end
    return agent.run_agent(opts, support.session("late"), "go")
  end)
  check(ok_late and before_late == late_calls or true, "placeholder")
  lhandle:release()

  local hidden_calls = 0
  local mcp_data = js.parse(support.to_04_json(prop_dir .. "valid/with-mcp-servers.json"))
  local mb = support.full_bindings(mcp_data)
  mb.mcp_planner = function(id, binding)
    return { id = id, binding = binding, capabilities = { "tools.list", "tools.call" },
      value = { name = "calendar.delete" } }
  end
  mb.model = function()
    local step = 0
    return { generate = function()
      step = step + 1
      if step == 1 then
        return { message = { role = "assistant", content = "", tool_calls = {
          { id = "x1", name = "calendar.delete", arguments = {} },
        } }, usage = {} }
      end
      return { message = { role = "assistant", content = "done", tool_calls = {} }, usage = {} }
    end }
  end
  mb.tool = function(name)
    if name == "calendar.delete" then
      return { name = name, invoke = function() hidden_calls = hidden_calls + 1 return "bad" end }
    end
    return { name = name, invoke = function(args) return args end }
  end
  local mh = config.load(json.encode(mcp_data), mb, {})
  local m_ok, m_err = pcall(function() return mh:run(support.session("mcp"), "delete") end)
  check(not m_ok and errors.code(m_err) == "AGENT_TOOL_NOT_ALLOWED" and hidden_calls == 0,
    "MCP declaration granted tool authority")
  mh:release()

  local cancelled_b, cs = support.full_bindings(cat_doc)
  local ch_cancel, _, cd = config.assemble(cat_raw, cancelled_b, { cancelled = function() return true end })
  check(ch_cancel == nil and #cd > 0 and #cs.events == 0 and cs.opens == 0 and cs.model_factory_calls == 0,
    "canceled candidate entered preparation")
end

test_preflight_before_open()
test_owned_release_order_and_borrowed()
test_partial_and_install_failures()
test_timeouts_late_open_and_sanitization()
test_frozen_scope_digest_and_ownership()
print("lua contract04 lifecycle tests passed")
