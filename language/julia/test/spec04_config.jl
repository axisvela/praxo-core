if !isdefined(Main, :PortableConfig)
    include(joinpath(@__DIR__, "..", "tool", "portable_config.jl"))
end

function spec04_manifest_bytes(path::String)
    raw = read(path)
    if isvalid(String, raw)
        text = replace(String(raw),
            "\"contractVersion\": \"0.3.0\"" =>
            "\"contractVersion\": \"0.4.0\"")
        return collect(codeunits(text))
    end
    raw
end

function spec04_config_tests()
    spec_root = spec04_spec_root()
    portable_root = joinpath(spec_root, "portable-config")
    manifest = spec04_fixture("contract-0.4.0/config-manifest.json")
    cases = manifest["cases"]
    check04(length(cases) == 40, "config manifest cardinality")
    observed = Set{String}()
    required_pairs = Set{String}()
    host = spec04_bindings()
    count = 0
    for raw_case in cases
        item = raw_case
        path = joinpath(portable_root, String(item["file"]))
        isfile(path) || error("SPEC04: missing portable config fixture $(path)")
        data = spec04_manifest_bytes(path)
        handle = nothing
        diagnostics = Contract04.Diagnostic[]
        caught = nothing
        try
            handle = Contract04.load(data, host;
                host_allow_no_policy=item["hostAllowNoPolicy"] === true)
        catch error
            error isa Contract04.ConfigError || rethrow()
            caught = error
            diagnostics = error.diagnostics
        end
        keys = Set("$(entry.stage)/$(entry.code)" for entry in diagnostics)
        union!(observed, keys)
        if item["valid"] === true
            check04(handle !== nothing && caught === nothing,
                "unexpected invalid $(item["file"]): $(collect(keys))")
            result = Contract04.run(handle, Session("manifest"), "go")
            check04(result.output == "done", "valid native run $(item["file"])")
            cleanup = Contract04.release(handle)
            check04(isempty(cleanup), "cleanup $(item["file"])")
        else
            check04(handle === nothing && caught !== nothing,
                "unexpected valid $(item["file"])")
            for expected in item["expect"]
                key = "$(expected["stage"])/$(expected["code"])"
                push!(required_pairs, key)
                check04(key in keys,
                    "$(item["file"]) missing $(key); got $(collect(keys))")
            end
        end
        count += 1
    end
    check04(count == 40, "manifest count")
    check04(required_pairs ⊆ observed, "observed diagnostics missing required pairs")
    scenarios = spec04_configuration_scenarios()
    legacy_ok = spec04_legacy_isolation()
    edges = spec04_config_edges()
    spec04_config_allow_deny_frozen()
    println("spec04 config manifest=$(count) scenarios=$(scenarios) passed; " *
            "legacy isolation=$(legacy_ok) passed")
    println("spec04 config lifecycle/strictness tests=$(edges) passed")
    nothing
end

function spec04_configuration_scenarios()
    fixture = spec04_fixture("contract-0.4.0/configuration.json")
    binding_spec = fixture["binding"]
    scenarios = 0
    for raw_case in fixture["cases"]
        item = raw_case
        document = copy04(fixture["document"])
        server = document["mcpServers"][1]
        haskey(item, "required") &&
            (server["required"] = item["required"])
        haskey(item, "inlineCommand") &&
            (server["command"] = item["inlineCommand"])
        mode = String(item["bindings"])
        resolver = (id, binding) -> begin
            mode == "absent" && return nothing
            binding_id = mode == "mismatched" ? "mcp.other.v1" :
                String(binding_spec["binding"])
            caps = mode == "missing-capability" ? ["tools.list"] :
                String[String(cap) for cap in binding_spec["capabilities"]]
            Contract04.McpServerBinding(String(binding_spec["id"]), binding_id;
                             capabilities=caps)
        end
        host_caps = String[String(cap) for cap in
            get(item, "hostCapabilities", Any["final-tool-reauthorization"])]
        host = spec04_bindings(;
            supports_capability=id -> String(id) in host_caps,
            mcp_server=resolver)
        installed = String(get(item, "installedContract", "0.4.0"))
        actual = nothing
        try
            handle = Contract04.load(Json.stringify(document), host;
                installed_contract=installed)
            skipped = copy(handle.report.skipped_mcp_servers)
            Contract04.release(handle)
            actual = Dict{String,Any}("decision" => "accepted",
                                      "skipped" => skipped)
        catch error
            error isa Contract04.ConfigError || rethrow()
            primary = Contract04.primary_code(error)
            decision = if primary == "CONFIG_CONTRACT_UNSUPPORTED"
                "contract-denied"
            elseif primary == "CONFIG_CAPABILITY_UNSUPPORTED"
                "capability-denied"
            elseif primary == "CONFIG_SCHEMA_INVALID" ||
                   startswith(primary, "CONFIG_JSON_")
                "schema-denied"
            else
                "binding-denied"
            end
            actual = Dict{String,Any}("decision" => decision, "skipped" => String[])
        end
        equal04(actual, item["expect"], String(item["id"]))
        scenarios += 1
    end
    scenarios
end

function spec04_legacy_isolation()
    fixture = spec04_fixture("contract-0.4.0/configuration.json")
    new_raw = Json.stringify(fixture["document"])
    diagnostics = PortableConfig.validate(new_raw)
    check04(any(entry -> entry.code == "CONFIG_CONTRACT_UNSUPPORTED",
                diagnostics),
        "legacy validate rejects 0.4.0")
    model_calls = Ref(0)
    legacy_bindings = PortableConfig.Bindings(
        (adapter, name) -> (model_calls[] += 1; StaticModel("done")),
        (name, binding) -> FuncTool(name, name, args -> args),
        binding -> Spec04AllowPolicy(),
        id -> true,
        id -> false,
        (id, config) -> nothing,
    )
    rejected = try
        PortableConfig.load(new_raw, legacy_bindings)
        nothing
    catch error
        error
    end
    check04(rejected isa PortableConfig.ConfigError,
            "legacy load rejects 0.4.0")
    check04(any(entry -> entry.code == "CONFIG_CONTRACT_UNSUPPORTED",
                rejected.diagnostics),
        "legacy rejection diagnostic")
    check04(model_calls[] == 0, "legacy rejects before model resolution")
    old_document = copy04(fixture["document"])
    old_document["contractVersion"] = "0.3.0"
    delete!(old_document, "mcpServers")
    old_raw = Json.stringify(old_document)
    check04(isempty(PortableConfig.validate(old_raw)),
        "legacy accepts 0.3.0 document")
    loaded = PortableConfig.load(old_raw, legacy_bindings)
    check04(model_calls[] == 1, "legacy resolves 0.3.0 model")
    check04(loaded.report.extensions == String[],
        "legacy report computed")
    true
end

function spec04_config_edges()
    fixture = spec04_fixture("contract-0.4.0/configuration.json")
    base = copy04(fixture["document"])
    checks = 0
    for field in ("maxSteps", "timeoutMs")
        for value in Any[true, false, 0, -1, 1.5, 2_147_483_648]
            document = copy04(base)
            if field == "maxSteps"
                document["agent"]["limits"] = Dict{String,Any}(field => value)
            else
                document["agent"]["model"][field] = value
            end
            diagnostics = Contract04.validate(Json.stringify(document))
            check04(any(entry -> entry.code == "CONFIG_SCHEMA_INVALID" &&
                                entry.stage == "schema", diagnostics),
                "strict numeric $(field)/$(repr(value))")
            checks += 1
        end
    end
    base_raw = Json.stringify(base)
    for token in ("NaN", "Infinity", "-Infinity", "1e999",
                  "999999999999999999999999")
        raw = replace(base_raw, "\"agent\":" =>
            "\"extensions\":[{\"id\":\"host.audit.v1\",\"config\":{\"nested\":[$(token)]}}],\"agent\":")
        diagnostics = Contract04.validate(raw)
        check04(any(entry -> entry.stage == "parse" &&
                            entry.code == "CONFIG_JSON_INVALID", diagnostics),
            "nested invalid numeric token $(token)")
        checks += 1
    end
    invalid_raws = Any[
        "{\"a\":\"\\u+001\"}",
        "{\"a\":\"\\uD800x\"}",
        "{\"a\":1,}",
        "{\"a\":[1,]}",
        "{",
        "{\"a\":1} trailing",
        "{\"a\":1,\"a\":2}",
    ]
    expected_codes = Any[
        "CONFIG_JSON_INVALID",
        "CONFIG_JSON_INVALID",
        "CONFIG_JSON_INVALID",
        "CONFIG_JSON_INVALID",
        "CONFIG_JSON_INVALID",
        "CONFIG_JSON_TRAILING",
        "CONFIG_JSON_DUPLICATE_KEY",
    ]
    for (index, raw) in enumerate(invalid_raws)
        diagnostics = Contract04.validate(raw)
        check04(any(entry -> entry.stage == "parse" &&
                            entry.code == expected_codes[index], diagnostics),
            "invalid JSON edge $(index): $(expected_codes[index])")
        checks += 1
    end
    not_object = Contract04.validate("[]")
    check04(any(entry -> entry.code == "CONFIG_JSON_NOT_OBJECT", not_object),
        "not-object diagnostic")
    checks += 1
    invalid_utf8 = Contract04.validate(UInt8[UInt8('{'), 0xff, UInt8('}')])
    check04(any(entry -> entry.code == "CONFIG_JSON_INVALID_UTF8", invalid_utf8),
        "invalid utf8 diagnostic")
    checks += 1
    too_large = Contract04.validate(repeat(" ", (1 << 20) + 1))
    check04(any(entry -> entry.code == "CONFIG_JSON_TOO_LARGE", too_large),
        "bounded input")
    checks += 1
    too_deep = Contract04.validate("{\"agent\":" * repeat("[", 65) *
                                   repeat("]", 65) * "}")
    check04(any(entry -> entry.stage == "parse", too_deep),
        "bounded nesting")
    checks += 1
    checks
end

function spec04_minimal_document(tool_name::String)
    document = Dict{String,Any}(
        "apiVersion" => "praxo.config/v1",
        "contractVersion" => "0.4.0",
        "agent" => Dict{String,Any}(
            "model" => Dict{String,Any}("adapter" => "fixture",
                                        "model" => "fixture"),
            "governance" => Dict{String,Any}(
                "policy" => Dict{String,Any}("mode" => "required",
                    "binding" => "policy.read.v1"),
                "toolScope" => Dict{String,Any}("mode" => "all-registered"),
            ),
            "tools" => Any[Dict{String,Any}(
                "name" => tool_name, "binding" => "tool.$(tool_name).v1")],
        ),
    )
    document
end

function spec04_config_allow_deny_frozen()
    original_calls = Ref(0)
    replacement_calls = Ref(0)
    admin_calls = Ref(0)
    original = FuncTool("catalog.lookup", "original", args -> begin
        original_calls[] += 1
        "original"
    end)
    replacement = FuncTool("catalog.lookup", "replacement", args -> begin
        replacement_calls[] += 1
        "replacement"
    end)
    admin = FuncTool("admin", "admin", args -> begin
        admin_calls[] += 1
        "admin"
    end)
    store = Dict{String,PraxoCore.AgentRuntime.AbstractTool}("catalog.lookup" => original)
    tool_fn = (name, binding) -> get(store, name, nothing)
    model = spec04_one_tool_model("catalog.lookup")
    document = spec04_minimal_document("catalog.lookup")
    host = spec04_bindings(; model=model, tool=tool_fn)
    handle = Contract04.load(Json.stringify(document), host)
    store["catalog.lookup"] = replacement
    store["admin"] = admin
    result = Contract04.run(handle, Session("freeze"), "go")
    check04(result.output == "done", "frozen assembly run")
    check04(original_calls[] == 1 && replacement_calls[] == 0 &&
            admin_calls[] == 0, "assembly-time tool identity snapshot")
    check04(!isempty(handle.definition_digest) &&
            length(handle.revision) == 64 &&
            length(handle.definition_digest) == 64,
        "assembly revision and digest")
    Contract04.release(handle)
    denied_effects = Ref(0)
    denied_tool = FuncTool("catalog.lookup", "catalog.lookup", args -> begin
        denied_effects[] += 1
        "should not run"
    end)
    deny_host = spec04_bindings(;
        model=spec04_one_tool_model("catalog.lookup"),
        tool=(name, binding) -> denied_tool,
        policy=binding -> Spec04DenyToolsPolicy())
    denied = Contract04.load(Json.stringify(document), deny_host)
    failure = try
        Contract04.run(denied, Session("deny"), "go")
        nothing
    catch error
        error
    end
    check04(spec04_error_code(failure) == "AGENT_POLICY_DENIED",
        "config deny policy error")
    check04(denied_effects[] == 0, "config deny zero effects")
    Contract04.release(denied)
    scope_calls = Ref(0)
    admin_tool = FuncTool("admin", "admin", args -> begin
        scope_calls[] += 1
        "admin"
    end)
    scope_host = spec04_bindings(;
        model=spec04_one_tool_model("admin"),
        tool=(name, binding) -> name == "admin" ? admin_tool :
            FuncTool(name, name, args -> args))
    scope_doc = spec04_minimal_document("catalog.lookup")
    scope_doc["agent"]["governance"]["toolScope"] =
        Dict{String,Any}("mode" => "named", "names" => ["catalog.lookup"])
    scope_handle = Contract04.load(Json.stringify(scope_doc), scope_host)
    scope_failure = try
        Contract04.run(scope_handle, Session("scope"), "go")
        nothing
    catch error
        error
    end
    check04(spec04_error_code(scope_failure) == "AGENT_TOOL_NOT_ALLOWED",
        "named frozen scope denies undeclared tool")
    check04(scope_calls[] == 0, "scope denial zero effects")
    Contract04.release(scope_handle)
    nothing
end
