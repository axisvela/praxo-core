using JSON
using PraxoCore

const ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))


function check(condition::Bool, message::String)
    condition || error(message)
end

include(joinpath(@__DIR__, "core.jl"))
include(joinpath(@__DIR__, "contract.jl"))

function run_toolcall(input, expect)
    operation = Json.getstring(input, "operation", "")
    content = Json.getstring(input, "content", "")
    if operation == "strip"
        got = ToolCallParser.strip_markup(content)
        check(got == Json.getstring(expect, "text", ""), "strip: got $(got)")
        return
    end
    call = ToolCallParser.parse_toolcall(content)
    if Json.getbool(expect, "nil", false)
        check(call === nothing, "expected nil")
        return
    end
    check(call !== nothing, "expected a tool call")
    check(call.name == Json.getstring(expect, "name", ""), "name: got $(call.name)")
    expected = Json.getvalue(expect, "input", Dict{String,Any}())
    check(Json.equals(call.input, expected), "input mismatch")
end

function run_jsonschema(input, expect)
    errors = JsonSchema.validate(
        Json.getvalue(input, "schema", nothing),
        Json.getvalue(input, "data", nothing),
    )
    paths = sort([error.path for error in errors])
    expected = sort(String[
        item for item in Json.getarray(expect, "errorPaths") if item isa AbstractString
    ])
    check(isempty(errors) == Json.getbool(expect, "valid", false), "valid mismatch")
    check(paths == expected, "errorPaths: got $(paths)")
end

function run_plugin(input, expect)
    raw = Json.getstring(input, "raw", nothing)
    if raw === nothing
        raw = Json.stringify(Json.getvalue(input, "manifest", Dict{String,Any}()))
    end
    manifest = nothing
    try
        manifest = Plugin.parse_manifest(raw)
    catch
    end
    check((manifest !== nothing) == Json.getbool(expect, "valid", false), "valid mismatch")
    manifest === nothing && return
    id = Json.getstring(expect, "id", nothing)
    if id !== nothing
        check(manifest.id == id, "id: got $(manifest.id)")
    end
    kind = Json.getstring(expect, "kind", nothing)
    if kind !== nothing
        check(manifest.kind == kind, "kind: got $(manifest.kind)")
    end
end

function run_vector(group, vector)
    input = Json.getvalue(vector, "input", Dict{String,Any}())
    expect = Json.getvalue(vector, "expect", Dict{String,Any}())
    if group == "toolcall"
        run_toolcall(input, expect)
    elseif group == "jsonschema"
        run_jsonschema(input, expect)
    elseif group == "plugin"
        run_plugin(input, expect)
    elseif group == "memory"
        run_memory(input, expect)
    elseif group == "event"
        run_event(input, expect)
    elseif group == "stream"
        run_stream(expect)
    elseif group == "checkpoint"
        run_checkpoint(input, expect)
    elseif group == "policy"
        run_policy(input, expect)
    elseif group == "context"
        run_context(input, expect)
    elseif group == "middleware"
        run_middleware(input, expect)
    elseif group == "agent-loop"
        run_agent_loop(input, expect)
    end
end

function run_all(root=ROOT)
    version = PRAXO_CONTRACT_VERSION
    vectors_dir = try
        contract_vectors(root)
    catch error_value
        return ["contract: $(error_value)"]
    end
    required = [
        "agent-loop", "checkpoint", "context", "event", "jsonschema", "memory",
        "middleware", "plugin", "policy", "stream", "toolcall",
    ]
    failures = String[]
    seen = Dict{String,String}()
    groups = Set{String}()
    for file in sort(filter(name -> endswith(name, ".json"), readdir(vectors_dir)))
        name = replace(file, ".json" => "")
        path = joinpath(vectors_dir, file)
        file_data = try
            JSON.parse(read(path, String))
        catch
            push!(failures, "$(name): invalid vector file")
            continue
        end
        group = get(file_data, "group", "")
        if !(group in required)
            push!(failures, "$(name): unknown vector group")
            continue
        end
        push!(groups, group)
        get(file_data, "specVersion", "") == version ||
            push!(failures, "$(name): specVersion mismatch")
        name == group || push!(failures, "$(name): group mismatch")
        vectors = get(file_data, "vectors", Any[])
        isempty(vectors) && push!(failures, "$(group): empty vector group")
        for vector in vectors
            id = get(vector, "id", "")
            if haskey(seen, id)
                push!(failures, "$(group)/$(id): duplicate id with $(seen[id])")
            end
            seen[id] = group
            try
                run_vector(group, vector)
            catch error_value
                push!(failures, "$(group)/$(id): $(error_value)")
            end
        end
    end
    for group in required
        group in groups || push!(failures, "missing required vector group: $(group)")
    end
    return failures
end

function test_contract_selection()
    mktempdir() do work
        spec = joinpath(work, "spec")
        mkpath(joinpath(spec, "vectors"))
        check(!isempty(run_all(work)), "missing catalog accepted")
        source = contract_vectors(ROOT)
        for file in readdir(source)
            endswith(file, ".json") && cp(joinpath(source, file), joinpath(spec, "vectors", file))
        end
        write(joinpath(spec, "SPEC_VERSION"), "0.4.0")
        catalog = Dict(
            "schema" => 1,
            "versions" => Dict(
                "0.3.0" => Dict("status" => "supported", "vectors" => "vectors"),
                "0.4.0" => Dict("status" => "active", "vectors" => "new-vectors"),
            ),
        )
        catalog_path = joinpath(spec, "contract-versions.json")
        write(catalog_path, JSON.json(catalog))
        check(isempty(run_all(work)), "old contract followed global version")
        fixture = joinpath(spec, "vectors", "toolcall.json")
        original = JSON.parse(read(fixture, String))
        mutations = [
            "version" => data -> (data["specVersion"] = "9.0.0"),
            "unknown" => data -> (data["group"] = "unknown"),
            "empty" => data -> (data["vectors"] = Any[]),
            "duplicate" => data -> push!(data["vectors"], data["vectors"][1]),
        ]
        for (name, mutate) in mutations
            data = JSON.parse(JSON.json(original))
            mutate(data)
            write(fixture, JSON.json(data))
            check(!isempty(run_all(work)), "accepted mutation: $(name)")
        end
        rm(fixture)
        failures = run_all(work)
        check(any(failure -> startswith(failure, "missing required vector group:"), failures),
              "missing group accepted")
        for entry in Any[nothing, Dict("status" => "proposed"),
                         Dict("status" => "supported", "vectors" => ""),
                         Dict("status" => "supported", "vectors" => "..")]
            if entry === nothing
                delete!(catalog["versions"], "0.3.0")
            else
                catalog["versions"]["0.3.0"] = entry
            end
            write(catalog_path, JSON.json(catalog))
            failures = run_all(work)
            check(!isempty(failures) && startswith(failures[1], "contract:"),
                  "invalid contract accepted")
        end
        write(joinpath(spec, "SPEC_VERSION"), "9.0.0")
        failures = run_all(work)
        check(!isempty(failures) && startswith(failures[1], "contract:"),
              "catalog mismatch accepted")
    end
    println("contract selection self-tests passed")
end

test_contract_selection()
failures = run_all()
if isempty(failures)
    println("all spec vectors passed")
    exit(0)
end
for failure in failures
    println(stderr, failure)
end
exit(1)
