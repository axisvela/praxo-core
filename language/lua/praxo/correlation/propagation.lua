local json = require("praxo.json")
local model = require("praxo.correlation.model")

local M = {}

local ENVELOPE_KEYS = {
  kind = true, version = true, runId = true, rootRunId = true, sessionId = true,
  correlationRef = true, sessionRef = true, processRef = true,
  checkpointRef = true, domainRefs = true, causalLinks = true,
}

local function absent(value)
  return value == nil or value == json.null
end

local function zero_hex(value)
  return value:match("^0+$") ~= nil
end

local function is_lower_hex(value, length)
  if type(value) ~= "string" or #value ~= length then return false end
  for index = 1, #value do
    local byte = value:byte(index)
    local ok = (byte >= 48 and byte <= 57) or (byte >= 97 and byte <= 102)
    if not ok then return false end
  end
  return true
end

function M.validate_traceparent(value)
  if type(value) ~= "string" or #value > 55 then
    model.invalid("traceparent must be a string of at most 55 characters")
  end
  local trace_id, span_id, flags = value:match(
    "^00%-([0-9a-f]+)%-([0-9a-f]+)%-([0-9a-f]+)$")
  if not trace_id or #trace_id ~= 32 or #span_id ~= 16 or #flags ~= 2 then
    model.invalid("traceparent must be strict lowercase version 00")
  end
  if zero_hex(trace_id) then
    model.invalid("traceparent trace-id must not be all zero")
  end
  if zero_hex(span_id) then
    model.invalid("traceparent parent-id must not be all zero")
  end
  local flag_value = tonumber(flags, 16)
  return {
    version = "00",
    traceId = trace_id,
    spanId = span_id,
    flags = flags,
    sampled = (flag_value % 2) == 1,
  }
end

function M.format_traceparent(trace_id, span_id, flags)
  if absent(flags) then flags = "01" end
  if not is_lower_hex(trace_id, 32) or zero_hex(trace_id) then
    model.invalid("trace-id must be 32 lowercase hex characters")
  end
  if not is_lower_hex(span_id, 16) or zero_hex(span_id) then
    model.invalid("span-id must be 16 lowercase hex characters")
  end
  if not is_lower_hex(flags, 2) then
    model.invalid("trace flags must be 2 lowercase hex characters")
  end
  local value = "00-" .. trace_id .. "-" .. span_id .. "-" .. flags
  M.validate_traceparent(value)
  return value
end

local function is_lower(byte) return byte >= 97 and byte <= 122 end
local function is_digit(byte) return byte >= 48 and byte <= 57 end

local function valid_state_key(key)
  if #key == 0 then return false end
  local at = key:find("@", 1, true)
  if at ~= nil then
    local left, right = key:sub(1, at - 1), key:sub(at + 1)
    if #left == 0 or #right == 0 or #right > 256 then return false end
    local first = left:byte(1)
    if not (is_lower(first) or is_digit(first)) then return false end
    for index = 2, #left do
      local byte = left:byte(index)
      if not (is_lower(byte) or is_digit(byte) or byte == 95 or byte == 45) then
        return false
      end
    end
    local right_first = right:byte(1)
    if not is_lower(right_first) then return false end
    for index = 2, #right do
      local byte = right:byte(index)
      if not (is_lower(byte) or is_digit(byte) or byte == 95
          or byte == 42 or byte == 45) then
        return false
      end
    end
    return true
  end
  if #key > 256 then return false end
  local first = key:byte(1)
  if not is_lower(first) then return false end
  for index = 2, #key do
    local byte = key:byte(index)
    if not (is_lower(byte) or is_digit(byte) or byte == 95 or byte == 42
        or byte == 47 or byte == 58 or byte == 45) then
      return false
    end
  end
  return true
end

local function valid_state_value(value)
  if value == "" then return false end
  for index = 1, #value do
    local byte = value:byte(index)
    local ok = (byte >= 32 and byte <= 43) or (byte >= 45 and byte <= 60)
      or (byte >= 62 and byte <= 126)
    if not ok then return false end
  end
  return value:sub(1, 1) ~= " " and value:sub(-1) ~= " "
end

local function trim(value)
  return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.validate_tracestate(value)
  if absent(value) then return json.array() end
  if type(value) ~= "string" then model.invalid("tracestate must be a string") end
  if model.has_control(value) then
    model.invalid("tracestate contains control characters")
  end
  if #value > model.MAX_TRACESTATE_BYTES then
    model.invalid("tracestate exceeds byte limit")
  end
  if value:match("^%s*$") then
    model.invalid("tracestate must not be empty when present")
  end
  local members = {}
  local start = 1
  while true do
    local comma = value:find(",", start, true)
    if comma == nil then
      members[#members + 1] = value:sub(start)
      break
    end
    members[#members + 1] = value:sub(start, comma - 1)
    start = comma + 1
  end
  if #members > model.MAX_TRACESTATE_MEMBERS then
    model.invalid("tracestate exceeds member limit")
  end
  local seen, parsed = {}, json.array()
  for _, member in ipairs(members) do
    local text = trim(member)
    local equals = text:find("=", 1, true)
    if equals == nil then model.invalid("tracestate member missing '='") end
    local key, val = text:sub(1, equals - 1), text:sub(equals + 1)
    if not valid_state_key(key) then
      model.invalid("tracestate key invalid")
    end
    if seen[key] then model.invalid("duplicate tracestate key") end
    if not valid_state_value(val) then
      model.invalid("tracestate value invalid")
    end
    seen[key] = true
    parsed[#parsed + 1] = { key = key, value = val }
  end
  return parsed
end

local function join_state(members)
  local parts = {}
  for _, item in ipairs(members) do
    parts[#parts + 1] = item.key .. "=" .. item.value
  end
  return table.concat(parts, ",")
end

local function opt(options, snake, camel)
  if model.has(options, snake) then return options[snake] end
  if camel ~= nil and model.has(options, camel) then return options[camel] end
  return nil
end

function M.encode_observation(options)
  if not model.is_object(options) then
    model.invalid("options must be an object")
  end
  local trace_id = opt(options, "trace_id", "traceId")
  local span_id = opt(options, "span_id", "spanId")
  local flags = opt(options, "flags")
  if absent(flags) then flags = "01" end
  local tracestate = opt(options, "tracestate")
  local traceparent = opt(options, "traceparent")
  if not absent(traceparent) then
    local parsed = M.validate_traceparent(traceparent)
    if not absent(trace_id) or not absent(span_id) then
      model.invalid("provide traceparent or trace_id/span_id, not both")
    end
    trace_id, span_id, flags = parsed.traceId, parsed.spanId, parsed.flags
  end
  local formatted = M.format_traceparent(trace_id, span_id, flags)
  local headers = { traceparent = formatted }
  if not absent(tracestate) then
    local parsed_state = M.validate_tracestate(tracestate)
    if #parsed_state > 0 then
      headers.tracestate = join_state(parsed_state)
    end
  end
  return headers
end

function M.decode_observation(headers)
  if not model.is_object(headers) then
    model.invalid("headers must be an object")
  end
  local lowered = {}
  for key, value in pairs(headers) do
    if type(key) ~= "string" or type(value) ~= "string" then
      model.invalid("header names and values must be strings")
    end
    if model.has_control(value) then
      model.invalid("header value contains control characters")
    end
    lowered[key:lower()] = value
  end
  if lowered.traceparent == nil then
    model.invalid("traceparent header is required")
  end
  local parsed = M.validate_traceparent(lowered.traceparent)
  local tracestate = json.null
  if lowered.tracestate ~= nil then
    local parsed_state = M.validate_tracestate(lowered.tracestate)
    if #parsed_state > 0 then tracestate = join_state(parsed_state) end
  end
  return {
    traceId = parsed.traceId,
    spanId = parsed.spanId,
    flags = parsed.flags,
    sampled = parsed.sampled,
    tracestate = tracestate,
  }
end

function M.encode_envelope(snapshot)
  local validated = model.validate_snapshot(snapshot)
  if not model.has(validated, "runId") or not model.has(validated, "rootRunId") then
    model.invalid("propagated snapshot requires runId and rootRunId")
  end
  local envelope = {
    kind = model.PROPAGATION_KIND,
    version = model.PROPAGATION_VERSION,
    runId = validated.runId,
    rootRunId = validated.rootRunId,
  }
  if model.has(validated, "sessionId") then
    envelope.sessionId = validated.sessionId
  end
  for _, key in ipairs({ "correlationRef", "sessionRef", "processRef", "checkpointRef" }) do
    if model.has(validated, key) then
      envelope[key] = model.project_ref(validated[key])
    end
  end
  if model.has(validated, "domainRefs") then
    if #validated.domainRefs > model.MAX_WORKER_DOMAIN_REFS then
      model.invalid("domainRefs exceeds propagation limit")
    end
    local refs = json.array()
    for _, ref in ipairs(validated.domainRefs) do
      refs[#refs + 1] = model.project_ref(ref)
    end
    envelope.domainRefs = refs
  end
  if model.has(validated, "causalLinks") then
    if #validated.causalLinks > model.MAX_PROPAGATION_LINKS then
      model.invalid("causalLinks exceeds propagation limit")
    end
    local links = json.array()
    for _, link in ipairs(validated.causalLinks) do
      links[#links + 1] = {
        type = link.type,
        target = model.project_ref(link.target),
      }
    end
    envelope.causalLinks = links
  end
  if model.byte_len(envelope) > model.MAX_ENVELOPE_BYTES then
    model.invalid("envelope exceeds byte budget")
  end
  return envelope
end

function M.decode_envelope(value)
  if not model.is_object(value) then
    model.invalid("envelope must be an object")
  end
  for key in pairs(value) do
    if not ENVELOPE_KEYS[key] then
      model.invalid("envelope contains unknown fields")
    end
  end
  if value.kind ~= model.PROPAGATION_KIND
      or value.version ~= model.PROPAGATION_VERSION then
    model.invalid("envelope kind or version mismatch")
  end
  if model.byte_len(value) > model.MAX_ENVELOPE_BYTES then
    model.invalid("envelope exceeds byte budget")
  end
  local snapshot = {}
  for _, key in ipairs({ "runId", "rootRunId", "sessionId", "correlationRef",
      "sessionRef", "processRef", "checkpointRef" }) do
    if model.has(value, key) then snapshot[key] = value[key] end
  end
  if not model.has(snapshot, "runId") or not model.has(snapshot, "rootRunId") then
    model.invalid("envelope requires runId and rootRunId")
  end
  for _, spec in ipairs({
    { "domainRefs", model.MAX_WORKER_DOMAIN_REFS },
    { "causalLinks", model.MAX_PROPAGATION_LINKS },
  }) do
    local key, limit = spec[1], spec[2]
    if model.has(value, key) then
      local raw = value[key]
      if not model.is_array(raw) or #raw > limit then
        model.invalid("envelope " .. key .. " exceeds propagation limit")
      end
      snapshot[key] = raw
    end
  end
  local validated = model.validate_snapshot(snapshot, true)
  for _, key in ipairs({ "correlationRef", "sessionRef", "processRef", "checkpointRef" }) do
    if model.has(validated, key) then validated[key].verified = false end
  end
  for _, ref in ipairs(validated.domainRefs or {}) do ref.verified = false end
  for _, link in ipairs(validated.causalLinks or {}) do link.target.verified = false end
  return validated
end

function M.encode_worker(snapshot)
  local envelope = M.encode_envelope(snapshot)
  local encoded = model.canonical_json(envelope)
  if #encoded > model.MAX_ENVELOPE_BYTES then
    model.invalid("worker envelope exceeds byte budget")
  end
  return encoded
end

function M.decode_worker(payload)
  if type(payload) ~= "string" then
    model.invalid("worker payload must be a JSON string")
  end
  if #payload > model.MAX_ENVELOPE_BYTES then
    model.invalid("worker envelope exceeds byte budget")
  end
  local ok, data = pcall(json.parse, payload)
  if not ok then model.invalid("worker payload is not valid JSON") end
  return M.decode_envelope(data)
end

function M.encode_mcp_meta(snapshot)
  return { [model.MCP_META_KEY] = M.encode_envelope(snapshot) }
end

function M.decode_mcp_meta(meta)
  if not model.is_object(meta) then
    model.invalid("MCP _meta must be an object")
  end
  if not model.has(meta, model.MCP_META_KEY) then
    model.invalid("MCP _meta missing correlation entry")
  end
  return M.decode_envelope(meta[model.MCP_META_KEY])
end

local function project_untrusted(ref)
  local projected = model.project_ref(ref)
  projected.verified = false
  return projected
end

function M.adopt_context(incoming, local_run_id, session_id, host_scope_ref)
  local validated = model.validate_snapshot(incoming, true)
  if not model.has(validated, "runId") or validated.runId == "" then
    model.invalid("propagated context has no runId")
  end
  local run_id = model.valid_id(local_run_id)
  if run_id == validated.runId then
    model.invalid("adopted runId must differ from propagated runId")
  end
  local result = { runId = run_id, rootRunId = run_id }
  if not absent(session_id) then
    result.sessionId = session_id
  elseif model.has(validated, "sessionId") then
    result.sessionId = validated.sessionId
  end
  for _, key in ipairs({ "correlationRef", "sessionRef", "processRef", "checkpointRef" }) do
    if model.has(validated, key) then
      result[key] = project_untrusted(validated[key])
    end
  end
  if not absent(host_scope_ref) then
    result.scopeRef = model.validate_ref(host_scope_ref, { "scope" }, false)
  end
  if model.has(validated, "domainRefs") then
    local refs = json.array()
    for index, ref in ipairs(validated.domainRefs) do
      if index > model.MAX_WORKER_DOMAIN_REFS then break end
      refs[#refs + 1] = project_untrusted(ref)
    end
    result.domainRefs = refs
  end
  local links = json.array()
  for _, link in ipairs(validated.causalLinks or {}) do
    links[#links + 1] = {
      type = link.type,
      target = project_untrusted(link.target),
    }
  end
  local new_link = {
    type = "links-run",
    target = {
      source = model.OWN_RUN_SOURCE,
      type = "run",
      id = validated.runId,
      verified = false,
    },
  }
  local new_key = model.link_key(new_link)
  local duplicate = false
  for _, link in ipairs(links) do
    if model.link_key(link) == new_key then
      duplicate = true
      break
    end
  end
  if not duplicate then links[#links + 1] = new_link end
  if #links > 0 then
    if #links > model.MAX_CAUSAL_LINKS then
      model.invalid("adopted causalLinks exceed snapshot limit")
    end
    result.causalLinks = links
  end
  return model.validate_snapshot(result)
end

function M.adopt_worker_context(payload, local_run_id, session_id, host_scope_ref)
  return M.adopt_context(
    M.decode_worker(payload), local_run_id, session_id, host_scope_ref)
end

function M.adopt_mcp_context(meta, local_run_id, session_id, host_scope_ref)
  return M.adopt_context(
    M.decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref)
end

return M
