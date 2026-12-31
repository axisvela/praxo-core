function validate_ref(value, expected_types=nothing, untrusted::Bool=false)
    value isa AbstractDict || _invalid("ref must be an object")
    allowed = Set(String["source", "type", "id", "version", "verified"])
    for key in keys(value)
        key isa AbstractString || _invalid("ref contains unknown fields")
        String(key) in allowed || _invalid("ref contains unknown fields")
    end
    source = _get(value, "source", nothing)
    rtype = _get(value, "type", nothing)
    rid = _get(value, "id", nothing)
    (source isa AbstractString && _fullmatch(SOURCE_RE, String(source))) ||
        _invalid("ref source invalid")
    (rtype isa AbstractString && String(rtype) in REF_TYPES &&
     _fullmatch(REF_TYPE_RE, String(rtype))) ||
        _invalid("ref type not in frozen enum")
    type_text = String(rtype)
    if expected_types !== nothing && !(type_text in expected_types)
        _invalid("ref type not allowed for this field or edge")
    end
    (rid isa AbstractString) || _invalid("ref id invalid")
    id_text = String(rid)
    (isempty(id_text) || id_text != strip(id_text) ||
     length(id_text) > MAX_REF_ID_LENGTH || _has_control(id_text)) &&
        _invalid("ref id invalid")
    result = Dict{String,Any}(
        "source" => String(source), "type" => type_text, "id" => id_text)
    if haskey(value, "version")
        version = value["version"]
        (version isa AbstractString && !isempty(version) &&
         length(String(version)) <= MAX_REF_VERSION_LENGTH &&
         !_has_control(String(version))) || _invalid("ref version invalid")
        result["version"] = String(version)
    end
    verified = haskey(value, "verified") ? value["verified"] : false
    verified isa Bool || _invalid("ref verified must be a boolean")
    result["verified"] = untrusted ? false : verified
    return result
end

function validate_link(value, untrusted::Bool=false)
    value isa AbstractDict || _invalid("causal link must have exactly type and target")
    names = String[]
    for key in keys(value)
        key isa AbstractString || _invalid("causal link must have exactly type and target")
        push!(names, String(key))
    end
    (length(names) == 2 && "type" in names && "target" in names) ||
        _invalid("causal link must have exactly type and target")
    ltype = _get(value, "type", nothing)
    (ltype isa AbstractString && haskey(CAUSAL_EDGES, String(ltype))) ||
        _invalid("causal edge type not in frozen enum")
    type_text = String(ltype)
    target = validate_ref(_get(value, "target", nothing), CAUSAL_EDGES[type_text], untrusted)
    return Dict{String,Any}("type" => type_text, "target" => target)
end

function _validate_session_id(value)
    value isa AbstractString || _invalid("sessionId invalid")
    text = String(value)
    (isempty(text) || length(text) > MAX_SESSION_ID_LENGTH ||
     text != strip(text) || _has_control(text)) && _invalid("sessionId invalid")
    return text
end

function validate(value, untrusted::Bool=false)
    value isa AbstractDict || _invalid("snapshot must be an object")
    for key in keys(value)
        key isa AbstractString || _invalid("snapshot contains unknown fields")
        String(key) in SNAPSHOT_FIELDS || _invalid("snapshot contains unknown fields")
    end
    result = Dict{String,Any}()
    for key in SNAPSHOT_STRING_FIELDS
        if haskey(value, key)
            item = value[key]
            if key == "sessionId"
                result[key] = _validate_session_id(item)
            else
                result[key] = validate_id(item)
            end
        end
    end
    if haskey(result, "runId") && haskey(result, "parentRunId") &&
       result["runId"] == result["parentRunId"]
        _invalid("run cannot be its own parent")
    end
    for (key, allowed_types) in SNAPSHOT_REF_FIELDS
        if haskey(value, key)
            value[key] === nothing && _invalid("$(key) must be omitted when absent, not null")
            result[key] = validate_ref(value[key], allowed_types, untrusted)
        end
    end
    if haskey(value, "domainRefs")
        raw = value["domainRefs"]
        (raw isa AbstractVector && length(raw) <= MAX_DOMAIN_REFS) ||
            _invalid("domainRefs exceeds limit")
        merged = Dict{Any,Any}()
        order = Any[]
        for item in raw
            ref = validate_ref(item, nothing, untrusted)
            key = _ref_key(ref)
            if !haskey(merged, key)
                merged[key] = ref
                push!(order, key)
            end
        end
        if !isempty(order)
            result["domainRefs"] = Any[merged[key] for key in order]
        end
    end
    if haskey(value, "causalLinks")
        raw = value["causalLinks"]
        (raw isa AbstractVector && length(raw) <= MAX_CAUSAL_LINKS) ||
            _invalid("causalLinks exceeds limit")
        merged = Dict{Any,Any}()
        order = Any[]
        for item in raw
            link = validate_link(item, untrusted)
            key = _link_key(link)
            if !haskey(merged, key)
                merged[key] = link
                push!(order, key)
            end
        end
        if !isempty(order)
            result["causalLinks"] = Any[merged[key] for key in order]
        end
    end
    _byte_len(result) > MAX_SNAPSHOT_BYTES && _invalid("snapshot exceeds byte budget")
    return _corr_copy(result)
end

validate_untrusted(snapshot) = validate(snapshot, true)

function _copy_valid(snapshot)
    return _corr_copy(validate(snapshot))
end

function start_run(parent, run_id, session_id=nothing, host=nothing)
    run_id_text = validate_id(run_id)
    host_data = host === nothing ? Dict{String,Any}() : host
    host_data isa AbstractDict || _invalid("host context must be an object")
    for key in keys(host_data)
        key isa AbstractString || _invalid("host context contains non-host keys")
        String(key) in keys(HOST_REF_FIELDS) || _invalid("host context contains non-host keys")
    end
    host_refs = Dict{String,Any}()
    for (key, item) in host_data
        key_text = String(key)
        host_refs[key_text] = validate_ref(item, HOST_REF_FIELDS[key_text], false)
    end
    if parent === nothing
        result = Dict{String,Any}("runId" => run_id_text, "rootRunId" => run_id_text)
        session_id !== nothing && (result["sessionId"] = session_id)
    else
        p = _copy_valid(parent)
        haskey(p, "runId") || _invalid("parent run has no runId")
        p["runId"] == run_id_text && _invalid("spawn runId must differ from parent runId")
        root = haskey(p, "rootRunId") && p["rootRunId"] != "" ? p["rootRunId"] : p["runId"]
        result = Dict{String,Any}(
            "runId" => run_id_text, "rootRunId" => root, "parentRunId" => p["runId"])
        for key in ("scopeRef", "correlationRef", "processRef", "sessionRef")
            haskey(p, key) && (result[key] = _corr_copy(p[key]))
        end
        if session_id === nothing && haskey(p, "sessionId")
            result["sessionId"] = p["sessionId"]
        end
        session_id !== nothing && (result["sessionId"] = session_id)
    end
    for (key, ref) in host_refs
        result[key] = ref
    end
    return validate(result)
end

function start_action(snapshot, action_id)
    result = _copy_valid(snapshot)
    result["actionId"] = validate_id(action_id)
    delete!(result, "attemptId")
    return validate(result)
end

function start_attempt(snapshot, attempt_id)
    result = _copy_valid(snapshot)
    haskey(result, "actionId") || _invalid("attempt requires actionId")
    attempt_text = validate_id(attempt_id)
    if haskey(result, "attemptId") && result["attemptId"] == attempt_text
        _invalid("attemptId must be fresh per dispatch")
    end
    result["attemptId"] = attempt_text
    return validate(result)
end

function authorize_retry(data)
    data isa AbstractDict || _invalid("retry input must be an object")
    certainty = _get(data, "effectCertainty", nothing)
    (certainty isa AbstractString && String(certainty) in EFFECT_CERTAINTIES) ||
        _invalid("unknown effectCertainty")
    certainty_text = String(certainty)
    bool_keys = ("idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent")
    for key in bool_keys
        if haskey(data, key) && !(data[key] isa Bool)
            _invalid("$(key) must be boolean")
        end
    end
    idempotent = _get(data, "idempotent", false)
    has_key = _get(data, "hasIdempotencyKey", false)
    reconciled = _get(data, "reconciled", false)
    absent = _get(data, "effectConfirmedAbsent", false)
    if certainty_text == "committed"
        return Dict{String,Any}("allowRetry" => false, "reason" => "committed-effect")
    elseif certainty_text in ("not-started", "proven-no-effect")
        return Dict{String,Any}("allowRetry" => true, "reason" => "no-effect-evidence")
    elseif reconciled && absent
        return Dict{String,Any}("allowRetry" => true, "reason" => "reconciled-absent")
    elseif idempotent && has_key
        return Dict{String,Any}("allowRetry" => true, "reason" => "idempotency-key")
    end
    return Dict{String,Any}("allowRetry" => false, "reason" => "unknown-effect-no-idempotency")
end

function resume_run(previous, new_run_id, checkpoint_ref=nothing,
                    relation="resume-of", host_scope_ref=nothing)
    p = _copy_valid(previous)
    haskey(p, "runId") || _invalid("previous run has no runId")
    run_id_text = validate_id(new_run_id)
    run_id_text == p["runId"] && _invalid("resume must mint a new runId")
    (relation isa AbstractString && String(relation) in ("resume-of", "retry-of")) ||
        _invalid("resume relation must be resume-of or retry-of")
    relation_text = String(relation)
    result = Dict{String,Any}("runId" => run_id_text, "rootRunId" => run_id_text)
    links = Any[Dict{String,Any}(
        "type" => relation_text,
        "target" => Dict{String,Any}(
            "source" => "praxo-core", "type" => "run", "id" => p["runId"], "verified" => true),
    )]
    if checkpoint_ref !== nothing
        cref = validate_ref(checkpoint_ref, String["checkpoint"], false)
        result["checkpointRef"] = cref
        push!(links, Dict{String,Any}("type" => relation_text, "target" => cref))
    end
    result["causalLinks"] = links
    for key in ("sessionId", "correlationRef", "processRef")
        haskey(p, key) && (result[key] = _corr_copy(p[key]))
    end
    if host_scope_ref !== nothing
        result["scopeRef"] = validate_ref(host_scope_ref, String["scope"], false)
    end
    return validate(result)
end

function add_causal_link(snapshot, link, untrusted::Bool=false)
    result = _copy_valid(snapshot)
    item = validate_link(link, untrusted)
    links = haskey(result, "causalLinks") ? result["causalLinks"] : Any[]
    key = _link_key(item)
    if any(existing -> _link_key(existing) == key, links)
        return validate(result)
    end
    length(links) >= MAX_CAUSAL_LINKS && _invalid("causalLinks limit reached")
    result["causalLinks"] = Any[links..., item]
    return validate(result)
end

function add_domain_ref(snapshot, ref, untrusted::Bool=false)
    result = _copy_valid(snapshot)
    item = validate_ref(ref, nothing, untrusted)
    refs = haskey(result, "domainRefs") ? result["domainRefs"] : Any[]
    key = _ref_key(item)
    for (index, existing) in enumerate(refs)
        if _ref_key(existing) == key
            updated = _corr_copy(existing)
            updated["verified"] = existing["verified"] && item["verified"]
            refs[index] = updated
            result["domainRefs"] = refs
            return validate(result)
        end
    end
    length(refs) >= MAX_DOMAIN_REFS && _invalid("domainRefs limit reached")
    result["domainRefs"] = Any[refs..., item]
    return validate(result)
end

function _merge_ref_pair(a, b)
    merged = _corr_copy(b)
    merged["verified"] = (a["verified"] === true) && (b["verified"] === true)
    return merged
end

function resolve_context(explicit, ambient, untrusted_explicit::Bool=false)
    (explicit === nothing && ambient === nothing) && _invalid("no context provided")
    a = ambient === nothing ? nothing : _copy_valid(ambient)
    e = explicit === nothing ? nothing : validate(explicit, untrusted_explicit)
    e === nothing && return _corr_copy(a)
    a === nothing && return _corr_copy(e)
    for key in ("runId", "rootRunId", "sessionId", "parentRunId")
        if haskey(a, key) && haskey(e, key) && a[key] != e[key]
            _conflict("explicit and ambient disagree on $(key)")
        end
    end
    ref_fields = ("scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef")
    for key in ref_fields
        if haskey(a, key) && haskey(e, key) && _ref_key(a[key]) != _ref_key(e[key])
            _conflict("explicit and ambient disagree on $(key)")
        end
    end
    merged = _corr_copy(a)
    for key in ("runId", "rootRunId", "sessionId", "parentRunId")
        if !haskey(merged, key) && haskey(e, key)
            merged[key] = e[key]
        end
    end
    for key in ("actionId", "attemptId")
        if haskey(e, key)
            merged[key] = e[key]
        elseif haskey(a, key)
            merged[key] = a[key]
        end
    end
    for key in ref_fields
        if haskey(a, key) && haskey(e, key)
            merged[key] = _merge_ref_pair(a[key], e[key])
        elseif haskey(e, key)
            merged[key] = _corr_copy(e[key])
        end
    end
    domain_keys = Dict{Any,Any}()
    domain_order = Any[]
    for ref in get(a, "domainRefs", Any[])
        key = _ref_key(ref)
        if !haskey(domain_keys, key)
            push!(domain_order, key)
        end
        domain_keys[key] = _corr_copy(ref)
    end
    for ref in get(e, "domainRefs", Any[])
        key = _ref_key(ref)
        if haskey(domain_keys, key)
            domain_keys[key]["verified"] = domain_keys[key]["verified"] || ref["verified"]
        else
            push!(domain_order, key)
            domain_keys[key] = _corr_copy(ref)
        end
    end
    if !isempty(domain_order)
        merged["domainRefs"] = Any[domain_keys[key] for key in domain_order]
    end
    links = Dict{Any,Any}()
    link_order = Any[]
    for link in vcat(get(a, "causalLinks", Any[]), get(e, "causalLinks", Any[]))
        key = _link_key(link)
        if !haskey(links, key)
            push!(link_order, key)
        end
        links[key] = _corr_copy(link)
    end
    if !isempty(link_order)
        merged["causalLinks"] = Any[links[key] for key in link_order]
    end
    return validate(merged)
end

function project(snapshot, include_scope_ref::Bool=false, include_domain_refs::Bool=false)
    snap = _copy_valid(snapshot)
    result = Dict{String,Any}("specVersion" => SUPPORTED_CONTRACT)
    for key in SNAPSHOT_STRING_FIELDS
        haskey(snap, key) && (result[key] = snap[key])
    end
    for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef")
        haskey(snap, key) && (result[key] = project_ref(snap[key]))
    end
    if include_scope_ref && haskey(snap, "scopeRef")
        result["scopeRef"] = project_ref(snap["scopeRef"])
    end
    if include_domain_refs && haskey(snap, "domainRefs")
        result["domainRefs"] = Any[project_ref(ref) for ref in snap["domainRefs"]]
    end
    if haskey(snap, "causalLinks")
        result["causalLinks"] = Any[
            Dict{String,Any}("type" => link["type"], "target" => project_ref(link["target"]))
            for link in snap["causalLinks"]
        ]
    end
    return result
end
