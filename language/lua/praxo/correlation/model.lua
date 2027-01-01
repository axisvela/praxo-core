local json = require("praxo.json")
local errors = require("praxo.errors")

local M = {}

M.SPEC_VERSION = "0.5.0"
M.INVALID_CODE = "AGENT_CORRELATION_INVALID"
M.CONFLICT_CODE = "AGENT_CORRELATION_CONFLICT"
M.PROPAGATION_KIND = "praxo/correlation"
M.PROPAGATION_VERSION = "0.5.0"
M.MCP_META_KEY = "praxo.correlation/0.5.0"
M.OWN_RUN_SOURCE = "praxo-core"

M.REF_TYPES = {
  "scope", "correlation", "session", "process", "checkpoint", "run", "event",
  "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
  "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
  "operation", "twin", "assertion", "snapshot", "sandbox", "external",
}

M.REF_TYPE_SET = {}
for _, value in ipairs(M.REF_TYPES) do M.REF_TYPE_SET[value] = true end

M.CAUSAL_EDGES = {
  ["triggered-by"] = { "event", "operation", "process" },
  ["retry-of"] = { "run", "operation" },
  ["resume-of"] = { "run", "checkpoint" },
  ["compensates"] = { "effect", "operation" },
  ["authorized-by"] = { "policyDecision" },
  ["approved-by"] = { "approval" },
  ["human-decided-by"] = { "humanDecision" },
  ["evaluated-by"] = { "policyEvaluation" },
  ["observes"] = { "effect", "receipt", "assertion" },
  ["links-run"] = { "run" },
}

M.SNAPSHOT_FIELDS = {
  "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
  "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks",
}

M.STRING_FIELDS = {
  "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
}

M.REF_FIELDS = {
  { "scopeRef", { "scope" } },
  { "correlationRef", { "correlation" } },
  { "sessionRef", { "session" } },
  { "processRef", { "process" } },
  { "checkpointRef", { "checkpoint" } },
}

M.REF_FIELD_TYPES = {}
for _, entry in ipairs(M.REF_FIELDS) do M.REF_FIELD_TYPES[entry[1]] = entry[2] end

M.MAX_SNAPSHOT_BYTES = 4096
M.MAX_ENVELOPE_BYTES = 4096
M.MAX_DOMAIN_REFS = 32
M.MAX_CAUSAL_LINKS = 16
M.MAX_WORKER_DOMAIN_REFS = 8
M.MAX_PROPAGATION_LINKS = 8
M.MAX_TRACESTATE_BYTES = 512
M.MAX_TRACESTATE_MEMBERS = 32

M.EFFECT_CERTAINTIES = {
  ["not-started"] = true, ["proven-no-effect"] = true,
  ["committed"] = true, ["unknown"] = true,
}

M.WORLD_STATE_KINDS = {
  ["observed"] = true, ["reported"] = true, ["derived"] = true,
  ["inferred"] = true, ["predicted"] = true, ["simulated"] = true,
}

M.WORLD_BASIS_STATUSES = {
  ["ready"] = true, ["stale"] = true, ["unknown"] = true, ["conflicted"] = true,
}

M.REAL_BASIS_KINDS = {
  ["observed"] = true, ["reported"] = true, ["derived"] = true,
}

function M.invalid(detail)
  errors.raise(M.INVALID_CODE, detail or M.INVALID_CODE)
end

function M.conflict(detail)
  errors.raise(M.CONFLICT_CODE, detail or M.CONFLICT_CODE)
end

function M.has_control(value)
  if type(value) ~= "string" then return false end
  for index = 1, #value do
    local byte = value:byte(index)
    if byte < 32 or byte == 127 then return true end
  end
  return false
end

function M.trimmed(value)
  if type(value) ~= "string" then return false end
  return value:match("^%s") == nil and value:match("%s$") == nil
end

function M.is_array(value)
  if type(value) ~= "table" or json.is_null(value) then return false end
  if json.is_array(value) then return true end
  local count, max_index = 0, 0
  for key in pairs(value) do
    if type(key) ~= "number" or math.type(key) ~= "integer" or key < 1 then
      return false
    end
    count = count + 1
    if key > max_index then max_index = key end
  end
  return count > 0 and count == max_index
end

function M.is_object(value)
  return type(value) == "table" and not json.is_null(value) and not M.is_array(value)
end

function M.has(map, key)
  return type(map) == "table" and map[key] ~= nil
end

local function is_lower(byte) return byte >= 97 and byte <= 122 end
local function is_upper(byte) return byte >= 65 and byte <= 90 end
local function is_digit(byte) return byte >= 48 and byte <= 57 end
local function is_alnum(byte)
  return is_lower(byte) or is_upper(byte) or is_digit(byte)
end

local function char_in_set(byte, set)
  return set[byte] == true
end

local SOURCE_REST = {}
for c in ("abcdefghijklmnopqrstuvwxyz0123456789._-"):gmatch(".") do
  SOURCE_REST[c:byte()] = true
end
local ID_CHARS = {}
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-"):gmatch(".") do
  ID_CHARS[c:byte()] = true
end

local function valid_source(value)
  if type(value) ~= "string" or #value < 1 or #value > 64 then return false end
  local first = value:byte(1)
  if not (is_lower(first) or is_digit(first)) then return false end
  for index = 2, #value do
    if not char_in_set(value:byte(index), SOURCE_REST) then return false end
  end
  return true
end

local function valid_ref_type_pattern(value)
  if type(value) ~= "string" or #value < 1 or #value > 64 then return false end
  local first = value:byte(1)
  if not is_lower(first) then return false end
  for index = 2, #value do
    if not is_alnum(value:byte(index)) then return false end
  end
  return true
end

local function valid_id_pattern(value)
  if type(value) ~= "string" or #value < 1 or #value > 128 then return false end
  for index = 1, #value do
    if not char_in_set(value:byte(index), ID_CHARS) then return false end
  end
  return true
end

function M.valid_id(value)
  if type(value) ~= "string" or value == "" or not M.trimmed(value) then
    M.invalid("id must be a non-empty trimmed string")
  end
  if #value > 128 or M.has_control(value) then
    M.invalid("id exceeds length or contains control characters")
  end
  if not valid_id_pattern(value) then
    M.invalid("id format rejected")
  end
  return value
end

function M.valid_session_id(value)
  if type(value) ~= "string" or value == "" or #value > 128
      or not M.trimmed(value) or M.has_control(value) then
    M.invalid("sessionId invalid")
  end
  return value
end

local function list_contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

function M.validate_ref(value, expected_types, untrusted)
  if not M.is_object(value) then M.invalid("ref must be an object") end
  local allowed = {
    source = true, type = true, id = true, version = true, verified = true,
  }
  for key in pairs(value) do
    if not allowed[key] then M.invalid("ref contains unknown fields") end
  end
  local source, rtype, id = value.source, value.type, value.id
  if not valid_source(source) then M.invalid("ref source invalid") end
  if type(rtype) ~= "string" or not M.REF_TYPE_SET[rtype]
      or not valid_ref_type_pattern(rtype) then
    M.invalid("ref type not in frozen enum")
  end
  if expected_types ~= nil and not list_contains(expected_types, rtype) then
    M.invalid("ref type not allowed for this field or edge")
  end
  if type(id) ~= "string" or id == "" or not M.trimmed(id)
      or #id > 256 or M.has_control(id) then
    M.invalid("ref id invalid")
  end
  local result = { source = source, type = rtype, id = id }
  if M.has(value, "version") then
    local version = value.version
    if type(version) ~= "string" or version == "" or #version > 64
        or M.has_control(version) then
      M.invalid("ref version invalid")
    end
    result.version = version
  end
  local verified = false
  if M.has(value, "verified") then
    if type(value.verified) ~= "boolean" then
      M.invalid("ref verified must be a boolean")
    end
    verified = value.verified
  end
  if untrusted then result.verified = false else result.verified = verified end
  return result
end

function M.project_ref(ref)
  if not M.is_object(ref) then M.invalid("ref must be an object") end
  local result = { source = ref.source, type = ref.type, id = ref.id }
  if M.has(ref, "version") then result.version = ref.version end
  return result
end

function M.validate_link(value, untrusted)
  if not M.is_object(value) then
    M.invalid("causal link must have exactly type and target")
  end
  local count, has_type, has_target = 0, false, false
  for key in pairs(value) do
    count = count + 1
    if key == "type" then has_type = true end
    if key == "target" then has_target = true end
  end
  if count ~= 2 or not has_type or not has_target then
    M.invalid("causal link must have exactly type and target")
  end
  local ltype = value.type
  if type(ltype) ~= "string" or not M.CAUSAL_EDGES[ltype] then
    M.invalid("causal edge type not in frozen enum")
  end
  return {
    type = ltype,
    target = M.validate_ref(value.target, M.CAUSAL_EDGES[ltype], untrusted),
  }
end

function M.ref_key(ref)
  return tostring(ref.source) .. "\0" .. tostring(ref.type) .. "\0"
    .. tostring(ref.id) .. "\0" .. (ref.version ~= nil and tostring(ref.version) or "\1")
end

function M.link_key(link)
  return tostring(link.type) .. "\0" .. M.ref_key(link.target)
end

function M.validate_snapshot(value, untrusted)
  if not M.is_object(value) then M.invalid("snapshot must be an object") end
  local allowed = {}
  for _, key in ipairs(M.SNAPSHOT_FIELDS) do allowed[key] = true end
  for key in pairs(value) do
    if not allowed[key] then M.invalid("snapshot contains unknown fields") end
  end
  local result = {}
  for _, key in ipairs(M.STRING_FIELDS) do
    if M.has(value, key) then
      if key == "sessionId" then
        result[key] = M.valid_session_id(value[key])
      else
        result[key] = M.valid_id(value[key])
      end
    end
  end
  if M.has(result, "runId") and M.has(result, "parentRunId")
      and result.runId == result.parentRunId then
    M.invalid("run cannot be its own parent")
  end
  for _, entry in ipairs(M.REF_FIELDS) do
    local key, types = entry[1], entry[2]
    if M.has(value, key) then
      local item = value[key]
      if item == json.null or item == nil then
        M.invalid(key .. " must be omitted when absent, not null")
      end
      result[key] = M.validate_ref(item, types, untrusted)
    end
  end
  if M.has(value, "domainRefs") then
    local raw = value.domainRefs
    if not M.is_array(raw) or #raw > M.MAX_DOMAIN_REFS then
      M.invalid("domainRefs exceeds limit")
    end
    local merged, seen = {}, {}
    for _, item in ipairs(raw) do
      local ref = M.validate_ref(item, nil, untrusted)
      local key = M.ref_key(ref)
      if not seen[key] then
        seen[key] = true
        merged[#merged + 1] = ref
      end
    end
    if #merged > 0 then result.domainRefs = json.array(merged) end
  end
  if M.has(value, "causalLinks") then
    local raw = value.causalLinks
    if not M.is_array(raw) or #raw > M.MAX_CAUSAL_LINKS then
      M.invalid("causalLinks exceeds limit")
    end
    local merged, seen = {}, {}
    for _, item in ipairs(raw) do
      local link = M.validate_link(item, untrusted)
      local key = M.link_key(link)
      if not seen[key] then
        seen[key] = true
        merged[#merged + 1] = link
      end
    end
    if #merged > 0 then result.causalLinks = json.array(merged) end
  end
  if M.byte_len(result) > M.MAX_SNAPSHOT_BYTES then
    M.invalid("snapshot exceeds byte budget")
  end
  return result
end

function M.validate_snapshot_untrusted(value)
  return M.validate_snapshot(value, true)
end

function M.deep_copy(value)
  if type(value) ~= "table" or json.is_null(value) then return value end
  local out
  if M.is_array(value) then out = json.array() else out = {} end
  for key, item in pairs(value) do out[key] = M.deep_copy(item) end
  return out
end

function M.canonical_json(value)
  return json.encode(value)
end

function M.byte_len(value)
  if type(value) == "string" then return #value end
  return #M.canonical_json(value)
end

return M
