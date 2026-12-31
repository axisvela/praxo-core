const PRODUCT_TYPES = Dict{String,Dict{String,String}}(
    "nomivela" => Dict{String,String}(
        "registryAgent" => "registryAgent", "namespace" => "namespace",
        "instance" => "instance", "evidence" => "external"),
    "eidovela" => Dict{String,String}("verifiedContext" => "principal"),
    "symbivela" => Dict{String,String}(
        "approval" => "approval", "humanDecision" => "humanDecision"),
    "rheovela" => Dict{String,String}("process" => "process", "event" => "event"),
    "aegivela" => Dict{String,String}(
        "policyEvaluation" => "policyEvaluation", "policyDecision" => "policyDecision",
        "approval" => "approval", "grant" => "grant", "evidence" => "external"),
    "harmovela" => Dict{String,String}(
        "envelope" => "correlation", "event" => "event"),
    "kelivela" => Dict{String,String}(
        "sandbox" => "sandbox", "operation" => "operation"),
    "ontovela" => Dict{String,String}(
        "twin" => "twin", "assertion" => "assertion", "snapshot" => "snapshot",
        "effect" => "effect", "receipt" => "receipt"),
)

function _text(record, key::AbstractString, label::AbstractString="")
    value = _get(record, key, nothing)
    name = isempty(label) ? String(key) : String(label)
    (value isa AbstractString) || _invalid("$(name) must be a non-empty trimmed string")
    text = String(value)
    (isempty(text) || text != strip(text) || _has_control(text)) &&
        _invalid("$(name) must be a non-empty trimmed string")
    return text
end

function _record(value, label::AbstractString)
    value isa AbstractDict || _invalid("$(label) must be an object")
    return value
end

function map_ref(product, kind, record, trusted::Bool=false)
    product isa AbstractString || _invalid("unknown product: $(product)")
    product_text = String(product)
    haskey(PRODUCT_TYPES, product_text) || _invalid("unknown product: $(product_text)")
    mapping = PRODUCT_TYPES[product_text]
    (kind isa AbstractString && haskey(mapping, String(kind))) ||
        _invalid("unknown $(product_text) mapping kind: $(kind)")
    kind_text = String(kind)
    core_type = mapping[kind_text]
    data = _record(record, "product record")
    id_text = _text(data, "id")
    ref = Dict{String,Any}(
        "source" => product_text, "type" => core_type, "id" => id_text)
    if haskey(data, "version")
        ref["version"] = _text(data, "version")
    end
    if haskey(data, "verified") && !(data["verified"] isa Bool)
        _invalid("verified must be boolean")
    end
    verified = haskey(data, "verified") ? data["verified"] : false
    ref["verified"] = trusted ? verified : false
    return validate_ref(ref, String[core_type], !trusted)
end

function map_nomivela_evidence(record)
    data = _record(record, "NOMIVELA evidence")
    source = _text(data, "source", "evidence source")
    correlation_id = _text(data, "correlationId", "evidence correlationId")
    raw_id = _get(data, "id", nothing)
    evidence_id = _py_truthy(raw_id) ? raw_id : "$(source):$(correlation_id)"
    evidence_id isa AbstractString || _invalid("NOMIVELA evidence id must be a string")
    inner = Dict{String,Any}("id" => evidence_id)
    haskey(data, "version") && (inner["version"] = data["version"])
    return map_ref("nomivela", "evidence", inner, false)
end

function map_eidovela_context(record, profile)
    data = _record(record, "EIDOVELA verified context")
    (profile isa AbstractString && String(profile) in ("v2", "v3")) ||
        _invalid("EIDOVELA profile must be v2 or v3")
    profile_text = String(profile)
    issuer = _text(data, "issuer", "EIDOVELA issuer")
    subject = _get(data, "subjectRef", nothing)
    subject_id = if subject isa AbstractDict
        _text(subject, "id", "EIDOVELA subjectRef.id")
    elseif subject isa AbstractString
        _text(data, "subjectRef", "EIDOVELA subjectRef")
    else
        _invalid("EIDOVELA verified context requires subjectRef")
    end
    namespace = nothing
    if profile_text == "v3"
        haskey(data, "tenant_id") &&
            _invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
        namespace = _text(data, "namespace", "EIDOVELA v3 namespace")
    end
    ns_text = namespace === nothing ? "-" : namespace
    composite_id = "$(issuer):$(ns_text):$(subject_id)"
    principal = map_ref("eidovela", "verifiedContext", Dict{String,Any}(
        "id" => composite_id, "version" => profile_text,
        "verified" => _get(data, "verified", false),
    ), false)
    result = Dict{String,Any}(
        "profile" => profile_text, "issuer" => issuer,
        "principalRef" => principal, "namespace" => namespace)
    if profile_text == "v2" && haskey(data, "tenant_id")
        raw = data["tenant_id"]
        (!(raw isa AbstractString) || isempty(strip(String(raw)))) &&
            _invalid("EIDOVELA raw tenant_id invalid")
        result["rawTenantClaim"] = String(raw)
    end
    return result
end

function map_symbivela_record(record)
    data = _record(record, "SYMBIVELA record")
    kind = _get(data, "kind", nothing)
    if kind == "approval"
        identifier = _py_truthy(_get(data, "approval_id", nothing)) ?
            data["approval_id"] : _get(data, "id", nothing)
        inner = Dict{String,Any}("id" => identifier)
        haskey(data, "version") && (inner["version"] = data["version"])
        return map_ref("symbivela", "approval", inner, false)
    elseif kind == "humanDecision"
        identifier = _py_truthy(_get(data, "decision_id", nothing)) ?
            data["decision_id"] : _get(data, "id", nothing)
        inner = Dict{String,Any}("id" => identifier)
        haskey(data, "version") && (inner["version"] = data["version"])
        return map_ref("symbivela", "humanDecision", inner, false)
    end
    _invalid("unknown SYMBIVELA mapping kind")
end

function map_rheovela_record(record)
    data = _record(record, "RHEOVELA record")
    kind = _get(data, "kind", nothing)
    if kind == "process"
        identifier = _py_truthy(_get(data, "stream_id", nothing)) ?
            data["stream_id"] : _get(data, "id", nothing)
        ref = map_ref("rheovela", "process", Dict{String,Any}("id" => identifier), false)
    elseif kind == "event"
        ref = map_ref("rheovela", "event",
                      Dict{String,Any}("id" => _text(data, "id")), false)
    else
        _invalid("unknown RHEOVELA mapping kind")
    end
    return Dict{String,Any}("ref" => ref, "orderingAuthority" => "rheovela")
end

function map_aegivela_record(record)
    data = _record(record, "AEGIVELA record")
    kind = _text(data, "kind")
    kind in ("policyEvaluation", "policyDecision", "approval", "grant", "evidence") ||
        _invalid("unknown AEGIVELA mapping kind")
    inner = Dict{String,Any}("id" => _get(data, "id", nothing))
    haskey(data, "version") && (inner["version"] = data["version"])
    ref = map_ref("aegivela", kind, inner, false)
    return Dict{String,Any}("ref" => ref)
end

function map_harmovela_envelope(record)
    data = _record(record, "Harmovela envelope")
    envelope_id = _text(data, "id")
    _text(data, "source")
    event_ref = map_ref("harmovela", "event", Dict{String,Any}("id" => envelope_id), false)
    result = Dict{String,Any}("eventRef" => event_ref, "causalLinks" => Any[])
    if haskey(data, "correlation_id")
        result["correlationRef"] = Dict{String,Any}(
            "source" => "harmovela", "type" => "correlation",
            "id" => _text(data, "correlation_id"), "verified" => false)
    end
    if haskey(data, "causation_id")
        push!(result["causalLinks"], Dict{String,Any}(
            "type" => "triggered-by",
            "target" => Dict{String,Any}(
                "source" => "harmovela", "type" => "event",
                "id" => _text(data, "causation_id"), "verified" => false)))
    end
    return result
end

function _validate_observed(record, label::AbstractString)
    _get(record, "sourceVerified", nothing) === true ||
        _invalid("$(label): observed state requires sourceVerified")
    _get(record, "sourceClass", nothing) == "independent-observer" ||
        _invalid("$(label): observed state requires independent-observer")
    evidence = _get(record, "evidenceRef", nothing)
    (evidence isa AbstractDict && !isempty(evidence)) ||
        _invalid("$(label): observed state requires evidenceRef")
    validate_ref(evidence)
    return nothing
end

function map_ontovela_assertion(record)
    data = _record(record, "ONTOVELA StateAssertion")
    assertion_id = _text(data, "id")
    _text(data, "source")
    state_kind = _text(data, "stateKind")
    state_kind in WORLD_STATE_KINDS || _invalid("ONTOVELA stateKind not in frozen enum")
    basis_status = haskey(data, "basisStatus") ? data["basisStatus"] : "ready"
    (basis_status isa AbstractString && String(basis_status) in WORLD_BASIS_STATUSES) ||
        _invalid("ONTOVELA basisStatus not in frozen enum")
    basis_text = String(basis_status)
    if basis_text == "ready" && !(state_kind in REAL_BASIS_ALLOWED_KINDS)
        _invalid("ONTOVELA ready basis requires observed, reported or derived state")
    end
    if state_kind == "observed"
        _validate_observed(data, "ONTOVELA assertion")
    end
    ref = map_ref("ontovela", "assertion", Dict{String,Any}("id" => assertion_id), false)
    result = Dict{String,Any}(
        "assertionRef" => ref, "stateKind" => state_kind, "basisStatus" => basis_text)
    if haskey(data, "evidenceRef")
        result["evidenceRef"] = validate_ref(data["evidenceRef"], nothing, true)
    end
    return result
end

function map_ontovela_effect(record)
    data = _record(record, "ONTOVELA effect")
    effect_id = _text(data, "effectId")
    state_kind = _text(data, "stateKind")
    state_kind in WORLD_STATE_KINDS ||
        _invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
    if state_kind == "observed"
        _validate_observed(data, "ONTOVELA effect")
    end
    evidence = _get(data, "evidenceRef", nothing)
    evidence isa AbstractDict || _invalid("ONTOVELA effect requires evidenceRef")
    effect_ref = map_ref("ontovela", "effect", Dict{String,Any}("id" => effect_id), false)
    raw_assertion = _get(data, "assertionId", nothing)
    assertion_id = _py_truthy(raw_assertion) ? raw_assertion : "effect:$(effect_id)"
    assertion_id isa AbstractString || _invalid("ONTOVELA assertionId must be a string")
    assertion_ref = map_ref("ontovela", "assertion",
                            Dict{String,Any}("id" => assertion_id), false)
    return Dict{String,Any}(
        "effectRef" => effect_ref,
        "assertionRef" => assertion_ref,
        "stateKind" => state_kind,
        "evidenceRef" => validate_ref(evidence, nothing, true),
    )
end

function map_kelivela_record(record)
    data = _record(record, "Kelivela record")
    kind = _get(data, "kind", nothing)
    if kind == "sandbox"
        ref = map_ref("kelivela", "sandbox",
                      Dict{String,Any}("id" => _text(data, "id")), false)
    elseif kind == "operation"
        ref = map_ref("kelivela", "operation",
                      Dict{String,Any}("id" => _text(data, "id")), false)
    else
        _invalid("unknown Kelivela mapping kind")
    end
    return Dict{String,Any}("ref" => ref)
end
