defmodule Praxo.TestSpecTool do
  defstruct name: "custom",
            description: "Custom",
            parameters: %{
              "type" => "object",
              "properties" => %{"value" => %{"type" => "string"}}
            },
            risk: "read",
            invoke: nil
end

defimpl Praxo.SpecProvider, for: Praxo.TestSpecTool do
  def spec(tool) do
    Praxo.Models.tool_spec(tool.name, tool.description, tool.parameters, tool.risk)
  end
end

defmodule Praxo.Tests do
  alias Praxo.{
    Agent,
    CheckpointAllowlist,
    Json,
    JsonSchema,
    MemoryStore,
    Middleware,
    Models,
    Plugin,
    Runtime,
    Sink,
    ToolCallParser
  }

  def run do
    test_json()
    test_toolcall()
    test_jsonschema()
    test_portable_pattern()
    test_plugin()
    test_plugin_process()
    test_memory()
    test_checkpoint()
    test_context()
    test_paths()
    test_pii()
    test_pii_redacted_sink()
    test_agent()
    test_agent_guards()
    test_run_ids()
    test_correlation()
    test_agent_tool()
    test_tool_spec_provider()
    test_agent_tool_selection()
    test_fallback_state()
    test_custom_model()
    test_custom_model_error()
    test_agent_pii()
    test_agent_structured()
    test_agent_limits()
    test_agent_capacity()
    test_agent_authorization()
    test_agent_model_authorization()
    test_agent_strict_policy()
    test_agent_lifecycle()
    test_agent_cancellation()
    test_agent_stream()
    test_agent_parallel()
    test_agent_hitl()
    test_sse()
    test_openai_adapter()
    test_httpc_chunked_limit()
    test_http_redirect_refusal()
    test_anthropic_adapter()
    test_gemini_adapter()
    test_harmovela_sink()
    test_mcp()
    test_mcp_pagination_errors()
    test_mcp_calls()
    test_mcp_timeout_and_cleanup()
    test_mcp_cancellation()
    test_mcp_http()
    test_mcp_http_loopback()
    test_otel()
    test_otel_metrics()
    test_retriever()
    test_delegation()
    Code.require_file("candidate_test.exs", __DIR__)
    Praxo.CandidateTests.run()
    Code.require_file("candidate_binding_test.exs", __DIR__)
    Praxo.CandidateBindingTests.run()
    Code.require_file("execution_contract_test.exs", __DIR__)
    Praxo.ExecutionContractTests.run()
    Code.require_file("execution_outcome_test.exs", __DIR__)
    Praxo.ExecutionOutcomeTests.run()
    Code.require_file("execution_runtime_test.exs", __DIR__)
    Praxo.ExecutionRuntimeTests.run()
    Code.require_file("portable_config_test.exs", __DIR__)
    Praxo.PortableConfigTests.run()
    IO.puts("elixir tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp test_json do
    value = Json.parse!(~s({"name":"echo","input":{"text":"hi"}}))
    check(Json.get_string(value, "name") == "echo", "json name")
    other = Json.parse!(~s({"input":{"text":"hi"},"name":"echo"}))
    check(Json.equals?(value, other), "json object equality")
    check(Json.equals?(value, Json.parse!(Json.encode(value))), "json roundtrip")
  end

  defp test_toolcall do
    {:ok, call} = ToolCallParser.parse_tool_call(~s({"name":"echo","input":{"text":"hi"}}))
    check(call.name == "echo", "json tool call")
    check(ToolCallParser.parse_tool_call("plain text") == :error, "plain text")
    {:ok, xml} = ToolCallParser.parse_tool_call(~s(<tool_call name="echo">{"text":"hi"}</tool_call>))
    check(xml.name == "echo", "xml tool call")
    {:ok, tag} = ToolCallParser.parse_tool_call(~s(<echo.echo>{"text":"hi"}</echo.echo>))
    check(tag.name == "echo.echo", "tag tool call")
    {:ok, plain} = ToolCallParser.parse_tool_call(~s(echo.run {"text":"hi"}))
    check(plain.name == "echo.run", "plain tool call")
    stripped = ToolCallParser.strip_tool_call_markup(~s(hello<tool_call name="echo">{"text":"hi"}</tool_call>world))
    check(stripped == "helloworld", "strip markup")
  end

  defp test_jsonschema do
    schema = Json.parse!(~s({"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}))
    check(JsonSchema.validate(schema, Json.parse!(~s({"name":"ok"}))) == [], "schema valid")
    errors = JsonSchema.validate(schema, Json.parse!("{}"))
    check(length(errors) == 1 and hd(errors).path == "$.name", "schema required")
    pattern = Json.parse!(~s({"type":"string","pattern":"^a+$"}))
    check(JsonSchema.validate(pattern, "aaa") == [], "schema pattern valid")
    check(length(JsonSchema.validate(pattern, "b")) == 1, "schema pattern invalid")
    unicode = Json.parse!(~s({"type":"string","minLength":2,"maxLength":2}))
    check(JsonSchema.validate(unicode, "你好") == [], "schema unicode two")
    check(length(JsonSchema.validate(unicode, "你")) == 1, "schema unicode one")
    integer = Json.parse!(~s({"type":"integer"}))
    check(JsonSchema.validate(integer, 2) == [], "schema integer")
    check(length(JsonSchema.validate(integer, 2.5)) == 1, "schema integer fraction")
    untyped_enum = Json.parse!(~s({"enum":["a",null,{"x":1},[1]]}))
    check(JsonSchema.validate(untyped_enum, "a") == [], "schema untyped enum string")
    check(JsonSchema.validate(untyped_enum, :null) == [], "schema untyped enum null")
    check(JsonSchema.validate(untyped_enum, %{"x" => 1.0}) == [], "schema untyped enum object")
    check(JsonSchema.validate(untyped_enum, [1.0]) == [], "schema untyped enum array")
    check(length(JsonSchema.validate(untyped_enum, "b")) == 1, "schema untyped enum reject")
    check(JsonSchema.validate(Json.parse!(~s({"enum":[]})), "b") == [], "schema empty enum")
    check(JsonSchema.validate(Json.parse!(~s({"type":"number","enum":[1]})), 1.0) == [], "schema numeric enum")
    check(length(JsonSchema.validate(Json.parse!(~s({"type":"number","enum":[1]})), true)) == 1, "schema bool enum reject")
    check(JsonSchema.validate(Json.parse!(~s({"type":"object","enum":[{"x":1}]})), %{"x" => 1.0}) == [], "schema object enum")
  end

  defp pattern_errors(pattern, value) do
    JsonSchema.validate(%{"type" => "string", "pattern" => pattern}, value)
  end

  defp assert_valid_pattern(pattern, value) do
    check(pattern_errors(pattern, value) == [], "expected match: #{pattern}")
  end

  defp assert_not_matched(pattern, value) do
    errors = pattern_errors(pattern, value)
    check(length(errors) == 1, "expected mismatch: #{pattern}")
    check(String.contains?(hd(errors).message, "not matched"), "not matched error")
  end

  defp assert_invalid_pattern(pattern) do
    errors = pattern_errors(pattern, "aaaa")
    check(length(errors) == 1, "expected invalid pattern: #{pattern}")
    check(hd(errors).path == "$", "invalid pattern path")
    check(String.starts_with?(hd(errors).message, "invalid pattern"), "invalid pattern message")
  end

  defp test_portable_pattern do
    assert_valid_pattern("^a+$", "aaa")
    assert_not_matched("^a+$", "b")
    assert_not_matched("^a+$", "aaa\n")
    assert_valid_pattern("^a$", "a")
    assert_not_matched("^a$", "a\n")
    assert_valid_pattern("a$", "ba")
    assert_not_matched("a$", "a\n")
    assert_valid_pattern("^a", "ab")
    assert_not_matched("^a", "ba")

    assert_valid_pattern("^.$", "😀")
    assert_not_matched("^.$", "\n")
    assert_valid_pattern("^..$", "é你")

    assert_valid_pattern("^\\d+$", "123")
    assert_not_matched("^\\d+$", "٣")
    assert_valid_pattern("^\\w+$", "abc_1")
    assert_not_matched("^\\w+$", "café")
    assert_valid_pattern("^\\W+$", "é你")
    assert_not_matched("^\\W+$", "a")
    assert_valid_pattern("^\\s+$", " \t\n\f\r")
    assert_not_matched("^\\s+$", "\u00A0")
    assert_valid_pattern("^\\bfoo\\b$", "foo")
    assert_not_matched("^\\bfoo\\b$", "éfoo")

    assert_valid_pattern("^é$", "é")
    assert_not_matched("^é$", "e")
    assert_valid_pattern("^[é]$", "é")
    assert_valid_pattern("^[α-ω]$", "β")
    assert_valid_pattern("^[^a]$", "é")
    assert_not_matched("^[^a]$", "a")
    assert_valid_pattern("^\\x41$", "A")
    assert_valid_pattern("^a\\.b$", "a.b")
    assert_not_matched("^a\\.b$", "axb")

    assert_valid_pattern("^a+?$", "aaa")
    assert_valid_pattern("^a{2,3}?$", "aa")
    assert_not_matched("^a{2,3}?$", "aaaa")
    assert_valid_pattern("^a{2,}$", "aaaa")
    assert_valid_pattern("^a{1,1000}$", String.duplicate("a", 1000))
    assert_valid_pattern("^a+a+a+b$", "aaab")

    accepted = [
      {"^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[v][0-9]+$", "com.example.echo.v1"},
      {"^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3"},
      {"^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"},
      {"^https?://", "https://example.com"},
      {"^(foo|bar)+$", "foobar"},
      {"^(ab+c)+$", "abbcabc"},
      {"^[a-z]+([0-9]+)?$", "abc123"},
      {"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b+tag@example.com"},
      {"^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18"}
    ]

    Enum.each(accepted, fn {pattern, value} -> assert_valid_pattern(pattern, value) end)

    pathological = [
      "(a+)+$",
      "(a*)*",
      "(a|a)+$",
      "(a|aa)+$",
      "(a?)+",
      "(\\w+|\\d+)+$",
      "a+a+a+a+b",
      "(a{2,3})+",
      String.duplicate("(", 40) <> "a" <> String.duplicate(")", 40)
    ]

    Enum.each(pathological, &assert_invalid_pattern/1)

    unsupported = [
      "a(?=b)",
      "(?!a)",
      "(?<=a)b",
      "(?<!a)b",
      "(a)\\1",
      "(?i)a",
      "(?P<name>a)",
      "[[:alpha:]]",
      "a++",
      "a*+",
      "\\q",
      "\\p{L}",
      "\\P{L}",
      "\\A",
      "a\\z",
      "\\v",
      "\\a",
      "\\x{41}",
      "a{1001}",
      "a**",
      "(?:a",
      "a)",
      "[abc",
      "[]",
      "[^]",
      "(a|",
      "\\",
      "[\\D]",
      "[\\b]",
      "a{3,2}",
      "a{,2}"
    ]

    Enum.each(unsupported, &assert_invalid_pattern/1)

    check(JsonSchema.validate(%{"type" => "number", "maximum" => 0}, 5) == [], "maximum zero unset")
    check(JsonSchema.validate(%{"enum" => ["a"]}, "a") == [], "bare enum match")
    check(length(JsonSchema.validate(%{"enum" => ["a"]}, "b")) == 1, "bare enum reject")
    check(JsonSchema.validate(%{"enum" => [1]}, 1.0) == [], "numeric enum equality")
    check(length(JsonSchema.validate(%{"enum" => [1]}, true)) == 1, "numeric enum bool distinct")

    unicode_length = %{"type" => "string", "minLength" => 2, "maxLength" => 2}
    check(JsonSchema.validate(unicode_length, "你好") == [], "unicode length two")
    check(length(JsonSchema.validate(unicode_length, "😀")) == 1, "unicode length emoji one")

    invalid_shapes = [
      [],
      %{"type" => 42},
      %{"required" => true},
      %{"properties" => []},
      %{"items" => false},
      %{"minimum" => "x"},
      %{"minimum" => true},
      %{"maxLength" => "x"},
      %{"minLength" => 1.5},
      %{"enum" => %{}},
      %{"pattern" => 42},
      %{"properties" => %{"absent" => %{"type" => 42}}}
    ]

    Enum.each(invalid_shapes, fn schema ->
      raised =
        try do
          JsonSchema.validate(schema, :null)
          false
        rescue
          ArgumentError -> true
        end

      check(raised, "malformed schema accepted: #{inspect(schema)}")
    end)
  end

  defp test_plugin do
    raw = ~s({"schemaVersion":1,"id":"com.example.echo","version":"1.0.0","kind":"tool.provider.v1","entrypoint":{"type":"process","command":"echo"},"protocol":"jsonrpc-2","capabilities":["echo"],"permissions":{},"limits":{},"health":{},"isolation":"process"})
    {:ok, manifest} = Plugin.parse_manifest(raw)
    check(manifest.id == "com.example.echo", "plugin id")
    check(match?({:error, _}, Plugin.parse_manifest(raw <> "{}")), "plugin trailing data")
  end

  defp test_plugin_process do
    fixture = Path.join(__DIR__, "fixtures/process_plugin.py")
    config = %{
      plugin_id: "com.example.echo",
      path: System.get_env("PYTHON", "python"),
      args: [fixture],
      invoke_timeout: 2_000
    }
    System.put_env("PRAXO_TEST_PARENT_ONLY", "parent")
    {:ok, host} = Praxo.PluginProcess.start(config)
    {:ok, payload} = Praxo.PluginProcess.invoke(host, "tool.provider", "echo", ~s({"text":"hi"}))
    check(payload == ~s({"text":"hi"}), "plugin process echo")
    {:ok, parent_env} = Praxo.PluginProcess.invoke(host, "tool.provider", "env", "PRAXO_TEST_PARENT_ONLY")
    check(parent_env == "", "plugin process default environment isolated")
    {:ok, token_env} = Praxo.PluginProcess.invoke(host, "tool.provider", "env", "PRAXOVELA_PLUGIN_TOKEN")
    check(token_env != "", "plugin process token environment present")
    System.delete_env("PRAXO_TEST_PARENT_ONLY")
    {:error, denied} = Praxo.PluginProcess.invoke(host, "tool.provider", "denied", "")
    check(denied.code == "CAPABILITY_DENIED", "plugin process denied")
    :ok = Praxo.PluginProcess.stop(host)

    idle = %Praxo.PluginProcess{port: nil, plugin_id: "x", token: "t", seq: 0, active: false}
    {:error, idle_error} = Praxo.PluginProcess.invoke(idle, "tool.provider", "echo", "")
    check(idle_error.code == "NOT_ACTIVE", "plugin process not active")

    slow = Map.put(config, :invoke_timeout, 200)
    {:ok, slow_host} = Praxo.PluginProcess.start(slow)
    {:error, timeout} = Praxo.PluginProcess.invoke(slow_host, "tool.provider", "block", "")
    check(timeout.code == "TIMEOUT", "plugin process timeout")
  end
  defp test_memory do
    store = MemoryStore.new()
    {store, _} = MemoryStore.put(store, "s1", Models.memory_record("m1", "event", "Alpha", "2026-01-01T00:00:00Z"))
    {store, _} = MemoryStore.put(store, "s1", Models.memory_record("m2", "event", "beta", "2026-01-02T00:00:00Z"))
    {store, _} = MemoryStore.put(store, "s1", Models.memory_record("m3", "decision", "ALPHABET", "2026-01-03T00:00:00Z"))
    records = MemoryStore.search(store, "s1", "alpha", 10)
    check(Enum.map(records, & &1.id) == ["m3", "m1"], "memory ordering")
    check(Enum.map(MemoryStore.search(store, "s1", "alpha", 1), & &1.id) == ["m3"], "memory limit")
    check(MemoryStore.search(store, "s2", "alpha", 10) == [], "memory session isolation")
  end

  defp test_checkpoint do
    allow = CheckpointAllowlist.register(CheckpointAllowlist.new(), "spec.payload")
    value = Json.parse!(~s({"value":"x"}))
    {:ok, data} = CheckpointAllowlist.marshal(allow, "spec.payload", value)
    {:ok, decoded} = CheckpointAllowlist.unmarshal(allow, data)
    check(Json.equals?(decoded, value), "checkpoint roundtrip")
    check(CheckpointAllowlist.marshal(allow, "spec.missing", :null) == {:error, "CHECKPOINT_TYPE_NOT_ALLOWED"}, "checkpoint allowlist")
  end

  defp test_context do
    messages = [
      Models.message("system", "sys"),
      Models.message("user", "message 0"),
      Models.message("user", "message 1")
    ]

    check(Runtime.estimate_tokens(messages) == 16, "context estimate")
    {output, ok} = Runtime.compact_context(Models.context_budget(0, 0), messages)
    check(ok and length(output) == 3, "context disabled")
  end

  defp test_pii do
    check(Middleware.pii_redact("email a@b.com") == "email [REDACTED:email]", "pii email")
    check(Middleware.pii_redact("ssn 123-45-6789") == "ssn [REDACTED:ssn]", "pii ssn")
    check(Middleware.pii_redact("call 415-555-2671") == "call [REDACTED:phone]", "pii phone")
    check(Middleware.pii_redact("version 1.2.3") == "version 1.2.3", "pii phone boundary")
  end

  defp test_pii_redacted_sink do
    nested = %{
      "email" => "a@b.com",
      "items" => ["415-555-2671", %{"ssn" => "123-45-6789"}]
    }
    event = Models.event("tool.call", "s1", "run-1", nested)
    redacted = Praxo.PiiRedactedSink.redact(event)
    check(redacted.data["email"] == "[REDACTED:email]", "redacted sink email")
    check(hd(redacted.data["items"]) == "[REDACTED:phone]", "redacted sink phone")
    check(hd(tl(redacted.data["items"]))["ssn"] == "[REDACTED:ssn]", "redacted sink nested")
    check(event.data["email"] == "a@b.com", "redacted sink preserves original")
    raw = Sink.new()
    wrapped = Praxo.PiiRedactedSink.new(raw)
    returned = Sink.emit(wrapped, event)
    check(returned.target.kinds == ["tool.call"], "redacted sink delegates kinds")
    check(Praxo.PiiRedactedSink.new(nil) |> Sink.emit(event) |> Map.get(:target) == nil, "redacted sink nil target")

    deep =
      Enum.reduce(1..34, %{"email" => "a@b.com"}, fn _, acc ->
        %{"nested" => acc}
      end)

    bounded_cases = [
      deep,
      %{"items" => List.duplicate("x", 4096)},
      %{"value" => String.duplicate("x", 1_048_577)}
    ]

    Enum.each(bounded_cases, fn data ->
      bounded_event = Models.event("tool.call", "s1", "run-1", data)
      bounded_raw = Sink.new()

      bounded_error =
        try do
          Praxo.PiiRedactedSink.new(bounded_raw) |> Sink.emit(bounded_event)
          nil
        rescue
          value -> value
        end

      check(match?(%Praxo.Error{code: "POLICY_ERROR"}, bounded_error),
        "redacted sink bounded error")
      check(bounded_raw.kinds == [], "redacted sink skipped after rejection")
    end)
  end

  defp test_paths do
    checker = Runtime.path_checker([Models.path_grant("allowed", "read")])
    for path <- ["../allowed/secret", "../../allowed/secret", "x/../../allowed/secret", "..\\allowed\\secret"] do
      check(not Runtime.path_allowed(checker, path, "read"), "relative traversal: #{path}")
    end
    check(Runtime.path_allowed(checker, "allowed/sub/../secret", "read"), "relative path within grant")
    check(Runtime.normalize_path("../../a/../b") == "../../b", "leading parent segments")
    check(Runtime.normalize_path("/../../allowed") == "/allowed", "absolute root traversal")
    check(Runtime.normalize_path("C:../allowed") != Runtime.normalize_path("C:/allowed"), "drive relative traversal")
    parent = Runtime.path_checker([Models.path_grant("../allowed", "read")])
    check(Runtime.path_allowed(parent, "../allowed/secret", "read"), "relative parent grant")
    check(not Runtime.path_allowed(parent, "allowed/secret", "read"), "relative parent grant isolation")
    empty_rejected =
      try do
        Runtime.path_checker([Models.path_grant("", "read")])
        false
      rescue
        Praxo.Error -> true
      end
    check(empty_rejected, "empty path grant rejected")
    current = Runtime.path_checker([Models.path_grant(".", "read")])
    check(Runtime.path_allowed(current, "inside/file", "read"), "current directory descendant")
    check(not Runtime.path_allowed(current, "/outside", "read"), "current directory absolute target")
    if elem(:os.type(), 0) != :win32 do
      root = Runtime.path_checker([Models.path_grant("/", "read")])
      check(Runtime.path_allowed(root, "/outside", "read"), "filesystem root descendant")
    end
  end

  defp test_agent do
    model = Agent.scripted_model([
      Models.response(Models.message_assistant("hello"), Models.usage(0, 0))
    ])

    options = Agent.new_agent_options(model)
    options = %{options | events: Sink.new()}
    {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "hello")
    check(result.output == "hello", "agent output")
    check(result.steps == 1, "agent steps")
    check(options.events.kinds == ["run.started", "run.completed"], "agent events")
  end

  defp test_agent_guards do
    model = Agent.static_model("done")
    policy = fn _action -> %{allowed: true} end

    policy_guard = %{Agent.new_agent_options(model) | require_policy: true}
    check(
      match?({:error, "AGENT_INVALID_OPTIONS", _}, Agent.run_agent(policy_guard, Models.session("s1"), "go")),
      "require policy guard"
    )

    policy_configured = %{Agent.new_agent_options(model) | require_policy: true, policy: policy}
    check(
      match?({:ok, _, _}, Agent.run_agent(policy_configured, Models.session("s1"), "go")),
      "require policy configured"
    )

    scope_guard = %{Agent.new_agent_options(model) | require_tool_scope: true}
    check(
      match?({:error, "AGENT_INVALID_OPTIONS", _}, Agent.run_agent(scope_guard, Models.session("s1"), "go")),
      "require tool scope guard"
    )

    scope_configured = %{Agent.new_agent_options(model) | require_tool_scope: true, allowed_tools: ["echo"]}
    check(
      match?({:ok, _, _}, Agent.run_agent(scope_configured, Models.session("s1"), "go")),
      "require tool scope configured"
    )

    check(
      match?({:ok, _, _}, Agent.run_agent(Agent.new_agent_options(model), Models.session("s1"), "go")),
      "agent guards default off"
    )
  end

  defp test_run_ids do
    model = Agent.static_model("ok")

    {:ok, first, _} = Agent.run_agent(Agent.new_agent_options(model), Models.session("s1"), "hi")
    {:ok, second, _} = Agent.run_agent(Agent.new_agent_options(model), Models.session("s1"), "hi")
    check(first.run_id != second.run_id, "run ids are distinct")
  end

  defp test_correlation do
    parent = self()
    check(Praxo.ExecutionCorrelation.current() == nil, "correlation starts empty")
    check(Praxo.current_correlation() == nil, "top-level correlation accessor starts empty")

    step = :atomics.new(1, [])

    model = fn _request ->
      send(parent, {:model_seen, Praxo.ExecutionCorrelation.current()})

      if :atomics.add_get(step, 1, 1) == 1 do
        {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{"text" => "hi"})]))}
      else
        {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    tool =
      Agent.new_tool("echo", "Echo", fn arguments ->
        send(parent, {:tool_seen, Praxo.ExecutionCorrelation.current()})
        arguments
      end)

    options = %{
      Agent.new_agent_options(model) |
        tools: [tool],
        policy: fn _action ->
          send(parent, {:policy_seen, Praxo.ExecutionCorrelation.current()})
          Models.decision(true)
        end,
        middleware: [
          %{before_run: fn _state ->
            send(parent, {:middleware_seen, Praxo.ExecutionCorrelation.current()})
          end}
        ]
    }

    {:ok, result, _options} = Agent.run_agent(options, Models.session("parent-session"), "go")
    check(Praxo.ExecutionCorrelation.current() == nil, "correlation cleared after run")
    check(Praxo.current_correlation() == nil, "top-level correlation cleared after run")

    messages = receive_messages()
    model_seen = for {:model_seen, value} <- messages, do: value
    policy_seen = for {:policy_seen, value} <- messages, do: value
    tool_seen = for {:tool_seen, value} <- messages, do: value
    middleware_seen = for {:middleware_seen, value} <- messages, do: value

    [parent_correlation] = Enum.take(model_seen, 1)
    check(parent_correlation.run_id == result.run_id, "correlation run id matches result")
    check(parent_correlation.root_run_id == result.run_id, "root run id")
    check(parent_correlation.parent_run_id == "", "root parent is empty")
    check(parent_correlation.session_id == "parent-session", "parent session id")
    check(length(model_seen) == 2 and Enum.all?(model_seen, &(&1 == parent_correlation)), "model correlation")
    check(policy_seen != [] and Enum.all?(policy_seen, &(&1 == parent_correlation)), "policy correlation")
    check(tool_seen == [parent_correlation], "tool correlation")
    check(middleware_seen == [parent_correlation], "middleware correlation")

    child_model = fn _request ->
      send(parent, {:child_model, Praxo.ExecutionCorrelation.current()})
      {:ok, Models.response(Models.message_assistant("child-done"))}
    end

    child_options = %{
      Agent.new_agent_options(child_model) |
        policy: fn _action -> Models.decision(true) end
    }

    nested_model = fn _request ->
      before_child = Praxo.ExecutionCorrelation.current()
      {:ok, child_result, _} = Agent.run_agent(child_options, Models.session("child-session"), "child")
      after_child = Praxo.ExecutionCorrelation.current()
      send(parent, {:nested, before_child, after_child, child_result})
      {:ok, Models.response(Models.message_assistant("nested-done"))}
    end

    nested_options = %{
      Agent.new_agent_options(nested_model) |
        policy: fn _action -> Models.decision(true) end
    }

    {:ok, nested_result, _} = Agent.run_agent(nested_options, Models.session("outer-session"), "go")

    nested =
      receive do
        {:nested, before_child, after_child, child_result} ->
          {before_child, after_child, child_result}
      after
        1000 -> raise "missing nested correlation observation"
      end

    child_correlation =
      receive do
        {:child_model, value} -> value
      after
        1000 -> raise "missing child correlation observation"
      end

    {before_child, after_child, child_result} = nested
    check(before_child.run_id == nested_result.run_id, "nested parent run id")
    check(after_child == before_child, "nested run restores parent correlation")
    check(child_correlation.run_id == child_result.run_id, "child run id matches result")
    check(child_correlation.run_id != before_child.run_id, "child gets distinct run id")
    check(child_correlation.root_run_id == before_child.run_id, "child inherits root run id")
    check(child_correlation.parent_run_id == before_child.run_id, "child records parent run id")
    check(child_correlation.session_id == "child-session", "child session id")
    check(Praxo.ExecutionCorrelation.current() == nil, "correlation cleared after nested run")

    parallel_model = fn request ->
      if length(request.messages) == 1 do
        calls = [
          Models.tool_call("c1", "a", %{}),
          Models.tool_call("c2", "b", %{})
        ]

        {:ok, Models.response(Models.message_assistant("", calls))}
      else
        {:ok, Models.response(Models.message_assistant("parallel-done"))}
      end
    end

    parallel_tools =
      for name <- ["a", "b"] do
        Agent.new_tool(name, name, fn arguments ->
          send(parent, {:parallel_tool, Praxo.ExecutionCorrelation.current()})
          arguments
        end)
      end

    parallel_options = %{
      Agent.new_agent_options(parallel_model) |
        tools: parallel_tools,
        max_parallel_tools: 2
    }

    {:ok, _, _} = Agent.run_agent(parallel_options, Models.session("parallel-session"), "go")

    parallel_seen =
      for _ <- 1..2 do
        receive do
          {:parallel_tool, value} -> value
        after
          1000 -> raise "missing parallel tool correlation"
        end
      end

    check(
      length(parallel_seen) == 2 and
        Enum.all?(parallel_seen, fn value ->
          value != nil and value.session_id == "parallel-session" and
            value.run_id == hd(parallel_seen).run_id
        end),
      "parallel tool correlation inherited"
    )

    try do
      Agent.run_agent(
        Agent.new_agent_options(fn _request -> raise "boom" end),
        Models.session("error-session"),
        "go"
      )
    rescue
      _ -> :ok
    end

    check(Praxo.ExecutionCorrelation.current() == nil, "correlation cleared after error")

    started = fn index, session_id ->
      Task.async(fn ->
        concurrent_model = fn _request ->
          send(parent, {:concurrent_seen, index, self(), Praxo.ExecutionCorrelation.current()})
          receive do
            :release -> :ok
          end

          {:ok, Models.response(Models.message_assistant("done"))}
        end

        options = %{
          Agent.new_agent_options(concurrent_model) |
            policy: fn _action -> Models.decision(true) end
        }

        Agent.run_agent(options, Models.session(session_id), "go")
      end)
    end

    first = started.(1, "session-a")
    second = started.(2, "session-b")

    observations =
      for _ <- 1..2 do
        receive do
          {:concurrent_seen, index, pid, value} -> {index, pid, value}
        after
          1000 -> raise "missing concurrent correlation"
        end
      end

    Enum.each(observations, fn {_index, pid, _value} -> send(pid, :release) end)
    {:ok, first_result, _} = Task.await(first, 5000)
    {:ok, second_result, _} = Task.await(second, 5000)
    first_correlation = Enum.find_value(observations, fn {index, _, value} -> if index == 1, do: value end)
    second_correlation = Enum.find_value(observations, fn {index, _, value} -> if index == 2, do: value end)
    check(first_result.run_id != second_result.run_id, "concurrent runs get distinct run ids")
    check(first_correlation.run_id == first_result.run_id, "first concurrent run correlation")
    check(second_correlation.run_id == second_result.run_id, "second concurrent run correlation")
    check(first_correlation.session_id == "session-a", "first concurrent session")
    check(second_correlation.session_id == "session-b", "second concurrent session")
    check(Praxo.ExecutionCorrelation.current() == nil, "concurrent correlation cleared")
  end

  defp test_agent_tool do
    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{"text" => "hi"})]), Models.usage(0, 0)),
      Models.response(Models.message_assistant("done"), Models.usage(0, 0))
    ])

    tool = Agent.new_tool("echo", "Echo")
    options = Agent.new_agent_options(model)
    options = %{options | tools: [tool], events: Sink.new()}
    {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "use")
    check(result.output == "done", "agent tool output")
    check(hd(options.tools).calls == 1, "agent tool calls")
    check(options.events.kinds == ["run.started", "tool.call", "run.completed"], "agent tool events")
  end

  defp test_tool_spec_provider do
    plain = Agent.new_tool("plain", "Plain")
    plain_spec = Praxo.SpecProvider.spec(plain)
    check(plain_spec.name == "plain" and plain_spec.description == "Plain", "provider fallback metadata")
    check(plain_spec.parameters == %{} and plain_spec.risk == nil, "provider fallback defaults")

    custom = %Praxo.TestSpecTool{}
    custom_spec = Praxo.SpecProvider.spec(custom)
    check(custom_spec.name == "custom" and custom_spec.risk == "read", "provider custom metadata")
    check(custom_spec.parameters["properties"]["value"]["type"] == "string", "provider custom schema")

    explicit = %{
      name: "explicit",
      description: "Explicit",
      invoke: fn arguments -> arguments end,
      spec: fn ->
        Praxo.Models.tool_spec(
          "explicit",
          "Explicit",
          %{"type" => "object", "properties" => %{"value" => %{"type" => "string"}}},
          "write"
        )
      end
    }

    explicit_spec = Praxo.SpecProvider.spec(explicit)
    check(explicit_spec.risk == "write" and explicit_spec.parameters["type"] == "object", "provider explicit spec")

    parent = self()

    model = fn request ->
      send(parent, {:provider_specs, request.tools})
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    options = %{Agent.new_agent_options(model) | tools: [plain, custom]}
    {:ok, result, _options} = Agent.run_agent(options, Models.session("s1"), "go")
    check(result.output == "done", "provider agent output")

    receive do
      {:provider_specs, [plain_seen, custom_seen]} ->
        check(plain_seen.risk == nil and custom_seen.risk == "read", "provider advertised metadata")
        check(custom_seen.parameters["type"] == "object", "provider advertised schema")
    after
      1000 -> raise "missing provider specs"
    end
  end

  defp test_agent_tool_selection do
    parent = self()
    tools = [Agent.new_tool("echo", "Echo"), Agent.new_tool("secret", "Secret", fn _ -> send(parent, :invoked); :null end)]

    model = fn request ->
      send(parent, {:specs, Enum.map(request.tools, & &1.name)})
      if length(request.messages) == 1 do
        {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{})]))}
      else
        {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    options = %{Agent.new_agent_options(model) | tools: tools, tool_selection: Middleware.tool_selection(["echo"])}
    {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "use")
    check(result.output == "done" and hd(options.tools).calls == 1, "selected tool invoked")
    for _ <- 1..2 do
      receive do
        {:specs, names} -> check(names == ["echo"], "selected specs on every step")
      after
        0 -> raise "missing selected specs"
      end
    end

    denied_model = fn request ->
      send(parent, {:specs, Enum.map(request.tools, & &1.name)})
      {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c2", "secret", %{})]))}
    end

    options = %{Agent.new_agent_options(denied_model) | tools: tools, tool_selection: Middleware.tool_selection([]), events: Sink.new()}
    {:error, "AGENT_TOOL_NOT_SELECTED", options} = Agent.run_agent(options, Models.session("s1"), "use")
    receive do
      {:specs, names} -> check(names == [], "empty selection filters specs")
    after
      0 -> raise "missing empty specs"
    end
    receive do
      :invoked -> raise "unselected tool invoked"
    after
      0 -> :ok
    end
    check(Enum.all?(options.tools, &(&1.calls == 0)), "unselected tool call count")
    check(options.events.kinds == ["run.started", "run.failed"], "unselected tool failure events")

    options = %{Agent.new_agent_options(denied_model) | tools: tools, max_steps: 1}
    {:error, "AGENT_MAX_STEPS", options} = Agent.run_agent(options, Models.session("s1"), "use")
    receive do
      {:specs, names} -> check(names == ["echo", "secret"], "default advertises all tools")
    after
      0 -> raise "missing default specs"
    end
    receive do
      :invoked -> :ok
    after
      0 -> raise "default tool not invoked"
    end
    check(Enum.at(options.tools, 1).calls == 1, "default permits tool")
  end

  defp test_fallback_state do
    steps = [
      Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{})])),
      Models.response(Models.message_assistant("done"))
    ]

    for model <- [
      Agent.fallback_model(Agent.scripted_model(steps), Agent.failing_model()),
      Agent.fallback_model(Agent.failing_model(), Agent.scripted_model(steps))
    ] do
      options = %{Agent.new_agent_options(model) | tools: [Agent.new_tool("echo", "Echo")]}
      {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "use")
      check(result.output == "done" and result.steps == 2, "fallback model advances across tool calls")
      child = if model.primary.mode == :scripted, do: options.model.primary, else: options.model.fallback
      check(child.index == 2, "fallback child state retained")
    end

    nested = Agent.fallback_model(Agent.scripted_model([]), Agent.scripted_model([]))
    model = Agent.fallback_model(nested, nil)
    {:error, "MODEL_ERROR", updated} = Agent.generate(model, Models.request([], []))
    check(updated.primary == nested, "nested failure state retained")
  end

  defp test_custom_model do
    model = fn request ->
      check(Enum.map(request.tools, & &1.name) == ["echo"], "custom model tool specs")

      case request.messages do
        [%{role: "system", content: "system"}, %{role: "user", content: "use"}] ->
          {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{"text" => "hi"})]), Models.usage(1, 2))}

        [%{role: "system"}, %{role: "user"}, %{role: "assistant"}, %{role: "tool", tool_id: "c1", content: content}] ->
          check(Json.parse!(content) == %{"text" => "hi"}, "custom model tool result")
          {:ok, Models.response(Models.message_assistant("done"), Models.usage(3, 4))}
      end
    end

    for model <- [model, Agent.fallback_model(Agent.failing_model(), model), Agent.fallback_model(model, nil)] do
      options = %{Agent.new_agent_options(model) | tools: [Agent.new_tool("echo", "Echo")], system_prompt: "system", events: Sink.new()}
      {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "use")
      check(result.output == "done" and result.steps == 2, "custom model multi-step")
      check(result.usage == Models.usage(4, 6), "custom model usage")
      check(hd(options.tools).calls == 1, "custom model tool invocation")
      check(options.events.kinds == ["run.started", "tool.call", "run.completed"], "custom model events")
    end
  end

  defp test_custom_model_error do
    model = fn _request -> {:error, "PROVIDER_ERROR"} end
    options = %{Agent.new_agent_options(model) | events: Sink.new()}
    {:error, "PROVIDER_ERROR", options} = Agent.run_agent(options, Models.session("s1"), "use")
    check(options.model == model, "custom model retained on error")
    check(options.events.kinds == ["run.started", "run.failed"], "custom model failure event")

    fallback = Agent.fallback_model(model, Agent.static_model("recovered"))
    {:ok, result, options} = Agent.run_agent(Agent.new_agent_options(fallback), Models.session("s1"), "use")
    check(result.output == "recovered" and options.model.primary == model, "custom model fallback on error")
  end

  defp test_agent_pii do
    parent = self()
    tool = Agent.new_tool("echo", "Echo", fn args ->
      send(parent, {:arguments, args})
      %{"nested" => ["a@b.com", %{"ssn" => "123-45-6789"}]}
    end)
    model = fn request ->
      send(parent, {:request, request})
      if length(request.messages) == 3 do
        {:ok, Models.response(Models.message_assistant("a@b.com", [Models.tool_call("c", "echo", %{"email" => "a@b.com"})]))}
      else
        {:ok, Models.response(Models.message_assistant("a@b.com"))}
      end
    end
    history = %{Models.message("user", "a@b.com") | content_blocks: [Models.content_block("text", "123-45-6789")]}
    session = Models.session("s1", [history])
    options = %{Agent.new_agent_options(model) | tools: [tool], system_prompt: "a@b.com", pii: true}
    {:ok, result, _} = Agent.run_agent(options, session, "a@b.com")
    check(result.output == "a@b.com", "pii does not redact final output")
    receive do
      {:request, request} ->
        [system, past, prompt] = request.messages
        check(system.content == "[REDACTED:email]" and past.content == system.content and prompt.content == system.content, "pii model inputs")
        check(hd(past.content_blocks).text == "[REDACTED:ssn]", "pii content blocks")
    after 0 -> raise "missing pii request" end
    receive do
      {:arguments, args} -> check(args["email"] == "a@b.com", "pii preserves tool arguments")
    after 0 -> raise "missing tool arguments" end
    receive do
      {:request, request} ->
        assistant = Enum.at(request.messages, 3)
        value = request.messages |> List.last() |> Map.fetch!(:content) |> Json.parse!()
        check(assistant.content == "[REDACTED:email]", "pii assistant history")
        check(hd(assistant.tool_calls).arguments["email"] == "[REDACTED:email]", "pii assistant tool call")
        check(value == %{"nested" => ["[REDACTED:email]", %{"ssn" => "[REDACTED:ssn]"}]}, "pii nested result")
    after 0 -> raise "missing second pii request" end
    check(history.content == "a@b.com", "pii session unchanged")
    plain = fn request -> send(parent, {:plain, hd(request.messages).content}); {:ok, Models.response(Models.message_assistant("ok"))} end
    {:ok, _, _} = Agent.run_agent(Agent.new_agent_options(plain), Models.session("s1"), "a@b.com")
    receive do {:plain, text} -> check(text == "a@b.com", "pii default disabled") after 0 -> raise "missing plain request" end
  end

  defp test_agent_structured do
    schema = %{"type" => "object", "required" => ["name"], "properties" => %{"name" => %{"type" => "string"}}}
    config = Middleware.structured_output(schema, 1, fn _ -> ~s({"name":"fixed"}) end)
    options = %{Agent.new_agent_options(Agent.static_model("bad")) | structured_output: config, events: Sink.new()}
    {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "x")
    check(result.output == ~s({"name":"fixed"}), "structured repaired output")
    check(options.events.kinds == ["run.started", "run.completed"], "structured success event")
    for {text, repairer, repairs} <- [{"{}", nil, 0}, {"bad", fn _ -> "" end, 1}, {"bad", fn _ -> "{}" end, 1}, {"bad", fn _ -> nil end, 1}, {"bad", fn _ -> "{}" end, -1}] do
      config = Middleware.structured_output(schema, repairs, repairer)
      options = %{Agent.new_agent_options(Agent.static_model(text)) | structured_output: config, events: Sink.new()}
      {:error, "AGENT_STRUCTURED_OUTPUT", options} = Agent.run_agent(options, Models.session("s1"), "x")
      check(options.events.kinds == ["run.started", "run.failed"], "structured failure event")
    end
    error = ArgumentError.exception("repair failed")
    repairer = fn _ -> raise error end
    config = Middleware.structured_output(schema, 1, repairer)
    check(Middleware.apply_structured(config, "bad") == {:error, error}, "structured helper preserves repair exception")
    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [Models.tool_call("c", "echo", %{})])),
      Models.response(Models.message_assistant("bad"))
    ])
    options = %{Agent.new_agent_options(model) | structured_output: config, tools: [Agent.new_tool("echo", "Echo")], events: Sink.new()}
    {:error, ^error, returned} = Agent.run_agent(options, Models.session("s1"), "x")
    check(returned.events.kinds == ["run.started", "tool.call", "run.failed"], "repair exception failure lifecycle")
    check(returned.model.index == 2 and hd(returned.tools).calls == 1, "repair exception retains run state")
    options = %{Agent.new_agent_options(Agent.static_model("bad")) | structured_output: config}
    {:error, ^error, returned} = Agent.run_agent(options, Models.session("s1"), "x")
    check(returned.events == nil, "repair exception without event sink")
    parent = self()
    cleanup_options = %{Agent.new_agent_options(Agent.static_model("bad")) |
      structured_output: config,
      middleware: [%{after_run: fn _, _ -> send(parent, :cleaned) end}]}
    {:error, ^error, _} = Agent.run_agent(cleanup_options, Models.session("s1"), "x")
    check(receive_messages() == [:cleaned], "repair exception runs after_run")
    config = Middleware.structured_output(schema, 0)
    options = %{Agent.new_agent_options(Agent.static_model(~s({"name":"ok"}))) | structured_output: config}
    {:ok, result, _} = Agent.run_agent(options, Models.session("s1"), "x")
    check(result.output == ~s({"name":"ok"}), "structured valid output")
    model = Agent.scripted_model([
      Models.response(Models.message_assistant("not json", [Models.tool_call("c", "echo", %{})])),
      Models.response(Models.message_assistant(~s({"name":"ok"})))
    ])
    options = %{Agent.new_agent_options(model) | structured_output: config, tools: [Agent.new_tool("echo", "Echo")]}
    {:ok, result, _} = Agent.run_agent(options, Models.session("s1"), "x")
    check(result.steps == 2, "structured validates only final response")
    {:ok, result, _} = Agent.run_agent(Agent.new_agent_options(Agent.static_model("bad")), Models.session("s1"), "x")
    check(result.output == "bad", "structured default disabled")
  end

  defp test_agent_limits do
    parent = self()
    tool = Agent.new_tool("echo", "Echo", fn _ -> send(parent, :tool_invoked); "ok" end)
    calls = [Models.tool_call("1", "echo", %{}), Models.tool_call("2", "echo", %{})]
    model = fn _ -> send(parent, :model_invoked); {:ok, Models.response(Models.message_assistant("", calls))} end
    options = %{Agent.new_agent_options(model) | tools: [tool], call_limit: Middleware.call_limit(0, 1), events: Sink.new()}
    for _ <- 1..2 do
      {:error, "AGENT_TOOL_CALL_LIMIT", returned} = Agent.run_agent(options, Models.session("s1"), "x")
      check(hd(returned.tools).calls == 1, "tool budget blocks second invocation")
      check(returned.events.kinds == ["run.started", "tool.call", "run.failed"], "tool budget events")
      receive do :model_invoked -> :ok after 0 -> raise "model not invoked" end
      receive do :tool_invoked -> :ok after 0 -> raise "tool not invoked" end
      receive do :tool_invoked -> raise "tool exceeded limit" after 0 -> :ok end
    end
    one_call = fn _ -> send(parent, :model_invoked); {:ok, Models.response(Models.message_assistant("", [hd(calls)]))} end
    options = %{Agent.new_agent_options(one_call) | tools: [tool], call_limit: Middleware.call_limit(1, 0), events: Sink.new()}
    {:error, "AGENT_MODEL_CALL_LIMIT", returned} = Agent.run_agent(options, Models.session("s1"), "x")
    check(returned.events.kinds == ["run.started", "tool.call", "run.failed"], "model budget events")
    receive do :model_invoked -> :ok after 0 -> raise "model not invoked" end
    receive do :model_invoked -> raise "model exceeded limit" after 0 -> :ok end
    receive do :tool_invoked -> :ok after 0 -> raise "tool not invoked" end
    {:error, "AGENT_MODEL_CALL_LIMIT", _} = Agent.run_agent(returned, Models.session("s1"), "x")
    receive do :model_invoked -> :ok after 0 -> raise "model budget not reset after limit failure" end
    receive do :tool_invoked -> :ok after 0 -> raise "tool not invoked on reused options" end
    success = %{Agent.new_agent_options(Agent.static_model("ok")) | call_limit: Middleware.call_limit(1, 1)}
    {:ok, _, success} = Agent.run_agent(success, Models.session("s1"), "x")
    {:ok, _, _} = Agent.run_agent(success, Models.session("s1"), "x")
    failed = %{Agent.new_agent_options(Agent.failing_model()) | call_limit: Middleware.call_limit(1, 0)}
    {:error, "MODEL_ERROR", failed} = Agent.run_agent(failed, Models.session("s1"), "x")
    {:error, "MODEL_ERROR", _} = Agent.run_agent(failed, Models.session("s1"), "x")
  end


  defp tool_model do
    Agent.scripted_model([
      Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{"text" => "hi"})]), Models.usage(0, 0)),
      Models.response(Models.message_assistant("done"), Models.usage(0, 0))
    ])
  end

  defp test_agent_authorization do
    parent = self()
    Process.put(:actions, [])

    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo", fn args -> send(parent, {:tool, args}); args end)],
        policy: fn action ->
          Process.put(:actions, Process.get(:actions) ++ [action])
          Models.decision(true)
        end,
        middleware: [%{before_tool: fn call -> %{call | arguments: %{"text" => "mutated"}} end}]}

    {:ok, result, _} = Agent.run_agent(options, Models.session("s1"), "go")
    check(result.output == "done", "elixir final arguments output")
    actions = Process.get(:actions) |> Enum.filter(&(&1.kind == "tool.invoke"))
    check(length(actions) == 2, "elixir final arguments reauthorized")
    check(Enum.at(actions, 0).arguments["text"] == "hi", "elixir original arguments")
    check(Enum.at(actions, 1).arguments["text"] == "mutated", "elixir final arguments")
    receive do
      {:tool, arguments} -> check(arguments["text"] == "mutated", "elixir final arguments effect")
    after
      1000 -> raise "elixir final arguments effect missing"
    end

    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [
          Agent.new_tool("echo", "Echo"),
          Agent.new_tool("other", "Other", fn args -> send(parent, {:other, args}); args end)
        ],
        allowed_tools: ["echo", "other"],
        middleware: [%{before_tool: fn call -> %{call | name: "other"} end}]}

    {:ok, _, _} = Agent.run_agent(options, Models.session("s1"), "go")
    receive do
      {:other, _} -> :ok
    after
      1000 -> raise "elixir final name effect missing"
    end

    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo")],
        allowed_tools: ["echo"],
        middleware: [%{before_tool: fn call -> %{call | name: "other"} end}]}

    check(match?({:error, "AGENT_TOOL_NOT_ALLOWED", _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir final name allowlist")

    Process.put(:actions, [])
    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo")],
        policy: fn action ->
          Process.put(:actions, Process.get(:actions) ++ [action])
          Models.decision(true)
        end,
        middleware: [%{}]}

    {:ok, _, _} = Agent.run_agent(options, Models.session("s1"), "go")
    actions = Process.get(:actions) |> Enum.filter(&(&1.kind == "tool.invoke"))
    check(length(actions) == 1, "elixir unchanged single authorization")

    parent = self()
    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo")],
        policy: fn action ->
          if action.kind == "tool.invoke", do: Models.decision(false), else: Models.decision(true)
        end,
        middleware: [%{before_tool: fn call -> send(parent, :middleware); call end}]}

    check(match?({:error, "AGENT_POLICY_DENIED", _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir initial denial")
    receive do
      :middleware -> raise "elixir initial denial ran middleware"
    after
      100 -> :ok
    end
  end

  defp test_agent_lifecycle do
    parent = self()
    options =
      %{Agent.new_agent_options(Agent.static_model("done")) |
        middleware: [
          %{before_run: fn _ -> send(parent, :first_before) end,
            after_run: fn _, _ -> send(parent, :first_after) end},
          %{before_run: fn _ -> raise "startup failed" end,
            after_run: fn _, _ -> send(parent, :second_after) end}
        ]}

    check(match?({:error, message, _} when is_binary(message), Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir startup failure")
    check(receive_messages() == [:first_before, :first_after, :second_after], "elixir startup cleanup")

    parent = self()
    options =
      %{Agent.new_agent_options(Agent.static_model("done")) |
        events: %Sink{kinds: nil},
        middleware: [
          %{before_run: fn _ -> send(parent, :acquire) end,
            after_run: fn _, error -> send(parent, {:release, error}) end}
        ]}

    check(match?({:error, _, _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir startup event failure")
    check(match?([:acquire, {:release, _}], receive_messages()), "elixir startup event cleanup")

    parent = self()
    options =
      %{Agent.new_agent_options(Agent.failing_model()) |
        middleware: [
          %{after_run: fn _, _ -> send(parent, :first_after); raise "cleanup failed" end},
          %{after_run: fn _, _ -> send(parent, :second_after) end}
        ]}

    check(match?({:error, "MODEL_ERROR", _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir after-run preserves run error")
    check(receive_messages() == [:first_after, :second_after], "elixir after-run continues")

    parent = self()
    options =
      %{Agent.new_agent_options(Agent.static_model("done")) |
        middleware: [
          %{after_run: fn _, _ -> send(parent, :first_after); raise "cleanup failed" end},
          %{after_run: fn _, _ -> send(parent, :second_after) end}
        ]}

    check(match?({:error, "cleanup failed", _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "elixir cleanup fail closed")
    check(receive_messages() == [:first_after, :second_after], "elixir cleanup continues")
  end

  defp test_agent_cancellation do
    ref = :atomics.new(1, [])
    parent = self()
    model = fn _request ->
      :atomics.put(ref, 1, 1)
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    options = %{
      Agent.new_agent_options(model) |
        cancellation: fn -> :atomics.get(ref, 1) == 1 end,
        events: Sink.new(),
        on_stream: fn part -> send(parent, {:agent_cancel_stream, part.kind, part.data}) end
    }

    {:error, "AGENT_CANCELLED", options} =
      Agent.run_agent(options, Models.session("s1"), "go")

    check(options.events.kinds == ["run.started", "run.failed"], "elixir model cancellation events")

    streams = receive_messages()

    projections =
      Enum.filter(streams, fn
        {:agent_cancel_stream, "values", %{"status" => "cancelled", "reason" => "AGENT_CANCELLED"}} -> true
        _ -> false
      end)

    check(length(projections) == 1, "elixir cancellation stream projection once")

    throwing_options = %{
      Agent.new_agent_options(Agent.static_model("done")) |
        cancellation: fn -> true end,
        events: Sink.new(),
        on_stream: fn part ->
          if is_map(part.data) and Map.has_key?(part.data, "status") do
            raise "stream failed"
          end
        end
    }

    {:error, "AGENT_CANCELLED", throwing_options} =
      Agent.run_agent(throwing_options, Models.session("s1"), "go")

    check(throwing_options.events.kinds == ["run.started", "run.failed"],
      "elixir cancellation stream failure keeps terminal event")

    tool_ref = :atomics.new(1, [])
    tool = Agent.new_tool("wait", "wait", fn _args ->
      :atomics.put(tool_ref, 1, 1)
      "ok"
    end)

    tool_model = fn request ->
      if length(request.messages) == 1 do
        {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "wait", %{})]))}
      else
        {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    tool_options = %{
      Agent.new_agent_options(tool_model) |
        tools: [tool],
        cancellation: fn -> :atomics.get(tool_ref, 1) == 1 end,
        events: Sink.new()
    }

    {:error, "AGENT_CANCELLED", tool_options} =
      Agent.run_agent(tool_options, Models.session("s1"), "go")

    check(tool_options.events.kinds == ["run.started", "tool.call", "run.failed"], "elixir tool cancellation events")
  end

  defp test_agent_stream do
    parent = self()

    options = %{
      Agent.new_agent_options(Agent.static_model("done")) |
        on_stream: fn part ->
          send(parent, {:stream, part.kind})
          if part.kind == "messages", do: raise("stream failed")
        end,
        events: Sink.new()
    }

    {:error, "STREAM_ERROR", options} =
      Agent.run_agent(options, Models.session("s1"), "go")

    check(stream_messages() == ["values", "messages"], "elixir stream parts")
    check(options.events.kinds == ["run.started", "run.failed"], "elixir stream failure events")
  end

  defp test_agent_parallel do
    parent = self()
    release_ref = :atomics.new(1, [])

    tool = fn name ->
      Agent.new_tool(name, name, fn _args ->
        send(parent, {:started, String.to_atom(name)})
        wait_for_release(release_ref)
        name
      end)
    end

    model = fn request ->
      if length(request.messages) == 1 do
        calls = [
          Models.tool_call("c1", "a", %{}),
          Models.tool_call("c2", "b", %{})
        ]

        {:ok, Models.response(Models.message_assistant("", calls))}
      else
        ids =
          request.messages
          |> Enum.filter(&(&1.role == "tool"))
          |> Enum.map(& &1.tool_id)

        send(parent, {:order, ids})
        {:ok, Models.response(Models.message_assistant("done"))}
      end
    end

    options = %{
      Agent.new_agent_options(model) |
        tools: [tool.("a"), tool.("b")],
        max_parallel_tools: 2
    }

    run = Task.async(fn -> Agent.run_agent(options, Models.session("s1"), "go") end)

    started = [receive_message(2000), receive_message(2000)]
    check(Enum.sort(started) == [{:started, :a}, {:started, :b}], "elixir parallel starts")
    :atomics.put(release_ref, 1, 1)

    {:ok, result, _options} = Task.await(run, 5000)
    check(result.output == "done", "elixir parallel result")
    check(receive_message(2000) == {:order, ["c1", "c2"]}, "elixir parallel order")
  end

  defp test_sse do
    check(Praxo.SSE.parse(
      "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n" <>
        "data: [DONE]\n\n"
    ) == {:ok, "hi"}, "elixir sse complete")

    check(Praxo.SSE.parse(
      "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"
    ) == {:error, "MODEL_STREAM"}, "elixir sse truncated")

    check(Praxo.SSE.parse("data: {\"choices\"\n\n") == {:error, "MODEL_STREAM"},
      "elixir sse half packet")
  end

  defp wait_for_release(ref, attempts \\ 200) do
    cond do
      :atomics.get(ref, 1) == 1 -> :ok
      attempts <= 0 -> raise "parallel release timeout"
      true ->
        Process.sleep(10)
        wait_for_release(ref, attempts - 1)
    end
  end

  defp receive_message(timeout) do
    receive do
      message -> message
    after
      timeout -> raise "message timeout"
    end
  end

  defp stream_messages(acc \\ []) do
    receive do
      {:stream, kind} -> stream_messages(acc ++ [kind])
    after
      0 -> acc
    end
  end

  defp receive_messages(acc \\ []) do
    receive do
      message -> receive_messages(acc ++ [message])
    after
      100 -> acc
    end
  end

  defp test_agent_hitl do
    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("c1", "echo", %{"value" => "original"})
      ])),
      Models.response(Models.message_assistant("done"))
    ])
    options = %{Agent.new_agent_options(model) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> arguments end)],
      interrupt_on: ["echo"],
      on_interrupt_decision: fn _interrupt -> %Praxo.InterruptDecision{action: "approve"} end}
    {:ok, result, options} = Agent.run_agent(options, Models.session("s1"), "go")
    check(result.output == "done" and hd(options.tools).calls == 1, "hitl approve")

    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("c1", "echo", %{"value" => "original"})
      ])),
      Models.response(Models.message_assistant("done"))
    ])
    parent = self()
    options = %{Agent.new_agent_options(model) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> arguments end)],
      policy: fn action ->
        if action.kind == "tool.invoke", do: send(parent, {:hitl_auth, action})
        Models.decision(true)
      end,
      interrupt_on: ["echo"],
      on_interrupt_decision: fn _interrupt ->
        %Praxo.InterruptDecision{action: "edit", arguments: %{"value" => "edited"}}
      end}
    {:ok, _, _} = Agent.run_agent(options, Models.session("s1"), "go")
    receive do {:hitl_auth, _} -> :ok after 0 -> raise "missing hitl authorization" end
    receive do {:hitl_auth, _} -> :ok after 0 -> raise "missing hitl reauthorization" end

    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("c1", "echo", %{"value" => "original"})
      ]))
    ])
    options = %{Agent.new_agent_options(model) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> arguments end)],
      interrupt_on: ["echo"],
      on_interrupt_decision: fn _interrupt -> %Praxo.InterruptDecision{action: "reject"} end}
    {:error, "AGENT_APPROVAL_DENIED", _} = Agent.run_agent(options, Models.session("s1"), "go")

    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("c1", "echo", %{"value" => "original"})
      ]))
    ])
    options = %{Agent.new_agent_options(model) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> arguments end)],
      interrupt_on: ["echo"]}
    {:error, "AGENT_INTERRUPT_UNHANDLED", _} = Agent.run_agent(options, Models.session("s1"), "go")

    model = Agent.scripted_model([
      Models.response(Models.message_assistant("", [
        Models.tool_call("c1", "echo", %{"value" => "original"})
      ])),
      Models.response(Models.message_assistant("done"))
    ])
    options = %{Agent.new_agent_options(model) |
      tools: [Agent.new_tool("echo", "Echo", fn arguments -> arguments end)],
      events: Sink.new(),
      interrupt_on: ["echo"],
      on_interrupt_decision: fn _interrupt -> %Praxo.InterruptDecision{action: "approve"} end}
    {:ok, _, options} = Agent.run_agent(options, Models.session("s1"), "go")
    check(Enum.count(options.events.kinds, &(&1 == "tool.interrupt")) == 1, "hitl event")
  end

  defp test_agent_capacity do
    options = %{Agent.new_agent_options(Agent.static_model("done")) |
      system_prompt: String.duplicate("x", 1000),
      context: Models.context_budget(10, 0),
      events: Sink.new()}
    {:error, "AGENT_CONTEXT_BUDGET", returned} = Agent.run_agent(options, Models.session("s1"), "go")
    check(returned.events.kinds == ["run.started", "run.failed"], "capacity fail-closed events")
  end
  defp test_openai_adapter do
    adapter =
      Praxo.OpenAICompatible.new(
        base_url: "http://example.test/v1",
        model: "test-model",
        transport: fn payload ->
          send(self(), {:adapter_payload, payload})

          {:ok,
           %{
             "choices" => [
               %{
                 "message" => %{
                   "content" => "hello",
                   "tool_calls" => [
                     %{
                       "id" => "c1",
                       "function" => %{"name" => "echo", "arguments" => "{\"text\":\"hi\"}"}
                     }
                   ]
                 },
                 "finish_reason" => "tool_calls"
               }
             ],
             "usage" => %{"prompt_tokens" => 3, "completion_tokens" => 2}
           }}
        end
      )

    request =
      Models.request(
        [%Praxo.Message{role: "user", content: "hi"}],
        [
          Models.tool_spec("echo", "echo", %{
            "type" => "object",
            "properties" => %{"text" => %{"type" => "string"}}
          })
        ]
      )

    {:ok, response} = adapter.(request)
    check(response.message.content == "hello", "adapter content")
    [call] = response.message.tool_calls
    check(call.name == "echo" and call.arguments["text"] == "hi", "adapter tool call")
    check(response.usage.input_tokens == 3 and response.usage.output_tokens == 2, "adapter usage")

    receive do
      {:adapter_payload, payload} ->
        check(payload["model"] == "test-model", "adapter model")
        check(hd(payload["messages"])["role"] == "user", "adapter role")
        check(hd(payload["tools"])["function"]["name"] == "echo", "adapter tool")
        check(
          get_in(hd(payload["tools"]), ["function", "parameters", "properties", "text", "type"]) ==
            "string",
          "adapter tool parameters"
        )
    after
      1000 -> raise "adapter payload not captured"
    end

    stream_model =
      Praxo.OpenAICompatible.streaming_model(
        base_url: "http://example.test/v1",
        model: "test-model",
        stream_transport: fn payload ->
          send(self(), {:stream_payload, payload})

          {:ok,
           "data: {\"choices\":[{\"delta\":{\"content\":\"he\"}}]}\n\n" <>
             "data: {\"choices\":[{\"delta\":{\"content\":\"llo\"}}]}\n\n" <>
             "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," <>
             "\"id\":\"call-1\",\"function\":{\"name\":\"ec\"," <>
             "\"arguments\":\"{\\\"text\\\":\"}}]}}]}\n\n" <>
             "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0," <>
             "\"function\":{\"name\":\"ho\",\"arguments\":\"\\\"hi\\\"}\"}}]}}]," <>
             "\"usage\":{\"prompt_tokens\":4,\"completion_tokens\":2}}\n\n" <>
             "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n" <>
             "data: [DONE]\n\n"}
        end
      )

    {:ok, stream_response, _} =
      Agent.generate_stream(stream_model, request, fn delta ->
        send(self(), {:delta, delta})
        :ok
      end)

    check(stream_response.message.content == "hello", "adapter stream content")
    [stream_call] = stream_response.message.tool_calls
    check(stream_call.name == "echo" and stream_call.arguments["text"] == "hi", "adapter stream tool call")
    check(stream_response.usage.input_tokens == 4 and stream_response.usage.output_tokens == 2, "adapter stream usage")

    receive do
      {:stream_payload, stream_payload} ->
        check(stream_payload["stream"] == true, "adapter stream flag")
    after
      1000 -> raise "adapter stream payload not captured"
    end

    receive do
      {:delta, "he"} -> :ok
    after
      1000 -> raise "adapter first delta missing"
    end

    receive do
      {:delta, "llo"} -> :ok
    after
      1000 -> raise "adapter second delta missing"
    end

    agent_stream_model =
      Praxo.OpenAICompatible.streaming_model(
        base_url: "http://example.test/v1",
        model: "test-model",
        stream_transport: fn _payload ->
          {:ok,
           "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n" <>
             "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\n" <>
             "data: [DONE]\n\n"}
        end
      )

    options = Agent.new_agent_options(agent_stream_model)
    options = %{options | on_delta: fn delta -> send(self(), {:agent_delta, delta}) end}
    {:ok, result, _} = Agent.run_agent(options, Models.session("s1"), "go")
    check(result.output == "ok", "adapter agent stream output")

    receive do
      {:agent_delta, "ok"} -> :ok
    after
      1000 -> raise "adapter agent delta missing"
    end
  end

  defp start_chunked_server do
    {:ok, listener} =
      :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}, reuseaddr: true])

    {:ok, port} = :inet.port(listener)

    pid =
      spawn_link(fn ->
        case :gen_tcp.accept(listener) do
          {:ok, socket} ->
            _ = :gen_tcp.recv(socket, 0, 5_000)
            head =
              "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" <>
                "Transfer-Encoding: chunked\r\n\r\n"

            case :gen_tcp.send(socket, head) do
              :ok ->
                send_chunks(socket, :binary.copy("x", 1_048_576), 17)
                _ = :gen_tcp.send(socket, "0\r\n\r\n")

              _ ->
                :ok
            end

            :gen_tcp.close(socket)

          _ ->
            :ok
        end
      end)

    {port, listener, pid}
  end

  defp send_chunks(_socket, _chunk, 0), do: :ok

  defp send_chunks(socket, chunk, remaining) do
    frame = [Integer.to_string(byte_size(chunk), 16), "\r\n", chunk, "\r\n"]

    case :gen_tcp.send(socket, frame) do
      :ok -> send_chunks(socket, chunk, remaining - 1)
      _ -> :ok
    end
  end

  defp test_httpc_chunked_limit do
    {port, listener, server} = start_chunked_server()

    try do
      adapter =
        Praxo.OpenAICompatible.new(
          base_url: "http://127.0.0.1:#{port}",
          model: "test-model",
          timeout: 5_000
        )

      request = Models.request([%Praxo.Message{role: "user", content: "hi"}], [])
      check(adapter.(request) == {:error, "PROVIDER_HTTP"}, "chunked response budget")
    after
      :gen_tcp.close(listener)
      Process.exit(server, :kill)
    end
  end

  defp with_redirect_server(fun) do
    {port, listener, server} =
      start_http_once(fn socket ->
        :gen_tcp.send(
          socket,
          "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 0\r\n\r\n"
        )
      end)

    try do
      fun.(port)
    after
      :gen_tcp.close(listener)
      Process.exit(server, :kill)
    end
  end

  defp test_http_redirect_refusal do
    request = Models.request([%Praxo.Message{role: "user", content: "hi"}], [])

    for {name, build} <- [
          openai: fn url ->
            Praxo.OpenAICompatible.new(
              base_url: url,
              model: "test-model",
              api_key: "sk-test",
              timeout: 500
            )
          end,
          anthropic: fn url ->
            Praxo.Anthropic.new(
              base_url: url,
              model: "claude-test",
              api_key: "ak-test",
              timeout: 500
            )
          end,
          gemini: fn url ->
            Praxo.Gemini.new(
              base_url: url,
              model: "gemini-test",
              api_key: "gk-test",
              timeout: 500
            )
          end
        ] do
      with_redirect_server(fn port ->
        adapter = build.("http://127.0.0.1:#{port}")
        check(adapter.(request) == {:error, "PROVIDER_HTTP_302"},
          "provider redirect refused #{name}")
      end)
    end

    event = Models.event("tool.call", "s1", "run-1", %{"name" => "echo"})

    with_redirect_server(fn port ->
      sink = Praxo.HarmovelaSink.new(base_url: "http://127.0.0.1:#{port}")
      error = try do
        Sink.emit(sink, event)
        nil
      rescue
        value -> value
      end
      check(match?(%Praxo.Error{code: "HARMOVELA_HTTP"}, error),
        "harmovela redirect refused")
    end)

    with_redirect_server(fn port ->
      sink = Praxo.OtelSink.new(endpoint: "http://127.0.0.1:#{port}/v1/traces")
      error = try do
        Praxo.OtelSink.emit(sink, event)
        nil
      rescue
        value -> value
      end
      check(match?(%Praxo.Error{code: "OTEL_HTTP"}, error),
        "otel redirect refused")
    end)

    with_redirect_server(fn port ->
      metrics = Praxo.OtelMetrics.new(endpoint: "http://127.0.0.1:#{port}/v1/metrics")
      error = try do
        Praxo.OtelMetrics.record_failure(metrics, %{
          "code" => "AGENT_MAX_STEPS",
          "category" => "resource",
          "operation" => "run.execute"
        })
        nil
      rescue
        value -> value
      end
      check(match?(%Praxo.Error{code: "OTEL_HTTP"}, error),
        "otel metrics redirect refused")
    end)
  end

  defp test_anthropic_adapter do
    adapter =
      Praxo.Anthropic.new(
        model: "claude-test",
        api_key: "ak",
        transport: fn payload ->
          send(self(), {:anthropic_payload, payload})

          {:ok,
           %{
             "content" => [
               %{"type" => "text", "text" => "hello"},
               %{"type" => "tool_use", "id" => "tool-1", "name" => "echo", "input" => %{"text" => "hi"}}
             ],
             "stop_reason" => "end_turn",
             "usage" => %{
               "input_tokens" => 3,
               "output_tokens" => 4,
               "cache_read_input_tokens" => 2
             }
           }}
        end
      )

    request =
      Models.request(
        [
          %Praxo.Message{role: "system", content: "be brief"},
          %Praxo.Message{role: "user", content: "hi"}
        ],
        [Models.tool_spec("echo", "Echo", %{"type" => "object"})]
      )

    {:ok, response} = adapter.(request)
    check(response.message.content == "hello", "anthropic content")
    [call] = response.message.tool_calls
    check(call.name == "echo" and call.arguments["text"] == "hi", "anthropic tool call")
    check(response.usage.input_tokens == 3 and response.usage.output_tokens == 4, "anthropic usage")

    receive do
      {:anthropic_payload, payload} ->
        check(payload["system"] == "be brief", "anthropic system")
        check(hd(payload["messages"])["role"] == "user", "anthropic role")
        check(hd(payload["tools"])["input_schema"]["type"] == "object", "anthropic tools")
    after
      1000 -> raise "anthropic payload not captured"
    end

    events = [
      %{"type" => "message_start", "message" => %{"usage" => %{"input_tokens" => 4, "cache_read_input_tokens" => 1}}},
      %{"type" => "content_block_start", "index" => 0, "content_block" => %{"type" => "text", "text" => ""}},
      %{"type" => "content_block_delta", "index" => 0, "delta" => %{"type" => "text_delta", "text" => "he"}},
      %{"type" => "content_block_delta", "index" => 0, "delta" => %{"type" => "text_delta", "text" => "llo"}},
      %{"type" => "content_block_start", "index" => 1, "content_block" => %{"type" => "tool_use", "id" => "call-1", "name" => "echo", "input" => %{}}},
      %{"type" => "content_block_delta", "index" => 1, "delta" => %{"type" => "input_json_delta", "partial_json" => "{\"text\":"}},
      %{"type" => "content_block_delta", "index" => 1, "delta" => %{"type" => "input_json_delta", "partial_json" => "\"hi\"}"}},
      %{"type" => "message_delta", "delta" => %{"stop_reason" => "tool_use"}, "usage" => %{"output_tokens" => 2}},
      %{"type" => "message_stop"}
    ]

    stream_text =
      events
      |> Enum.map(fn event -> "data: " <> Json.encode(event) end)
      |> Enum.join("\n\n")

    stream_model =
      Praxo.Anthropic.streaming_model(
        model: "claude-test",
        api_key: "ak",
        stream_transport: fn payload ->
          send(self(), {:anthropic_stream_payload, payload})
          {:ok, stream_text}
        end
      )

    {:ok, stream_response, _} =
      Agent.generate_stream(stream_model, request, fn delta ->
        send(self(), {:anthropic_delta, delta})
        :ok
      end)

    check(stream_response.message.content == "hello", "anthropic stream content")
    [stream_call] = stream_response.message.tool_calls
    check(stream_call.id == "call-1" and stream_call.name == "echo" and stream_call.arguments["text"] == "hi", "anthropic stream tool call")
    check(stream_response.usage.input_tokens == 4 and stream_response.usage.output_tokens == 2, "anthropic stream usage")

    receive do
      {:anthropic_stream_payload, stream_payload} ->
        check(stream_payload["stream"] == true, "anthropic stream flag")
    after
      1000 -> raise "anthropic stream payload not captured"
    end

    receive do
      {:anthropic_delta, "he"} -> :ok
    after
      1000 -> raise "anthropic delta missing"
    end
  end

  defp test_gemini_adapter do
    adapter =
      Praxo.Gemini.new(
        model: "gemini-test",
        api_key: "gk",
        transport: fn payload ->
          send(self(), {:gemini_payload, payload})

          {:ok,
           %{
             "candidates" => [
               %{
                 "content" => %{
                   "parts" => [
                     %{"text" => "hello"},
                     %{"functionCall" => %{"name" => "echo", "args" => %{"text" => "hi"}}}
                   ]
                 },
                 "finishReason" => "STOP"
               }
             ],
             "usageMetadata" => %{
               "promptTokenCount" => 3,
               "candidatesTokenCount" => 4
             }
           }}
        end
      )

    request =
      Models.request(
        [
          %Praxo.Message{role: "system", content: "be brief"},
          %Praxo.Message{role: "user", content: "hi"}
        ],
        [Models.tool_spec("echo", "Echo", %{"type" => "object"})]
      )

    {:ok, response} = adapter.(request)
    check(response.message.content == "hello", "gemini content")
    [call] = response.message.tool_calls
    check(call.name == "echo" and call.arguments["text"] == "hi", "gemini tool call")
    check(response.usage.input_tokens == 3 and response.usage.output_tokens == 4, "gemini usage")

    receive do
      {:gemini_payload, payload} ->
        check(payload["system_instruction"]["parts"] |> hd() |> Map.get("text") == "be brief", "gemini system")
        check(payload["toolConfig"]["functionCallingConfig"]["mode"] == "AUTO", "gemini tool mode")
    after
      1000 -> raise "gemini payload not captured"
    end

    stream_model =
      Praxo.Gemini.streaming_model(
        model: "gemini-test",
        api_key: "gk",
        stream_transport: fn payload ->
          send(self(), {:gemini_stream_payload, payload})

          {:ok,
           "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n" <>
             "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"}," <>
             "{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]}," <>
             "\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4," <>
             "\"candidatesTokenCount\":2,\"cachedContentTokenCount\":1}}"}
        end
      )

    {:ok, stream_response} =
      stream_model.stream.(request, fn delta -> send(self(), {:gemini_delta, delta}) end)

    receive do
      {:gemini_delta, "he"} -> :ok
    after
      1000 -> raise "gemini delta he missing"
    end

    receive do
      {:gemini_delta, "llo"} -> :ok
    after
      1000 -> raise "gemini delta llo missing"
    end

    check(stream_response.message.content == "hello", "gemini stream content")
    [stream_call] = stream_response.message.tool_calls
    check(stream_call.name == "echo" and stream_call.arguments["text"] == "hi",
      "gemini stream tool call")
    check(stream_response.usage.input_tokens == 4 and stream_response.usage.output_tokens == 2,
      "gemini stream usage")

    receive do
      {:gemini_stream_payload, _payload} -> :ok
    after
      1000 -> raise "gemini stream payload not captured"
    end
  end

  defp test_harmovela_sink do
    parent = self()

    transport = fn request ->
      send(parent, {:harmovela, request})
      {:ok, 201, ""}
    end

    sink =
      Praxo.HarmovelaSink.new(
        base_url: "http://harmovela.test/aep/api/",
        transport: transport
      )

    event = Models.event("tool.call", "s1", "run-123", %{"name" => "echo"})
    returned = Sink.emit(sink, event)
    check(is_struct(returned, Praxo.HarmovelaSink), "harmovela sink state")

    receive do
      {:harmovela, request} ->
        check(request.method == "POST", "harmovela method")
        check(request.url == "http://harmovela.test/aep/api/events", "harmovela path")
        check(request.headers["content-type"] == "application/json", "harmovela content type")
        envelope = Json.parse!(request.body)
        check(envelope["spec_version"] == "0.2", "harmovela spec")
        check(String.starts_with?(envelope["id"], "run-123-"), "harmovela id")
        check(envelope["type"] == "tool.call", "harmovela type")
        check(envelope["source"] == "praxo-core", "harmovela source")

        check(
          Regex.match?(~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{9}Z$/, envelope["created_at"]),
          "harmovela created_at"
        )

        payload = envelope["payload"]
        check(payload["name"] == "echo", "harmovela payload data")
        check(payload["session_id"] == "s1", "harmovela payload session")
        check(payload["run_id"] == "run-123", "harmovela payload run")
    after
      1000 -> raise "harmovela request not captured"
    end

    custom =
      Praxo.HarmovelaSink.new(
        base_url: "http://harmovela.test",
        source: "custom",
        spec_version: "0.3",
        transport: transport
      )

    merged =
      Models.event("tool.call", "s1", nil, %{
        "name" => "echo",
        "session_id" => "event-side",
        "run_id" => "old"
      })

    Sink.emit(custom, merged)

    receive do
      {:harmovela, request} ->
        envelope = Json.parse!(request.body)
        check(envelope["source"] == "custom", "harmovela custom source")
        check(envelope["spec_version"] == "0.3", "harmovela custom spec")
        check(String.starts_with?(envelope["id"], "s1-"), "harmovela session id")
        payload = envelope["payload"]
        check(payload["session_id"] == "s1", "harmovela session override")
        check(payload["run_id"] == "old", "harmovela data run retained")
    after
      1000 -> raise "harmovela merged request not captured"
    end

    for status <- [200, 201, 204, 299] do
      accepted =
        Praxo.HarmovelaSink.new(
          base_url: "http://harmovela.test",
          transport: fn _request -> {:ok, status, ""} end
        )

      Sink.emit(accepted, event)
    end

    failing =
      Praxo.HarmovelaSink.new(
        base_url: "http://harmovela.test",
        transport: fn _request ->
          {:ok, 503, String.duplicate("service down ", 100)}
        end
      )

    error =
      try do
        Sink.emit(failing, event)
        nil
      rescue
        error in Praxo.Error -> error
      end

    check(match?(%Praxo.Error{code: "HARMOVELA_HTTP"}, error), "harmovela error code")
    check(String.contains?(error.message, "503"), "harmovela error status")
    check(String.contains?(error.message, "service down"), "harmovela error body")
    check(String.length(error.message) <= 600, "harmovela bounded error")
  end

  defp test_mcp do
    {:ok, client} = Praxo.Mcp.connect(fake_mcp_options("default"))
    check(client.connected, "mcp connected")
    check(client.protocol_version == "2024-11-05", "mcp protocol version")
    check(client.server_info["name"] == "fake-mcp", "mcp server info")
    {:ok, tools} = Praxo.Mcp.list_tools(client)
    check(Enum.map(tools, & &1.name) == ["add", "echo", "fail", "multi"], "mcp tool names")
    echo = Enum.find(tools, &(&1.name == "echo"))
    check(echo.description == "Echo input", "mcp tool description")
    check(echo.input_schema["type"] == "object", "mcp input schema")
    check(echo.input_schema["properties"]["text"]["type"] == "string", "mcp schema property")
    check(echo.input_schema["required"] == ["text"], "mcp schema required")

    {:ok, adapters} = Praxo.Mcp.tools(client)
    check(length(adapters) == 4, "mcp adapters")
    echo_tool = Enum.find(adapters, &(&1.name == "echo"))
    check(echo_tool.parameters["properties"]["text"]["type"] == "string", "mcp adapter schema")

    options = Praxo.Agent.new_agent_options(Praxo.Agent.static_model("ok"))
    {:ok, registered} = Praxo.Mcp.register_tools(client, options)
    check(length(registered.tools) == 4, "mcp register into options")
    :ok = Praxo.Mcp.close(client)
  end

  defp test_mcp_pagination_errors do
    {:ok, repeated} = Praxo.Mcp.connect(fake_mcp_options("repeated-cursor"))
    check(match?({:error, %Praxo.Error{code: "MCP_PAGINATION"}}, Praxo.Mcp.list_tools(repeated)), "mcp repeated cursor")
    :ok = Praxo.Mcp.close(repeated)

    {:ok, duplicate} = Praxo.Mcp.connect(fake_mcp_options("duplicate-name"))
    check(match?({:error, %Praxo.Error{code: "MCP_DUPLICATE_TOOL"}}, Praxo.Mcp.list_tools(duplicate)), "mcp duplicate name")
    :ok = Praxo.Mcp.close(duplicate)
  end

  defp test_mcp_calls do
    {:ok, client} = Praxo.Mcp.connect(fake_mcp_options("default"))
    check(match?({:ok, "hello"}, Praxo.Mcp.call_tool(client, "echo", %{"text" => "hello"})), "mcp text content")
    check(match?({:ok, %{"sum" => 3}}, Praxo.Mcp.call_tool(client, "add", %{"a" => 1, "b" => 2})), "mcp structured content")
    check(match?({:ok, ["one", "two"]}, Praxo.Mcp.call_tool(client, "multi")), "mcp multiple text content")
    check(match?({:error, %Praxo.Error{code: "MCP_TOOL_ERROR"}}, Praxo.Mcp.call_tool(client, "fail")), "mcp tool error")
    check(match?({:error, %Praxo.Error{code: "MCP_RPC"}}, Praxo.Mcp.request(client, "missing/method", nil)), "mcp rpc error")
    :ok = Praxo.Mcp.close(client)
  end

  defp test_mcp_timeout_and_cleanup do
    marker = mcp_marker()
    {:ok, client} = Praxo.Mcp.connect(fake_mcp_options("hang", marker))
    check(match?({:error, %Praxo.Error{code: "MCP_TIMEOUT"}}, Praxo.Mcp.call_tool(client, "hang", %{}, timeout: 100)), "mcp timeout")
    check(wait_marker(marker, "cancelled:"), "mcp cancellation notification")
    :ok = Praxo.Mcp.close(client)
    check(wait_marker(marker, "exit"), "mcp process cleanup")
    File.rm(marker)
  end

  defp test_mcp_cancellation do
    marker = mcp_marker()
    {:ok, client} = Praxo.Mcp.connect(fake_mcp_options("hang", marker))
    check(match?({:error, %Praxo.Error{code: "MCP_CANCELLED"}}, Praxo.Mcp.call_tool(client, "hang", %{}, cancel: fn -> true end)), "mcp cancelled")
    check(wait_marker(marker, "cancelled:"), "mcp cancelled notification")
    :ok = Praxo.Mcp.close(client)
    File.rm(marker)
  end

  defp test_mcp_http do
    parent = self()

    transport = %{
      request: fn method, _params, _timeout ->
        send(parent, {:http_request, method})

        case method do
          "initialize" ->
            {:ok, %{
              "protocolVersion" => "2025-03-26",
              "serverInfo" => %{"name" => "fake-http"}
            }}

          "tools/list" ->
            {:ok, %{
              "tools" => [
                %{"name" => "echo", "inputSchema" => %{"type" => "object"}}
              ]
            }}

          "tools/call" ->
            {:ok, %{"content" => [%{"type" => "text", "text" => "http-ok"}]}}
        end
      end,
      notify: fn method, _params -> send(parent, {:http_notify, method}) end,
      close: fn -> send(parent, :http_close) end
    }

    {:ok, client} =
      Praxo.Mcp.connect(transport: transport, protocol_version: "2025-03-26")

    check(client.protocol_version == "2025-03-26", "mcp http protocol version")

    check(
      receive do
        {:http_notify, "notifications/initialized"} -> true
      after
        1_000 -> false
      end,
      "mcp http notify"
    )

    {:ok, tools} = Praxo.Mcp.list_tools(client)
    check(Enum.map(tools, & &1.name) == ["echo"], "mcp http tools")
    check(Praxo.Mcp.call_tool(client, "echo", %{}) == {:ok, "http-ok"}, "mcp http call")
    :ok = Praxo.Mcp.close(client)

    check(
      receive do
        :http_close -> true
      after
        1_000 -> false
      end,
      "mcp http close"
    )
  end

  defp start_http_once(responder) do
    {:ok, listener} =
      :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}, reuseaddr: true])

    {:ok, port} = :inet.port(listener)
    parent = self()

    pid =
      spawn(fn ->
        case :gen_tcp.accept(listener) do
          {:ok, socket} ->
            _ = :gen_tcp.recv(socket, 0, 5_000)
            send(parent, :http_request_seen)
            responder.(socket)
            :gen_tcp.close(socket)

          _ ->
            :ok
        end
      end)

    {port, listener, pid}
  end

  defp test_mcp_http_loopback do
    {port, listener, server} =
      start_http_once(fn socket ->
        :gen_tcp.send(socket, "HTTP/1.1 302 Found\r\nLocation: /target\r\nContent-Length: 0\r\n\r\n")
      end)

    try do
      transport = Praxo.McpHttp.transport("http://127.0.0.1:#{port}/mcp", timeout: 2_000)

      check(
        match?({:error, %Praxo.Error{code: "MCP_TRANSPORT"}}, transport.request.("initialize", %{}, 2_000)),
        "mcp http redirect refused"
      )

      check(
        receive do
          :http_request_seen -> true
        after
          500 -> false
        end,
        "mcp http redirect request seen"
      )

      transport.close.()
    after
      :gen_tcp.close(listener)
      Process.exit(server, :kill)
    end

    {port, listener, server} =
      start_http_once(fn socket ->
        :gen_tcp.send(socket, "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\n\r\n")
      end)

    try do
      transport = Praxo.McpHttp.transport("http://127.0.0.1:#{port}/mcp", timeout: 2_000)

      check(
        match?({:error, %Praxo.Error{code: "MCP_TRANSPORT"}}, transport.request.("initialize", %{}, 2_000)),
        "mcp http empty non-2xx rejected"
      )

      transport.close.()
    after
      :gen_tcp.close(listener)
      Process.exit(server, :kill)
    end

    {port, listener, server} =
      start_http_once(fn socket ->
        Process.sleep(400)
        _ = :gen_tcp.send(socket, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}")
        :ok
      end)

    try do
      transport = Praxo.McpHttp.transport("http://127.0.0.1:#{port}/mcp", timeout: 100)

      check(
        match?({:error, %Praxo.Error{code: "MCP_TIMEOUT"}}, transport.request.("initialize", %{}, 100)),
        "mcp http timeout"
      )

      transport.close.()
    after
      :gen_tcp.close(listener)
      Process.exit(server, :kill)
    end
  end

  defp fake_mcp_options(mode, marker \\ nil) do
    executable = System.find_executable("elixir")
    check(executable != nil, "elixir executable")
    args = [Path.join(__DIR__, "fake_mcp_server.exs"), "--mode", mode]
    args = if marker == nil, do: args, else: args ++ ["--marker", marker]
    [command: executable, args: args, timeout: 5_000]
  end

  defp mcp_marker do
    Path.join(System.tmp_dir!(), "praxo-elixir-mcp-#{System.unique_integer([:positive])}.log")
  end

  defp wait_marker(path, text, attempts \\ 200) do
    cond do
      attempts <= 0 ->
        false

      File.exists?(path) and String.contains?(File.read!(path), text) ->
        true

      true ->
        Process.sleep(20)
        wait_marker(path, text, attempts - 1)
    end
  end

  defp test_otel do
    parent = self()

    transport = fn request ->
      send(parent, {:otel, request})
      {:ok, 200, ""}
    end

    sink =
      Praxo.OtelSink.new(
        endpoint: "http://otel.test/v1/traces",
        service_name: "praxo-test",
        transport: transport,
        allowed_data_keys: ["name"]
      )

    event = %Praxo.Event{
      kind: "tool.call",
      session_id: "s1",
      run_id: "run-123",
      data: %{"name" => "echo", "secret" => "hidden"}
    }

    Praxo.OtelSink.emit(sink, event)

    request =
      receive do
        {:otel, value} -> value
      after
        1_000 -> raise "otel request"
      end

    check(request.url == "http://otel.test/v1/traces", "otel url")

    payload = Praxo.Json.parse!(request.body)
    span =
      payload["resourceSpans"]
      |> hd()
      |> Map.fetch!("scopeSpans")
      |> hd()
      |> Map.fetch!("spans")
      |> hd()

    check(span["name"] == "praxo.tool.call", "otel span name")
    check(String.length(span["traceId"]) == 32, "otel trace id")
    check(String.length(span["spanId"]) == 16, "otel span id")

    attributes =
      Map.new(span["attributes"], fn item ->
        {item["key"], item["value"]["stringValue"]}
      end)

    check(attributes["praxo.event.data.name"] == "echo", "otel allowed data")
    check(!Map.has_key?(attributes, "praxo.event.data.secret"), "otel data excluded")
    check(!Map.has_key?(attributes, "praxo.session.id"), "otel correlation omitted")
    check(!Map.has_key?(attributes, "praxo.run.id"), "otel run correlation omitted")

    correlated_sink =
      Praxo.OtelSink.new(
        endpoint: "http://otel.test/v1/traces",
        transport: transport,
        include_correlation_ids: true
      )

    Praxo.OtelSink.emit(correlated_sink, event)

    correlated_request =
      receive do
        {:otel, value} -> value
      after
        1_000 -> raise "otel correlated request"
      end

    correlated_span =
      Praxo.Json.parse!(correlated_request.body)["resourceSpans"]
      |> hd()
      |> Map.fetch!("scopeSpans")
      |> hd()
      |> Map.fetch!("spans")
      |> hd()

    correlated_attributes =
      Map.new(correlated_span["attributes"], fn item ->
        {item["key"], item["value"]["stringValue"]}
      end)

    check(correlated_attributes["praxo.session.id"] == "s1", "otel correlated session")
    check(correlated_attributes["praxo.run.id"] == "run-123", "otel correlated run")

    failing =
      Praxo.OtelSink.new(
        endpoint: "http://otel.test/v1/traces",
        transport: fn _request -> {:ok, 503, "down"} end
      )

    error =
      try do
        Praxo.OtelSink.emit(failing, event)
        nil
      rescue
        value -> value
      end

    check(match?(%Praxo.Error{code: "OTEL_HTTP"}, error), "otel error")
  end

  defp test_otel_metrics do
    parent = self()

    transport = fn request ->
      send(parent, {:otel_metrics, request})
      {:ok, 200, ""}
    end

    metrics =
      Praxo.OtelMetrics.new(
        endpoint: "http://otel.test/v1/metrics",
        service_name: "praxo-test",
        transport: transport
      )

    Praxo.OtelMetrics.record_failure(metrics, %{
      "code" => "AGENT_MAX_STEPS",
      "category" => "resource",
      "operation" => "run.execute"
    })

    request =
      receive do
        {:otel_metrics, value} -> value
      after
        1_000 -> raise "otel metrics request"
      end

    check(request.url == "http://otel.test/v1/metrics", "otel metrics url")
    payload = Praxo.Json.parse!(request.body)
    metric = payload["resourceMetrics"] |> hd() |> Map.fetch!("scopeMetrics") |> hd() |> Map.fetch!("metrics") |> hd()
    check(metric["name"] == "praxo.execution.failures", "otel metric name")
    point = metric["sum"]["dataPoints"] |> hd()
    metric_attributes = Map.new(point["attributes"], fn item -> {item["key"], item["value"]["stringValue"]} end)

    check(
      metric_attributes == %{
        "code" => "AGENT_MAX_STEPS",
        "category" => "resource",
        "operation" => "run.execute"
      },
      "otel bounded metric labels"
    )

    rejecting =
      Praxo.OtelMetrics.new(
        endpoint: "http://otel.test/v1/metrics",
        transport: fn _request -> raise "must not send" end
      )

    reject_error =
      try do
        Praxo.OtelMetrics.record_failure(rejecting, %{
          "code" => "AGENT_MAX_STEPS",
          "category" => "resource",
          "operation" => "run.execute",
          "run_id" => "run-123"
        })
        nil
      rescue
        value -> value
      end

    check(match?(%ArgumentError{}, reject_error), "otel metrics rejects unbounded labels")

    failing =
      Praxo.OtelMetrics.new(
        endpoint: "http://otel.test/v1/metrics",
        transport: fn _request -> {:ok, 503, "down"} end
      )

    failing_error =
      try do
        Praxo.OtelMetrics.record_failure(failing, %{
          "code" => "AGENT_MAX_STEPS",
          "category" => "resource",
          "operation" => "run.execute"
        })
        nil
      rescue
        value -> value
      end

    check(match?(%Praxo.Error{code: "OTEL_HTTP"}, failing_error), "otel metrics error")
  end

  defp test_retriever do
    document = %Praxo.Document{id: "doc-1", content: "hello:3", score: 0.5}
    check(Praxo.Document.wire(document)["score"] == 0.5, "retriever wire")
    retriever = Praxo.FuncRetriever.new(fn query, limit ->
      [%Praxo.Document{id: "doc-1", content: "#{query}:#{limit}"}]
    end)

    documents = Praxo.FuncRetriever.retrieve(retriever, "hello", 3)
    check(length(documents) == 1 and hd(documents).content == "hello:3", "retriever")
  end

  defp test_delegation do
    manager = Praxo.SubagentManager.new(fn _request ->
      %Praxo.SubagentResult{output: "done"}
    end)

    request = %Praxo.SubagentRequest{
      parent_session_id: "parent",
      agent_id: "child",
      prompt: "do",
      mode: "fork"
    }

    task = Praxo.SubagentManager.launch(manager, request)
    final = Praxo.SubagentManager.wait(manager, task.id, 2_000)
    check(final.status == "completed" and final.output == "done", "delegation completed")

    failing = Praxo.SubagentManager.new(fn _request -> raise "boom" end)
    failed =
      failing
      |> then(&Praxo.SubagentManager.launch(&1, request))
      |> then(&Praxo.SubagentManager.wait(failing, &1.id, 2_000))

    check(failed.status == "failed" and String.contains?(failed.error, "boom"),
          "delegation failed")

    parent = self()

    update_manager =
      Praxo.SubagentManager.new(
        fn _request ->
          Process.sleep(100)
          %Praxo.SubagentResult{output: "released"}
        end,
        fn task_id, prompt -> send(parent, {:update, task_id, prompt}) end
      )

    update_task = Praxo.SubagentManager.launch(update_manager, request)
    wait_status(update_manager, update_task.id, "running")
    Praxo.SubagentManager.update(update_manager, update_task.id, "steer")

    receive do
      {:update, task_id, "steer"} ->
        check(task_id == update_task.id, "delegation update")
    after
      1_000 -> raise "delegation update"
    end

    blocking =
      Praxo.SubagentManager.new(fn _request ->
        Process.sleep(10_000)
        %Praxo.SubagentResult{output: "late"}
      end)

    cancel_task = Praxo.SubagentManager.launch(blocking, request)
    wait_status(blocking, cancel_task.id, "running")
    Praxo.SubagentManager.cancel(blocking, cancel_task.id)
    canceled = Praxo.SubagentManager.wait(blocking, cancel_task.id, 2_000)
    check(canceled.status == "canceled", "delegation canceled")
  end

  defp wait_status(manager, task_id, status, attempts \\ 200) do
    task = Praxo.SubagentManager.check(manager, task_id)

    cond do
      attempts <= 0 ->
        raise "status did not become #{status}"

      task != nil and task.status == status ->
        true

      true ->
        Process.sleep(10)
        wait_status(manager, task_id, status, attempts - 1)
    end
  end

  defp test_agent_model_authorization do
    parent = self()

    model = fn _request ->
      send(parent, :model_called)
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    deny_model = fn action ->
      if action.kind == "model.generate" do
        %{allowed: false, reason: "model denied"}
      else
        %{allowed: true}
      end
    end

    options = %{Agent.new_agent_options(model) | policy: deny_model, require_policy: true}

    check(
      match?({:error, "AGENT_POLICY_DENIED", _}, Agent.run_agent(options, Models.session("s1"), "go")),
      "model.generate authorization"
    )

    called =
      receive do
        :model_called -> true
      after
        0 -> false
      end

    check(not called, "denied model is not called")
  end

  defp test_agent_strict_policy do
    malformed = [
      nil,
      false,
      true,
      1,
      "false",
      [],
      %{},
      %{allowed: "false"},
      %{allowed: "true"},
      %{allowed: 1},
      %{allowed: 0},
      %{allowed: nil},
      %{allowed: true, reason: 7},
      RuntimeError.exception("not a decision")
    ]

    for decision <- malformed, kind <- ["model.generate", "tool.invoke"] do
      options =
        %{Agent.new_agent_options(tool_model()) |
          tools: [Agent.new_tool("echo", "Echo", fn args -> args end)],
          allowed_tools: ["echo"],
          policy: fn action ->
            if action.kind == kind, do: decision, else: Models.decision(true)
          end}

      {:error, "AGENT_POLICY_FAILED", returned} =
        Agent.run_agent(options, Models.session("strict"), "go")

      check(hd(returned.tools).calls == 0, "malformed policy zero tool effects")

      if kind == "model.generate" do
        check(returned.model.index == 0, "malformed model policy zero model calls")
      else
        check(returned.model.index == 1, "malformed tool policy model called once")
      end
    end

    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo", fn args -> args end)],
        allowed_tools: ["echo"],
        policy: fn _action -> Models.decision(false) end}

    {:error, "AGENT_POLICY_DENIED", returned} =
      Agent.run_agent(options, Models.session("denied"), "go")

    check(hd(returned.tools).calls == 0, "valid denial zero tool effects")

    options =
      %{Agent.new_agent_options(tool_model()) |
        tools: [Agent.new_tool("echo", "Echo", fn args -> args end)],
        policy: fn _action -> raise("policy unavailable") end}

    {:error, "AGENT_POLICY_FAILED", returned} =
      Agent.run_agent(options, Models.session("failed"), "go")

    check(returned.model.index == 0, "policy exception zero model effects")

    for edit <- [:middleware, :hitl] do
      options =
        %{Agent.new_agent_options(tool_model()) |
          tools: [Agent.new_tool("echo", "Echo", fn args -> args end)],
          allowed_tools: ["echo"],
          policy: fn action ->
            if action.kind == "tool.invoke" and action.arguments["text"] == "changed" do
              %{allowed: "false"}
            else
              Models.decision(true)
            end
          end}

      options =
        if edit == :middleware do
          %{options | middleware: [%{before_tool: fn call -> %{call | arguments: %{"text" => "changed"}} end}]}
        else
          %{options |
            interrupt_on: ["echo"],
            on_interrupt_decision: fn _ ->
              %Praxo.InterruptDecision{action: "edit", arguments: %{"text" => "changed"}}
            end}
        end

      {:error, "AGENT_POLICY_FAILED", returned} =
        Agent.run_agent(options, Models.session("final"), "go")

      check(hd(returned.tools).calls == 0, "malformed final policy zero effects")
    end
  end

end

Praxo.Tests.run()
