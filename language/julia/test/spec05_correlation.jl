using Test
using JSON
using PraxoCore

const COR = PraxoCore.Correlation
function spec05_spec_root()
    configured = get(ENV, "PRAXO_SPEC_ROOT", "")
    !isempty(configured) && return abspath(configured)
    directory = abspath(@__DIR__)
    for _ in 1:8
        candidate = joinpath(directory, "spec")
        isfile(joinpath(candidate, "contract-0.5.0", "correlation.json")) && return candidate
        parent = dirname(directory)
        parent == directory && break
        directory = parent
    end
    error("SPEC05: contract fixtures missing")
end

const SPEC05_ROOT = joinpath(spec05_spec_root(), "contract-0.5.0")

function spec05_read(name)
    return JSON.parse(read(joinpath(SPEC05_ROOT, name), String))
end

function spec05_get(data, key, default=nothing)
    data isa AbstractDict && haskey(data, key) ? data[key] : default
end

function spec05_code(fn)
    try
        fn()
    catch error
        error isa PraxoError || rethrow()
        return error.code
    end
    return "ok"
end

function spec05_op(op::String, data)
    if op == "validate"
        return COR.validate(spec05_get(data, "snapshot"),
                            spec05_get(data, "untrusted", false) === true)
    elseif op == "start_run"
        return COR.start_run(spec05_get(data, "parent"),
                             spec05_get(data, "run_id"),
                             spec05_get(data, "session_id"),
                             spec05_get(data, "host"))
    elseif op == "start_action"
        return COR.start_action(spec05_get(data, "snapshot"),
                                spec05_get(data, "action_id"))
    elseif op == "start_attempt"
        return COR.start_attempt(spec05_get(data, "snapshot"),
                                 spec05_get(data, "attempt_id"))
    elseif op == "authorize_retry"
        return COR.authorize_retry(data)
    elseif op == "resume_run"
        return COR.resume_run(spec05_get(data, "previous"),
                              spec05_get(data, "new_run_id"),
                              spec05_get(data, "checkpoint_ref"),
                              spec05_get(data, "relation", "resume-of"),
                              spec05_get(data, "host_scope_ref"))
    elseif op == "add_causal_link"
        return COR.add_causal_link(spec05_get(data, "snapshot"),
                                   spec05_get(data, "link"),
                                   spec05_get(data, "untrusted", false) === true)
    elseif op == "add_domain_ref"
        return COR.add_domain_ref(spec05_get(data, "snapshot"),
                                  spec05_get(data, "ref"),
                                  spec05_get(data, "untrusted", false) === true)
    elseif op == "resolve_context"
        return COR.resolve_context(spec05_get(data, "explicit"),
                                   spec05_get(data, "ambient"),
                                   spec05_get(data, "untrusted_explicit", false) === true)
    elseif op == "project"
        return COR.project(spec05_get(data, "snapshot"),
                           spec05_get(data, "include_scope_ref", false) === true,
                           spec05_get(data, "include_domain_refs", false) === true)
    elseif op == "validate_traceparent"
        return COR.validate_traceparent(data)
    elseif op == "format_traceparent"
        return COR.format_traceparent(spec05_get(data, "trace_id"),
                                      spec05_get(data, "span_id"),
                                      spec05_get(data, "flags", "01"))
    elseif op == "validate_tracestate"
        return COR.validate_tracestate(data)
    elseif op == "encode_observation"
        return COR.encode_observation(spec05_get(data, "trace_id"),
                                      spec05_get(data, "span_id"),
                                      spec05_get(data, "flags", "01"),
                                      spec05_get(data, "tracestate"),
                                      spec05_get(data, "traceparent"))
    elseif op == "decode_observation"
        return COR.decode_observation(data)
    elseif op == "encode_envelope"
        return COR.encode_envelope(spec05_get(data, "snapshot"))
    elseif op == "decode_envelope"
        return COR.decode_envelope(data)
    elseif op == "encode_worker"
        return COR.encode_worker(spec05_get(data, "snapshot"))
    elseif op == "decode_worker"
        return COR.decode_worker(spec05_get(data, "payload"))
    elseif op == "encode_mcp_meta"
        return COR.encode_mcp_meta(spec05_get(data, "snapshot"))
    elseif op == "decode_mcp_meta"
        return COR.decode_mcp_meta(data)
    elseif op == "adopt_worker_context"
        return COR.adopt_worker_context(spec05_get(data, "payload"),
                                        spec05_get(data, "local_run_id"),
                                        spec05_get(data, "session_id"),
                                        spec05_get(data, "host_scope_ref"))
    elseif op == "adopt_mcp_context"
        return COR.adopt_mcp_context(spec05_get(data, "meta"),
                                     spec05_get(data, "local_run_id"),
                                     spec05_get(data, "session_id"),
                                     spec05_get(data, "host_scope_ref"))
    elseif op == "map_ref"
        return COR.map_ref(spec05_get(data, "product"),
                           spec05_get(data, "kind"),
                           spec05_get(data, "record"),
                           spec05_get(data, "trusted", false) === true)
    elseif op == "map_nomivela_evidence"
        return COR.map_nomivela_evidence(spec05_get(data, "record"))
    elseif op == "map_eidovela_context"
        return COR.map_eidovela_context(spec05_get(data, "record"),
                                        spec05_get(data, "profile"))
    elseif op == "map_symbivela_record"
        return COR.map_symbivela_record(spec05_get(data, "record"))
    elseif op == "map_rheovela_record"
        return COR.map_rheovela_record(spec05_get(data, "record"))
    elseif op == "map_aegivela_record"
        return COR.map_aegivela_record(spec05_get(data, "record"))
    elseif op == "map_harmovela_envelope"
        return COR.map_harmovela_envelope(spec05_get(data, "record"))
    elseif op == "map_ontovela_assertion"
        return COR.map_ontovela_assertion(spec05_get(data, "record"))
    elseif op == "map_ontovela_effect"
        return COR.map_ontovela_effect(spec05_get(data, "record"))
    elseif op == "map_kelivela_record"
        return COR.map_kelivela_record(spec05_get(data, "record"))
    end
    error("unknown vector op: $(op)")
end

function spec05_execute(case)
    op = String(case["op"])
    data = case["input"]
    try
        return Dict{String,Any}("ok" => true, "result" => spec05_op(op, data))
    catch error
        error isa PraxoError || rethrow()
        return Dict{String,Any}("ok" => false, "code" => error.code)
    end
end

function spec05_run_vectors()
    total = 0
    for name in ("correlation.json", "propagation.json", "mapping.json")
        fixture = spec05_read(name)
        fixture["specVersion"] == "0.5.0" || error("specVersion mismatch")
        for case in fixture["cases"]
            actual = spec05_execute(case)
            Json.equals(actual, case["expect"]) ||
                error("$(name)/$(case["id"]): expected $(case["expect"]), got $(actual)")
            total += 1
        end
    end
    @test total == 56
end

include(joinpath(@__DIR__, "spec05_correlation_cor.jl"))

@testset "SPEC 0.5.0 execution correlation" begin
    spec05_run_vectors()
    spec05_run_cor()
    @test occursin(PraxoCore.Correlation.UUIDV4_RE, COR.new_id())
end
