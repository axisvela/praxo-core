local errors = require("praxo.errors")
local json = require("praxo.json")
local correlation = require("praxo.correlation")

local function resolve_root()
  for _, prefix in ipairs({ "", "../../" }) do
    local path = prefix .. "spec/contract-0.5.0"
    local handle = io.open(path .. "/correlation.json", "rb")
    if handle ~= nil then
      handle:close()
      return path
    end
  end
  return "spec/contract-0.5.0"
end

local ROOT = resolve_root()

local function read_file(path)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("*a")
  handle:close()
  return data
end

local function check(condition, message)
  if not condition then error(message, 0) end
end

local function dispatch(op, data)
  if op == "validate" then
    return correlation.validate_snapshot(data.snapshot, data.untrusted == true)
  elseif op == "start_run" then
    return correlation.start_run(data.parent, data.run_id, data.session_id, data.host)
  elseif op == "start_action" then
    return correlation.start_action(data.snapshot, data.action_id)
  elseif op == "start_attempt" then
    return correlation.start_attempt(data.snapshot, data.attempt_id)
  elseif op == "authorize_retry" then
    return correlation.authorize_retry(data)
  elseif op == "resume_run" then
    local relation = data.relation
    if relation == nil then relation = "resume-of" end
    return correlation.resume_run(data.previous, data.new_run_id,
      data.checkpoint_ref, relation, data.host_scope_ref)
  elseif op == "add_causal_link" then
    return correlation.add_causal_link(data.snapshot, data.link, data.untrusted == true)
  elseif op == "add_domain_ref" then
    return correlation.add_domain_ref(data.snapshot, data.ref, data.untrusted == true)
  elseif op == "resolve_context" then
    return correlation.resolve_context(data.explicit, data.ambient,
      data.untrusted_explicit == true)
  elseif op == "project" then
    return correlation.project(data.snapshot,
      data.include_scope_ref == true, data.include_domain_refs == true)
  elseif op == "validate_traceparent" then
    return correlation.validate_traceparent(data)
  elseif op == "validate_tracestate" then
    return correlation.validate_tracestate(data)
  elseif op == "encode_observation" then
    return correlation.encode_observation(data)
  elseif op == "decode_observation" then
    return correlation.decode_observation(data)
  elseif op == "encode_envelope" then
    return correlation.encode_envelope(data.snapshot)
  elseif op == "decode_envelope" then
    return correlation.decode_envelope(data)
  elseif op == "encode_worker" then
    return correlation.encode_worker(data.snapshot)
  elseif op == "decode_worker" then
    return correlation.decode_worker(data.payload)
  elseif op == "encode_mcp_meta" then
    return correlation.encode_mcp_meta(data.snapshot)
  elseif op == "decode_mcp_meta" then
    return correlation.decode_mcp_meta(data)
  elseif op == "adopt_worker_context" then
    return correlation.adopt_worker_context(data.payload, data.local_run_id,
      data.session_id, data.host_scope_ref)
  elseif op == "adopt_mcp_context" then
    return correlation.adopt_mcp_context(data.meta, data.local_run_id,
      data.session_id, data.host_scope_ref)
  elseif op == "map_ref" then
    return correlation.map_ref(data.product, data.kind, data.record,
      data.trusted == true)
  elseif op == "map_nomivela_evidence" then
    return correlation.map_nomivela_evidence(data.record)
  elseif op == "map_eidovela_context" then
    return correlation.map_eidovela_context(data.record, data.profile)
  elseif op == "map_symbivela_record" then
    return correlation.map_symbivela_record(data.record)
  elseif op == "map_rheovela_record" then
    return correlation.map_rheovela_record(data.record)
  elseif op == "map_aegivela_record" then
    return correlation.map_aegivela_record(data.record)
  elseif op == "map_harmovela_envelope" then
    return correlation.map_harmovela_envelope(data.record)
  elseif op == "map_ontovela_assertion" then
    return correlation.map_ontovela_assertion(data.record)
  elseif op == "map_ontovela_effect" then
    return correlation.map_ontovela_effect(data.record)
  elseif op == "map_kelivela_record" then
    return correlation.map_kelivela_record(data.record)
  end
  error("unknown vector op: " .. tostring(op), 0)
end

local function run_case(case)
  local ok, result = pcall(dispatch, case.op, case.input)
  local actual
  if ok then
    actual = { ok = true, result = result }
  else
    actual = { ok = false, code = errors.code(result) }
  end
  if not json.equals(actual, case.expect) then
    error("case " .. tostring(case.id) .. " expected "
      .. json.encode(case.expect) .. " got " .. json.encode(actual), 0)
  end
end

local total = 0
for _, name in ipairs({ "correlation.json", "propagation.json", "mapping.json" }) do
  local fixture = json.parse(read_file(ROOT .. "/" .. name))
  check(fixture.specVersion == "0.5.0", name .. " specVersion")
  check(json.is_array(fixture.cases) and #fixture.cases > 0, name .. " cases")
  for _, case in ipairs(fixture.cases) do
    run_case(case)
    total = total + 1
  end
end
check(total == 56, "lua 56 correlation vectors")
