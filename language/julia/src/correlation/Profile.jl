using Random

const SUPPORTED_CONTRACT = "0.5.0"
const PROFILE_NAME = "execution-correlation"
const PROPAGATION_VERSION = "0.5.0"
const PROPAGATION_KIND = "praxo/correlation"
const MCP_META_KEY = "praxo.correlation/0.5.0"
const INVALID_CODE = "AGENT_CORRELATION_INVALID"
const CONFLICT_CODE = "AGENT_CORRELATION_CONFLICT"
const ERROR_CODE_INVALID = INVALID_CODE
const ERROR_CODE_CONFLICT = CONFLICT_CODE

const MAX_ID_LENGTH = 128
const MAX_SESSION_ID_LENGTH = 128
const MAX_SNAPSHOT_BYTES = 4096
const MAX_ENVELOPE_BYTES = 4096
const MAX_PROPAGATION_LINKS = 16
const MAX_DOMAIN_REFS = 32
const MAX_CAUSAL_LINKS = 16
const MAX_REF_ID_LENGTH = 256
const MAX_REF_SOURCE_LENGTH = 64
const MAX_REF_TYPE_LENGTH = 64
const MAX_REF_VERSION_LENGTH = 64
const MAX_TRACESTATE_BYTES = 512
const MAX_TRACESTATE_MEMBERS = 32
const MAX_BAGGAGE_MEMBERS = 4
const MAX_BAGGAGE_BYTES = 1024
const MAX_PROPAGATION_CAUSAL_LINKS = 8
const MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8

const SOURCE_RE = r"^[a-z0-9][a-z0-9._-]{0,63}$"
const REF_TYPE_RE = r"^[a-z][a-zA-Z0-9]{0,63}$"
const ID_RE = r"^[A-Za-z0-9._:-]{1,128}$"
const UUIDV4_RE = r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"

const REF_TYPES = Set(String[
    "scope", "correlation", "session", "process", "checkpoint", "run", "event",
    "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
    "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
    "operation", "twin", "assertion", "snapshot", "sandbox", "external",
])

const CAUSAL_EDGES = Dict{String,Vector{String}}(
    "triggered-by" => String["event", "operation", "process"],
    "retry-of" => String["run", "operation"],
    "resume-of" => String["run", "checkpoint"],
    "compensates" => String["effect", "operation"],
    "authorized-by" => String["policyDecision"],
    "approved-by" => String["approval"],
    "human-decided-by" => String["humanDecision"],
    "evaluated-by" => String["policyEvaluation"],
    "observes" => String["effect", "receipt", "assertion"],
    "links-run" => String["run"],
)

const EFFECT_CERTAINTIES = Set(String[
    "not-started", "proven-no-effect", "committed", "unknown",
])

const WORLD_STATE_KINDS = Set(String[
    "observed", "reported", "derived", "inferred", "predicted", "simulated",
])
const WORLD_BASIS_STATUSES = Set(String["ready", "stale", "unknown", "conflicted"])
const REAL_BASIS_ALLOWED_KINDS = Set(String["observed", "reported", "derived"])

const SNAPSHOT_FIELDS = Set(String[
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
    "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
    "domainRefs", "causalLinks",
])
const SNAPSHOT_STRING_FIELDS = String[
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
]
const SNAPSHOT_REF_FIELDS = [
    ("scopeRef", String["scope"]),
    ("correlationRef", String["correlation"]),
    ("sessionRef", String["session"]),
    ("processRef", String["process"]),
    ("checkpointRef", String["checkpoint"]),
]
const HOST_REF_FIELDS = Dict{String,Vector{String}}(
    "scopeRef" => String["scope"],
    "correlationRef" => String["correlation"],
    "sessionRef" => String["session"],
    "processRef" => String["process"],
)

function _invalid(detail::AbstractString)
    throw(PraxoError(INVALID_CODE, String(detail)))
end

function _conflict(detail::AbstractString)
    throw(PraxoError(CONFLICT_CODE, String(detail)))
end

function _has_control(value::AbstractString)
    for ch in value
        code = Int(ch)
        (code < 32 || code == 127) && return true
    end
    return false
end

function _fullmatch(pattern::Regex, value::AbstractString)
    matched = match(pattern, value)
    matched === nothing && return false
    return matched.offset == 1 &&
           length(matched.match) == length(value) &&
           String(matched.match) == String(value)
end

function _is_object(value)
    value isa AbstractDict
end

function _is_array(value)
    value isa AbstractVector
end

function _get(value, key::AbstractString, default=nothing)
    value isa AbstractDict && haskey(value, key) ? value[key] : default
end

function _has(value, key::AbstractString)
    value isa AbstractDict && haskey(value, key)
end

function _py_truthy(value)
    value === nothing && return false
    value === false && return false
    value isa AbstractString && return !isempty(value)
    value isa Number && return value != 0
    value isa AbstractVector && return !isempty(value)
    value isa AbstractDict && return !isempty(value)
    return true
end

function _corr_copy(value)
    if value isa AbstractDict
        out = Dict{String,Any}()
        for (key, item) in value
            out[String(key)] = _corr_copy(item)
        end
        return out
    elseif value isa AbstractVector
        return Any[_corr_copy(item) for item in value]
    else
        return value
    end
end

function validate_id(value)
    value isa AbstractString || _invalid("id must be a non-empty trimmed string")
    text = String(value)
    (isempty(text) || text != strip(text)) &&
        _invalid("id must be a non-empty trimmed string")
    (length(text) > MAX_ID_LENGTH || _has_control(text)) &&
        _invalid("id exceeds length or contains control characters")
    _fullmatch(ID_RE, text) || _invalid("id format rejected")
    return text
end

function _ref_key(ref)
    return (String(ref["source"]), String(ref["type"]), String(ref["id"]),
            haskey(ref, "version") ? String(ref["version"]) : nothing)
end

function _link_key(link)
    return (String(link["type"]), _ref_key(link["target"]))
end

function project_ref(ref)
    result = Dict{String,Any}(
        "source" => ref["source"], "type" => ref["type"], "id" => ref["id"])
    haskey(ref, "version") && (result["version"] = ref["version"])
    return result
end

function _write_json_string(io::IO, value::AbstractString)
    write(io, '"')
    for ch in value
        if ch == '"'
            write(io, "\\\"")
        elseif ch == '\\'
            write(io, "\\\\")
        elseif ch == '\b'
            write(io, "\\b")
        elseif ch == '\f'
            write(io, "\\f")
        elseif ch == '\n'
            write(io, "\\n")
        elseif ch == '\r'
            write(io, "\\r")
        elseif ch == '\t'
            write(io, "\\t")
        elseif Int(ch) < 32
            write(io, "\\u", string(Int(ch), base=16, pad=4))
        else
            write(io, ch)
        end
    end
    write(io, '"')
end

function _write_canonical(io::IO, value)
    if value === nothing
        write(io, "null")
    elseif value isa Bool
        write(io, value ? "true" : "false")
    elseif value isa AbstractString
        _write_json_string(io, value)
    elseif value isa Integer
        write(io, string(value))
    elseif value isa AbstractFloat
        isfinite(value) || error("non-finite number in canonical JSON")
        write(io, string(value))
    elseif value isa AbstractDict
        keys_sorted = sort(String[String(key) for key in keys(value)])
        write(io, '{')
        for (index, key) in enumerate(keys_sorted)
            index > 1 && write(io, ',')
            _write_json_string(io, key)
            write(io, ':')
            _write_canonical(io, value[key])
        end
        write(io, '}')
    elseif value isa AbstractVector
        write(io, '[')
        for (index, item) in enumerate(value)
            index > 1 && write(io, ',')
            _write_canonical(io, item)
        end
        write(io, ']')
    else
        error("unsupported canonical JSON value")
    end
end

function canonical_json(value)
    io = IOBuffer()
    _write_canonical(io, value)
    return String(take!(io))
end

function _byte_len(value)
    text = value isa AbstractString ? String(value) : canonical_json(value)
    return sizeof(text)
end

function new_id()
    bytes = rand(UInt8, 16)
    bytes[7] = (bytes[7] & 0x0f) | 0x40
    bytes[9] = (bytes[9] & 0x3f) | 0x80
    hex = [string(byte, base=16, pad=2) for byte in bytes]
    return string(join(hex[1:4]), "-", join(hex[5:6]), "-", join(hex[7:8]),
                  "-", join(hex[9:10]), "-", join(hex[11:16]))
end
