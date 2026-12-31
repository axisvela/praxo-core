import JSON

const TRACEPARENT_RE = r"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$"
const TRACESTATE_KEY_RE = r"^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$"
const TRACESTATE_VALUE_RE = r"^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$"
const TRACE_FLAGS_RE = r"^[0-9a-f]{2}$"
const HEX32_RE = r"^[0-9a-f]{32}$"
const HEX16_RE = r"^[0-9a-f]{16}$"

const ENVELOPE_KEYS = Set(String[
    "kind", "version", "runId", "rootRunId", "sessionId",
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
    "domainRefs", "causalLinks",
])

function _zero_hex(value::AbstractString)
    for ch in value
        ch == '0' || return false
    end
    return !isempty(value)
end

function validate_traceparent(value)
    value isa AbstractString || _invalid("traceparent must be a string of at most 55 characters")
    text = String(value)
    length(text) > 55 && _invalid("traceparent must be a string of at most 55 characters")
    m = match(TRACEPARENT_RE, text)
    (m !== nothing && m.offset == 1 && length(m.match) == length(text) &&
     String(m.match) == text) ||
        _invalid("traceparent must be strict lowercase version 00")
    trace_id = String(m.captures[1])
    span_id = String(m.captures[2])
    flags = String(m.captures[3])
    _zero_hex(trace_id) && _invalid("traceparent trace-id must not be all zero")
    _zero_hex(span_id) && _invalid("traceparent parent-id must not be all zero")
    sampled = (parse(Int, flags; base=16) & 1) == 1
    return Dict{String,Any}(
        "version" => "00", "traceId" => trace_id, "spanId" => span_id,
        "flags" => flags, "sampled" => sampled)
end

function format_traceparent(trace_id, span_id, flags="01")
    (trace_id isa AbstractString && _fullmatch(HEX32_RE, String(trace_id))) ||
        _invalid("trace-id must be 32 lowercase hex characters")
    _zero_hex(String(trace_id)) && _invalid("trace-id must not be all zero")
    (span_id isa AbstractString && _fullmatch(HEX16_RE, String(span_id))) ||
        _invalid("span-id must be 16 lowercase hex characters")
    _zero_hex(String(span_id)) && _invalid("span-id must not be all zero")
    (flags isa AbstractString && _fullmatch(TRACE_FLAGS_RE, String(flags))) ||
        _invalid("trace flags must be 2 lowercase hex characters")
    value = "00-$(String(trace_id))-$(String(span_id))-$(String(flags))"
    validate_traceparent(value)
    return value
end

function validate_tracestate(value)
    value === nothing && return Any[]
    value isa AbstractString || _invalid("tracestate must be a string")
    text = String(value)
    _has_control(text) && _invalid("tracestate contains control characters")
    _byte_len(text) > MAX_TRACESTATE_BYTES && _invalid("tracestate exceeds byte limit")
    isempty(strip(text)) && _invalid("tracestate must not be empty when present")
    members = split(text, ','; keepempty=true)
    length(members) > MAX_TRACESTATE_MEMBERS && _invalid("tracestate exceeds member limit")
    seen = Set{String}()
    parsed = Any[]
    for member in members
        item = String(strip(member))
        occursin("=", item) || _invalid("tracestate member missing '='")
        parts = split(item, '='; limit=2, keepempty=true)
        key = String(parts[1])
        val = String(parts[2])
        _fullmatch(TRACESTATE_KEY_RE, key) || _invalid("tracestate key invalid")
        key in seen && _invalid("duplicate tracestate key")
        (isempty(val) || !_fullmatch(TRACESTATE_VALUE_RE, val) ||
         startswith(val, " ") || endswith(val, " ")) &&
            _invalid("tracestate value invalid")
        push!(seen, key)
        push!(parsed, Dict{String,Any}("key" => key, "value" => val))
    end
    return parsed
end

function _format_tracestate(parsed)
    return join(["$(item["key"])=$(item["value"])" for item in parsed], ",")
end

function encode_observation(trace_id=nothing, span_id=nothing, flags="01",
                            tracestate=nothing, traceparent=nothing)
    if traceparent !== nothing
        parsed = validate_traceparent(traceparent)
        if trace_id !== nothing || span_id !== nothing
            _invalid("provide traceparent or trace_id/span_id, not both")
        end
        trace_id = parsed["traceId"]
        span_id = parsed["spanId"]
        flags = parsed["flags"]
    end
    traceparent_value = format_traceparent(trace_id, span_id, flags)
    headers = Dict{String,Any}("traceparent" => traceparent_value)
    if tracestate !== nothing
        parsed_state = validate_tracestate(tracestate)
        if !isempty(parsed_state)
            headers["tracestate"] = _format_tracestate(parsed_state)
        end
    end
    return headers
end

function decode_observation(headers)
    headers isa AbstractDict || _invalid("headers must be an object")
    lowered = Dict{String,String}()
    for (key, value) in headers
        (key isa AbstractString && value isa AbstractString) ||
            _invalid("header names and values must be strings")
        value_text = String(value)
        _has_control(value_text) && _invalid("header value contains control characters")
        lowered[lowercase(String(key))] = value_text
    end
    haskey(lowered, "traceparent") || _invalid("traceparent header is required")
    parsed = validate_traceparent(lowered["traceparent"])
    tracestate_raw = get(lowered, "tracestate", nothing)
    parsed_state = tracestate_raw === nothing ? Any[] : validate_tracestate(tracestate_raw)
    normalized_state = isempty(parsed_state) ? nothing : _format_tracestate(parsed_state)
    return Dict{String,Any}(
        "traceId" => parsed["traceId"],
        "spanId" => parsed["spanId"],
        "flags" => parsed["flags"],
        "sampled" => parsed["sampled"],
        "tracestate" => normalized_state,
    )
end

function encode_envelope(snapshot)
    validated = validate(snapshot)
    (haskey(validated, "runId") && haskey(validated, "rootRunId")) ||
        _invalid("propagated snapshot requires runId and rootRunId")
    envelope = Dict{String,Any}(
        "kind" => PROPAGATION_KIND,
        "version" => PROPAGATION_VERSION,
        "runId" => validated["runId"],
        "rootRunId" => validated["rootRunId"],
    )
    haskey(validated, "sessionId") && (envelope["sessionId"] = validated["sessionId"])
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef")
        haskey(validated, key) && (envelope[key] = project_ref(validated[key]))
    end
    if haskey(validated, "domainRefs")
        length(validated["domainRefs"]) > MAX_WORKER_ENVELOPE_DOMAIN_REFS &&
            _invalid("domainRefs exceeds propagation limit")
        envelope["domainRefs"] = Any[project_ref(ref) for ref in validated["domainRefs"]]
    end
    if haskey(validated, "causalLinks")
        length(validated["causalLinks"]) > MAX_PROPAGATION_CAUSAL_LINKS &&
            _invalid("causalLinks exceeds propagation limit")
        envelope["causalLinks"] = Any[
            Dict{String,Any}("type" => link["type"], "target" => project_ref(link["target"]))
            for link in validated["causalLinks"]
        ]
    end
    _byte_len(envelope) > MAX_ENVELOPE_BYTES && _invalid("envelope exceeds byte budget")
    return envelope
end

function decode_envelope(value)
    value isa AbstractDict || _invalid("envelope must be an object")
    for key in keys(value)
        key isa AbstractString || _invalid("envelope contains unknown fields")
        String(key) in ENVELOPE_KEYS || _invalid("envelope contains unknown fields")
    end
    (_get(value, "kind", nothing) == PROPAGATION_KIND &&
     _get(value, "version", nothing) == PROPAGATION_VERSION) ||
        _invalid("envelope kind or version mismatch")
    _byte_len(value) > MAX_ENVELOPE_BYTES && _invalid("envelope exceeds byte budget")
    snapshot = Dict{String,Any}()
    for key in ("runId", "rootRunId", "sessionId")
        haskey(value, key) && (snapshot[key] = value[key])
    end
    (haskey(snapshot, "runId") && haskey(snapshot, "rootRunId")) ||
        _invalid("envelope requires runId and rootRunId")
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef")
        haskey(value, key) && (snapshot[key] = value[key])
    end
    for (key, limit) in (("domainRefs", MAX_WORKER_ENVELOPE_DOMAIN_REFS),
                         ("causalLinks", MAX_PROPAGATION_CAUSAL_LINKS))
        if haskey(value, key)
            raw = value[key]
            (raw isa AbstractVector && length(raw) <= limit) ||
                _invalid("envelope $(key) exceeds propagation limit")
            snapshot[key] = _corr_copy(raw)
        end
    end
    validated = validate(snapshot, true)
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef")
        haskey(validated, key) && (validated[key]["verified"] = false)
    end
    for ref in get(validated, "domainRefs", Any[])
        ref["verified"] = false
    end
    for link in get(validated, "causalLinks", Any[])
        link["target"]["verified"] = false
    end
    return validated
end

function encode_worker(snapshot)
    envelope = encode_envelope(snapshot)
    encoded = canonical_json(envelope)
    _byte_len(encoded) > MAX_ENVELOPE_BYTES && _invalid("worker envelope exceeds byte budget")
    return encoded
end

function decode_worker(payload)
    payload isa AbstractString || _invalid("worker payload must be a JSON string")
    text = String(payload)
    _byte_len(text) > MAX_ENVELOPE_BYTES && _invalid("worker envelope exceeds byte budget")
    data = try
        JSON.parse(text)
    catch error
        _invalid("worker payload is not valid JSON")
    end
    return decode_envelope(data)
end

function encode_mcp_meta(snapshot)
    return Dict{String,Any}(MCP_META_KEY => encode_envelope(snapshot))
end

function decode_mcp_meta(meta)
    meta isa AbstractDict || _invalid("MCP _meta must be an object")
    haskey(meta, MCP_META_KEY) || _invalid("MCP _meta missing correlation entry")
    return decode_envelope(meta[MCP_META_KEY])
end

function adopt_context(incoming, local_run_id, session_id=nothing, host_scope_ref=nothing)
    inc = validate(incoming, true)
    haskey(inc, "runId") || _invalid("propagated context has no runId")
    run_id = validate_id(local_run_id)
    run_id == inc["runId"] && _invalid("adopted runId must differ from propagated runId")
    result = Dict{String,Any}("runId" => run_id, "rootRunId" => run_id)
    if session_id !== nothing
        result["sessionId"] = session_id
    elseif haskey(inc, "sessionId")
        result["sessionId"] = inc["sessionId"]
    end
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef")
        if haskey(inc, key)
            ref = project_ref(inc[key])
            ref["verified"] = false
            result[key] = ref
        end
    end
    if host_scope_ref !== nothing
        result["scopeRef"] = validate_ref(host_scope_ref, String["scope"], false)
    end
    if haskey(inc, "domainRefs")
        refs = Any[]
        incoming_refs = inc["domainRefs"]
        for ref in incoming_refs[1:min(length(incoming_refs), MAX_WORKER_ENVELOPE_DOMAIN_REFS)]
            item = project_ref(ref)
            item["verified"] = false
            push!(refs, item)
        end
        result["domainRefs"] = refs
    end
    links = Any[]
    for link in get(inc, "causalLinks", Any[])
        target = project_ref(link["target"])
        target["verified"] = false
        push!(links, Dict{String,Any}("type" => link["type"], "target" => target))
    end
    new_link = Dict{String,Any}(
        "type" => "links-run",
        "target" => Dict{String,Any}(
            "source" => "praxo-core", "type" => "run", "id" => inc["runId"], "verified" => false),
    )
    if !any(item -> _link_key(item) == _link_key(new_link), links)
        push!(links, new_link)
    end
    if !isempty(links)
        length(links) > MAX_CAUSAL_LINKS && _invalid("adopted causalLinks exceed snapshot limit")
        result["causalLinks"] = links
    end
    return validate(result)
end

function adopt_worker_context(payload, local_run_id, session_id=nothing,
                              host_scope_ref=nothing)
    return adopt_context(decode_worker(payload), local_run_id, session_id, host_scope_ref)
end

function adopt_mcp_context(meta, local_run_id, session_id=nothing, host_scope_ref=nothing)
    return adopt_context(decode_mcp_meta(meta), local_run_id, session_id, host_scope_ref)
end
