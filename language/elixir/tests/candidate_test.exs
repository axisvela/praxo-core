defmodule Praxo.CandidateTests.SpoofError do
  defexception [:code, :message]

  def message(%{message: message}) when is_binary(message), do: message
  def message(%{code: code}), do: code
end

defmodule Praxo.CandidateTests do
  alias Praxo.{Agent, ExecutionCorrelation, Json, Middleware, Models}
  alias Praxo.Candidate.{Boundary, Error, Options, Runner}
  alias Praxo.CandidateTests.SpoofError

  def run do
    test_required_controls()
    test_scope()
    test_independent_opt_outs()
    test_requirement_precedence()
    test_retained_governance()
    test_assembly_snapshot()
    test_revalidation()
    test_boundary_classification()
    test_projection_and_primary()
    test_streaming()
    test_execution_correlation()
    test_trusted_identity()
    test_legacy_default()
    test_strict_policy_decisions()
    test_catalog_metadata()
    IO.puts("elixir candidate tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp allow_policy, do: fn _action -> Models.decision(true) end
  defp deny_policy, do: fn _action -> Models.decision(false) end

  defp base(model) do
    %Options{model: model, policy: allow_policy(), allowed_tools: []}
  end

  defp run(options) do
    Runner.run(options, Models.session("candidate"), "go")
  end

  defp failure(options, code) do
    case run(options) do
      {:error, %Error{code: ^code} = error, _} ->
        error

      {:error, %Error{code: other}, _} ->
        raise("expected #{code}, got #{other}")

      {:error, other, _} ->
        raise("expected #{code}, got #{inspect(other)}")

      {:ok, result, _} ->
        raise("expected #{code}, got success #{inspect(result.output)}")
    end
  end

  defp requesting(name) do
    fn _request ->
      {:ok,
       Models.response(
         Models.message_assistant("", [Models.tool_call("c1", name, %{})])
       )}
    end
  end

  defp drain(tag, acc \\ []) do
    receive do
      {^tag, body} -> drain(tag, acc ++ [body])
    after
      100 -> acc
    end
  end

  defp test_required_controls do
    ref = :atomics.new(1, [])

    guarded = fn _request ->
      :atomics.add(ref, 1, 1)
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    events =
      Praxo.OtelSink.new(transport: fn _request -> raise "validation must precede events" end)

    middleware = [%{before_run: fn _state -> raise "validation must precede middleware" end}]

    options = %Options{model: guarded, events: events, middleware: middleware}
    failure(options, "AGENT_POLICY_REQUIRED")

    options = %{options | allow_no_policy: true}
    failure(options, "AGENT_TOOL_SCOPE_REQUIRED")

    options = %{options | allow_no_policy: false, allow_all_tools: true}
    failure(options, "AGENT_POLICY_REQUIRED")

    check(:atomics.get(ref, 1) == 0, "missing controls cannot access model")

    options = %{options | allow_no_policy: true, events: nil, middleware: []}
    {:ok, result, _} = run(options)
    check(result.output == "done", "independent explicit opt-outs")

    failure(%{options | model: nil}, "AGENT_MODEL_REQUIRED")
    failure(%{options | model: guarded, allow_no_policy: "yes"}, "AGENT_INVALID_OPTIONS")
    failure(%{options | allow_no_policy: true, allowed_tools: []}, "AGENT_INVALID_OPTIONS")
  end

  defp test_scope do
    ref = :atomics.new(1, [])

    echo =
      Agent.new_tool("echo", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "ok"
      end)

    error =
      failure(
        %Options{
          model: requesting("echo"),
          policy: allow_policy(),
          tools: [echo],
          allowed_tools: []
        },
        "AGENT_TOOL_NOT_ALLOWED"
      )

    check(error.operation == "tool.authorize", "empty scope tool authorize")
    check(:atomics.get(ref, 1) == 0, "explicit empty scope invokes no tools")

    parent = self()

    capture = fn request ->
      send(parent, {:specs, Enum.map(request.tools, fn spec -> spec.name end)})
      {:ok, Models.response(Models.message_assistant("no tools"))}
    end

    options = %Options{
      model: capture,
      policy: allow_policy(),
      tools: [echo],
      allowed_tools: [],
      require_tool_scope: true
    }

    {:ok, result, _} = run(options)
    check(result.output == "no tools", "empty scope valid with legacy require flag")

    receive do
      {:specs, names} -> check(names == [], "empty scope advertises zero tools")
    after
      1000 -> raise("missing specs")
    end

    failure(
      %{options | model: Agent.static_model("x"), allowed_tools: nil},
      "AGENT_TOOL_SCOPE_REQUIRED"
    )

    error =
      failure(
        %Options{
          model: requesting("missing"),
          policy: allow_policy(),
          tools: [],
          allowed_tools: ["missing"]
        },
        "TOOL_NOT_FOUND"
      )

    check(error.operation == "tool.resolve", "unregistered scoped name")

    model =
      Agent.scripted_model([
        Models.response(
          Models.message_assistant("", [Models.tool_call("c1", "echo", %{})])
        ),
        Models.response(Models.message_assistant("done"))
      ])

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [echo],
      allowed_tools: nil,
      allow_all_tools: true
    }

    {:ok, result, _} = run(options)
    check(result.output == "done", "all-tools opt-out output")
    check(:atomics.get(ref, 1) == 1, "all-tools opt-out permits registered tool")
  end

  defp test_independent_opt_outs do
    options = %Options{
      model: Agent.static_model("done"),
      policy: nil,
      allowed_tools: nil,
      allow_no_policy: true,
      allow_all_tools: true
    }

    {:ok, result, _} = run(options)
    check(result.output == "done", "independent opt-outs can be combined")

    failure(%{options | require_policy: true}, "AGENT_POLICY_REQUIRED")
    failure(%{options | require_tool_scope: true}, "AGENT_TOOL_SCOPE_REQUIRED")

    failure(%{options | policy: deny_policy(), allow_no_policy: false}, "AGENT_POLICY_DENIED")

    echo = Agent.new_tool("echo", "", fn _arguments -> "ok" end)

    options = %Options{
      model: requesting("echo"),
      policy: allow_policy(),
      tools: [echo],
      allowed_tools: nil,
      allow_all_tools: true,
      tool_selection: Middleware.tool_selection([])
    }

    failure(options, "AGENT_TOOL_NOT_SELECTED")

    ref = :atomics.new(1, [])

    limited =
      Agent.new_tool("echo", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "ok"
      end)

    calls = [
      Models.tool_call("one", "echo", %{}),
      Models.tool_call("two", "echo", %{})
    ]

    model = fn _request ->
      {:ok, Models.response(Models.message_assistant("", calls))}
    end

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [limited],
      allowed_tools: nil,
      allow_all_tools: true,
      call_limit: Middleware.call_limit(0, 1)
    }

    failure(options, "AGENT_TOOL_CALL_LIMIT")
    check(:atomics.get(ref, 1) == 1, "all-tools opt-out preserves tool-call limit")

    options = %Options{
      model: Agent.static_model("done"),
      policy: allow_policy(),
      allowed_tools: [],
      cancellation: fn -> true end
    }

    failure(options, "AGENT_CANCELLED")
  end

  defp test_requirement_precedence do
    ref = :atomics.new(1, [])

    model = fn _request ->
      :atomics.add(ref, 1, 1)
      {:ok, Models.response(Models.message_assistant("done"))}
    end

    echo = Agent.new_tool("echo", "", fn _arguments -> "ok" end)

    options = %Options{
      model: model,
      policy: nil,
      tools: [echo],
      allowed_tools: nil,
      allow_no_policy: true,
      allow_all_tools: true,
      require_policy: true
    }

    error = failure(options, "AGENT_POLICY_REQUIRED")
    check(error.operation == "run.validate", "required policy classification")

    failure(%{options | require_policy: false, require_tool_scope: true}, "AGENT_TOOL_SCOPE_REQUIRED")
    check(:atomics.get(ref, 1) == 0, "required controls block model access")
  end

  defp test_retained_governance do
    ref = :atomics.new(1, [])

    echo =
      Agent.new_tool("echo", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "ok"
      end)

    later =
      Agent.new_tool("later", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "later"
      end)

    options = %Options{
      model: requesting("echo"),
      policy: allow_policy(),
      tools: [echo, later],
      allowed_tools: ["echo"],
      middleware: [%{before_tool: fn call -> %{call | name: "later"} end}]
    }

    error = failure(options, "AGENT_TOOL_NOT_ALLOWED")
    check(error.operation == "tool.authorize", "retained scope rename denied")
    check(:atomics.get(ref, 1) == 0, "retained scope rename leaves zero effects")

    options = %Options{
      model: fn _request ->
        :atomics.add(ref, 1, 1)
        {:ok, Models.response(Models.message_assistant("done"))}
      end,
      policy: allow_policy(),
      allowed_tools: []
    }

    failure(%{options | policy: nil}, "AGENT_POLICY_REQUIRED")
    check(:atomics.get(ref, 1) == 0, "retained policy removal leaves zero effects")
  end

  defp test_assembly_snapshot do
    ref = :atomics.new(1, [])

    echo =
      Agent.new_tool("echo", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "ok"
      end)

    late =
      Agent.new_tool("later", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        "late"
      end)

    options = %Options{
      model: requesting("later"),
      policy: allow_policy(),
      tools: [echo],
      allowed_tools: nil
    }

    options = Options.all_registered_tools(options)
    check(options.allowed_tools == ["echo"], "assembly snapshots registered names")

    failure(%{options | tools: [echo, late]}, "AGENT_TOOL_NOT_ALLOWED")
    check(:atomics.get(ref, 1) == 0, "late registration not permitted")

    model =
      Agent.scripted_model([
        Models.response(
          Models.message_assistant("", [Models.tool_call("c1", "later", %{})])
        ),
        Models.response(Models.message_assistant("done"))
      ])

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [echo, late],
      allowed_tools: nil
    }

    options = Options.all_registered_tools(options)
    {:ok, result, _} = run(options)
    check(result.output == "done", "fresh assembly output")
    check(:atomics.get(ref, 1) == 1, "fresh assembly sees registration")

    options = %Options{
      model: requesting("later"),
      policy: allow_policy(),
      tools: [],
      allowed_tools: nil
    }

    options = Options.all_registered_tools(options)
    failure(%{options | tools: [late]}, "AGENT_TOOL_NOT_ALLOWED")
  end

  defp test_revalidation do
    options = %Options{
      model: Agent.static_model("legacy"),
      policy: nil,
      allowed_tools: nil,
      allow_no_policy: true,
      allow_all_tools: true
    }

    {:ok, result, _} = run(options)
    check(result.output == "legacy", "candidate permissive opt-outs run")

    failure(%{options | allow_no_policy: false}, "AGENT_POLICY_REQUIRED")
    failure(%{options | allow_all_tools: false}, "AGENT_TOOL_SCOPE_REQUIRED")

    good = base(Agent.static_model("ok"))
    {:ok, _, _} = run(good)
    failure(%{good | policy: nil}, "AGENT_POLICY_REQUIRED")

    legacy_error = failure(Agent.new_agent_options(Agent.static_model("x")), "AGENT_INVALID_OPTIONS")
    check(legacy_error.operation == "run.validate", "legacy options rejected at run.validate")
    failure(%{good | allowed_tools: [12]}, "AGENT_INVALID_OPTIONS")
  end

  defp test_boundary_classification do
    native = RuntimeError.exception("credential=do-not-export")

    error = failure(%Options{model: fn _ -> raise native end, policy: allow_policy(), allowed_tools: []}, "AGENT_MODEL_FAILED")
    check(error.operation == "model.generate", "model operation")
    check(error.cause == native, "model native cause")

    error = failure(%Options{model: Agent.static_model("x"), policy: fn _ -> raise native end, allowed_tools: []}, "AGENT_POLICY_FAILED")
    check(error.operation == "policy.authorize", "policy operation")
    check(error.cause == native, "policy native cause")

    options = %Options{
      model: Agent.static_model("x"),
      policy: allow_policy(),
      allowed_tools: [],
      middleware: [%{before_run: fn _state -> raise native end}]
    }

    error = failure(options, "MIDDLEWARE_FAILED")
    check(error.operation == "middleware.invoke", "middleware operation")
    check(error.cause == native, "middleware native cause")

    sink = Praxo.OtelSink.new(transport: fn _request -> raise native end)
    options = %Options{model: Agent.static_model("x"), policy: allow_policy(), allowed_tools: [], events: sink}
    error = failure(options, "SINK_DELIVERY_FAILED")
    check(error.operation == "sink.emit", "sink operation")
    check(error.cause == native, "sink native cause")

    tool = Agent.new_tool("echo", "", fn _arguments -> raise native end)
    options = %Options{model: requesting("echo"), policy: allow_policy(), tools: [tool], allowed_tools: ["echo"]}
    error = failure(options, "TOOL_INVOCATION_FAILED")
    check(error.operation == "tool.invoke", "tool invocation operation")
    check(error.cause == native, "tool invocation cause")

    bad = Agent.new_tool("echo", "", fn _arguments -> self() end)
    options = %Options{model: requesting("echo"), policy: allow_policy(), tools: [bad], allowed_tools: ["echo"]}
    error = failure(options, "TOOL_RESULT")
    check(error.operation == "tool.result", "tool result operation")

    options = %Options{model: Agent.static_model("x"), policy: allow_policy(), allowed_tools: [], on_delta: fn _delta -> :ok end}
    error = failure(options, "MODEL_OPERATION_UNSUPPORTED")
    check(error.operation == "model.stream", "unsupported streaming operation")

    provider = fn _request -> {:error, "MODEL_ERROR"} end
    options = %Options{model: provider, policy: allow_policy(), allowed_tools: []}
    error = failure(options, "AGENT_MODEL_FAILED")
    check(error.operation == "model.generate", "provider fallback operation")

    options = %{options | model: fn _request -> raise RuntimeError.exception("totally different text") end}
    check(failure(options, "AGENT_MODEL_FAILED").code == "AGENT_MODEL_FAILED", "message text does not classify")

    spoof = fn _request -> raise SpoofError, code: "AGENT_CANCELLED", message: "spoof" end
    options = %{options | model: spoof}
    check(failure(options, "AGENT_MODEL_FAILED").code == "AGENT_MODEL_FAILED", "spoof identity not trusted")
  end

  defp test_projection_and_primary do
    parent = self()
    native = RuntimeError.exception("credential=do-not-export")

    sink =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          send(parent, {:sink_body, request.body})
          {:ok, 200, ""}
        end
      )

    options = %Options{model: fn _ -> raise native end, policy: allow_policy(), allowed_tools: [], events: sink}
    {:error, error, _} = run(options)
    check(error.code == "AGENT_MODEL_FAILED", "primary code")
    check(error.cause == native, "primary native cause")

    projection = Error.projection(error)

    check(
      Enum.sort(Map.keys(projection)) == ["category", "code", "operation"],
      "projection allowlist keys"
    )

    failed =
      drain(:sink_body)
      |> Enum.find(fn body -> String.contains?(body, ~s("type":"run.failed")) end)

    check(failed != nil, "failed event delivered")
    check(String.contains?(failed, "AGENT_MODEL_FAILED"), "failed event code")
    check(String.contains?(failed, "model.generate"), "failed event operation")
    check(not String.contains?(failed, "credential"), "failed event excludes native message")
    check(not String.contains?(failed, "do-not-export"), "failed event excludes credentials")

    reporting =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          if String.contains?(request.body, ~s("type":"run.failed")) do
            raise("report credential")
          else
            {:ok, 200, ""}
          end
        end
      )

    options = %Options{model: fn _ -> raise native end, policy: allow_policy(), allowed_tools: [], events: reporting}
    {:error, error, _} = run(options)
    check(error.code == "AGENT_MODEL_FAILED" and error.cause == native, "reporting failure cannot replace primary")

    options = %Options{
      model: fn _ -> raise native end,
      policy: allow_policy(),
      allowed_tools: [],
      middleware: [%{after_run: fn _result, _error -> raise "cleanup credential" end}]
    }

    {:error, error, _} = run(options)
    check(error.code == "AGENT_MODEL_FAILED" and error.cause == native, "cleanup cannot replace primary")

    completion_parent = self()

    completion =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          send(completion_parent, {:completion_body, request.body})

          if String.contains?(request.body, ~s("type":"run.completed")) do
            {:error, :boom}
          else
            {:ok, 200, ""}
          end
        end
      )

    options = %Options{model: Agent.static_model("done"), policy: allow_policy(), allowed_tools: [], events: completion}
    {:error, error, _} = run(options)
    check(error.code == "SINK_DELIVERY_FAILED" and error.operation == "sink.emit", "completion delivery failure")

    bodies = drain(:completion_body)
    check(Enum.any?(bodies, fn body -> String.contains?(body, ~s("type":"run.completed")) end), "completed event attempted")
    check(not Enum.any?(bodies, fn body -> String.contains?(body, ~s("type":"run.failed")) end), "no opposite terminal event")
  end

  defp test_streaming do
    options = %Options{model: Agent.static_model("x"), policy: allow_policy(), allowed_tools: [], on_delta: fn _delta -> :ok end}
    error = failure(options, "MODEL_OPERATION_UNSUPPORTED")
    check(error.operation == "model.stream", "unsupported streaming is distinct")

    native = RuntimeError.exception("credential=stream")

    streaming = %{
      stream: fn _request, on_delta ->
        on_delta.("delta")
        {:ok, Models.response(Models.message_assistant("ok"))}
      end
    }

    options = %Options{model: streaming, policy: allow_policy(), allowed_tools: [], on_delta: fn _delta -> raise native end}
    error = failure(options, "STREAM_DELIVERY_FAILED")
    check(error.operation == "stream.deliver", "stream delivery operation")
    check(error.cause == native, "stream delivery native cause")

    parent = self()

    streaming = %{
      stream: fn _request, on_delta ->
        on_delta.("delta")
        {:ok, Models.response(Models.message_assistant("streamed"))}
      end
    }

    options = %Options{
      model: streaming,
      policy: allow_policy(),
      allowed_tools: [],
      on_delta: fn delta -> send(parent, {:delta, delta}) end
    }

    {:ok, result, _} = run(options)
    check(result.output == "streamed", "streamed output")

    receive do
      {:delta, "delta"} -> :ok
    after
      1000 -> raise("missing stream delta")
    end

    options = %Options{model: Agent.static_model("x"), policy: allow_policy(), allowed_tools: [], on_stream: fn _part -> raise native end}
    error = failure(options, "STREAM_DELIVERY_FAILED")
    check(error.operation == "stream.deliver", "on_stream delivery operation")
  end

  defp test_execution_correlation do
    parent = self()

    check(ExecutionCorrelation.current() == nil, "elixir candidate correlation starts nil")
    step = :atomics.new(1, [])

    model = fn _request ->
      send(parent, {:candidate_correlation, {:model, ExecutionCorrelation.current()}})
      call = :atomics.add_get(step, 1, 1)

      response =
        if call == 1 do
          Models.response(
            Models.message_assistant("", [Models.tool_call("c1", "echo", %{})])
          )
        else
          Models.response(Models.message_assistant("done"))
        end

      {:ok, response}
    end

    tool =
      Agent.new_tool("echo", "", fn arguments ->
        send(parent, {:candidate_correlation, {:tool, ExecutionCorrelation.current()}})
        arguments
      end)

    policy = fn _action ->
      send(parent, {:candidate_correlation, {:policy, ExecutionCorrelation.current()}})
      Models.decision(true)
    end

    middleware = %{
      before_run: fn _state ->
        send(parent, {:candidate_correlation, {:middleware, ExecutionCorrelation.current()}})
      end,
      before_tool: fn call ->
        send(parent, {:candidate_correlation, {:middleware, ExecutionCorrelation.current()}})
        call
      end,
      after_run: fn _result, _error ->
        send(parent, {:candidate_correlation, {:middleware, ExecutionCorrelation.current()}})
        :ok
      end
    }

    options = %Options{
      model: model,
      policy: policy,
      tools: [tool],
      allowed_tools: ["echo"],
      middleware: [middleware]
    }

    {:ok, result, _} = run(options)
    check(ExecutionCorrelation.current() == nil, "elixir candidate correlation restored")

    observed = drain(:candidate_correlation)

    expected = %ExecutionCorrelation{
      run_id: result.run_id,
      root_run_id: result.run_id,
      parent_run_id: "",
      session_id: "candidate"
    }

    model_seen = for {:model, value} <- observed, do: value
    tool_seen = for {:tool, value} <- observed, do: value
    policy_seen = for {:policy, value} <- observed, do: value
    middleware_seen = for {:middleware, value} <- observed, do: value

    check(length(model_seen) == 2 and Enum.all?(model_seen, &(&1 == expected)),
      "elixir candidate model correlation")
    check(tool_seen == [expected], "elixir candidate tool correlation")
    check(policy_seen != [] and Enum.all?(policy_seen, &(&1 == expected)),
      "elixir candidate policy correlation")
    check(length(middleware_seen) == 3 and Enum.all?(middleware_seen, &(&1 == expected)),
      "elixir candidate middleware correlation")

    child_model = fn _request ->
      send(parent, {:candidate_correlation, {:child_model, ExecutionCorrelation.current()}})
      {:ok, Models.response(Models.message_assistant("child"))}
    end

    child_options = %Options{
      model: child_model,
      policy: allow_policy(),
      tools: [],
      allowed_tools: []
    }

    parent_model = fn _request ->
      send(parent, {:candidate_correlation, {:parent_before, ExecutionCorrelation.current()}})
      {:ok, child_result, _} =
        Runner.run(child_options, Models.session("candidate-child-session"), "child")
      send(parent, {:candidate_correlation, {:child_result, child_result}})
      send(parent, {:candidate_correlation, {:parent_after, ExecutionCorrelation.current()}})
      {:ok, Models.response(Models.message_assistant("parent"))}
    end

    parent_options = %Options{
      model: parent_model,
      policy: allow_policy(),
      tools: [],
      allowed_tools: []
    }

    {:ok, parent_result, _} =
      Runner.run(parent_options, Models.session("candidate-parent-session"), "go")
    check(ExecutionCorrelation.current() == nil, "elixir candidate nested correlation cleared")

    nested = drain(:candidate_correlation)
    parent_before = for {:parent_before, value} <- nested, do: value
    parent_after = for {:parent_after, value} <- nested, do: value
    child_seen = for {:child_model, value} <- nested, do: value
    child_result = nested |> Enum.find_value(fn
      {:child_result, value} -> value
      _ -> nil
    end)

    parent_expected = %ExecutionCorrelation{
      run_id: parent_result.run_id,
      root_run_id: parent_result.run_id,
      parent_run_id: "",
      session_id: "candidate-parent-session"
    }

    check(parent_before == [parent_expected], "elixir candidate nested parent correlation")
    check(parent_after == parent_before, "elixir candidate nested restores parent correlation")
    check(child_result != nil, "elixir candidate child result present")
    check(child_seen != [] and Enum.all?(child_seen, fn value ->
      value != nil and value.run_id == child_result.run_id and
        value.run_id != parent_result.run_id and
        value.root_run_id == parent_result.run_id and
        value.parent_run_id == parent_result.run_id and
        value.session_id == "candidate-child-session"
    end), "elixir candidate child correlation linkage")

    error_seen = fn _request ->
      send(parent, {:candidate_correlation, {:error_model, ExecutionCorrelation.current()}})
      raise "candidate boom"
    end

    error_options = %Options{model: error_seen, policy: allow_policy(), tools: [], allowed_tools: []}
    {:error, error, _} = run(error_options)
    check(error.code == "AGENT_MODEL_FAILED", "elixir candidate error classification")
    check(ExecutionCorrelation.current() == nil,
      "elixir candidate correlation restored after error")
    error_observed = drain(:candidate_correlation)
    error_correlations = for {:error_model, value} <- error_observed, do: value
    check(error_correlations != [] and Enum.all?(error_correlations, &(&1 != nil)),
      "elixir candidate error callback saw correlation")
  end

  defp test_trusted_identity do
    trusted = Praxo.Error.exception(code: "MODEL_HTTP", message: "provider credential")
    options = %Options{model: fn _ -> raise trusted end, policy: allow_policy(), allowed_tools: []}

    error = failure(options, "MODEL_HTTP")
    check(error.operation == "model.generate", "trusted operation")
    check(error.category == "transport", "trusted category")
    check(error.cause == trusted, "trusted cause retained")

    candidate = %Error{
      code: "MODEL_HTTP",
      category: "transport",
      operation: "model.stream",
      cause: :native,
      message: "MODEL_HTTP"
    }

    options = %{options | model: fn _ -> raise candidate end}
    error = failure(options, "MODEL_HTTP")
    check(error == candidate, "candidate identity preserved")

    unknown = Praxo.Error.exception(code: "REMOTE_UNKNOWN", message: "secret")
    options = %{options | model: fn _ -> raise unknown end}
    error = failure(options, "AGENT_MODEL_FAILED")
    check(error.cause == unknown, "unknown remote falls back")
    check(not Map.has_key?(Error.projection(error), "message"), "projection excludes message")
  end

  defp test_strict_policy_decisions do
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
      ref = :atomics.new(1, [])
      tool_ref = :atomics.new(1, [])
      tool = Agent.new_tool("echo", "Echo", fn _args ->
        :atomics.add(tool_ref, 1, 1)
        "ok"
      end)

      model = fn _request ->
        :atomics.add(ref, 1, 1)
        {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{})]))}
      end

      options = %Options{
        model: model,
        policy: fn action ->
          if action.kind == kind, do: decision, else: Models.decision(true)
        end,
        tools: [tool],
        allowed_tools: ["echo"]
      }

      failure(options, "AGENT_POLICY_FAILED")
      check(:atomics.get(tool_ref, 1) == 0, "candidate malformed zero tool effects")

      if kind == "model.generate" do
        check(:atomics.get(ref, 1) == 0, "candidate malformed model zero calls")
      else
        check(:atomics.get(ref, 1) == 1, "candidate malformed tool model once")
      end
    end

    options = %Options{
      model: Agent.static_model("done"),
      policy: fn _action -> Models.decision(false) end,
      allowed_tools: []
    }

    failure(options, "AGENT_POLICY_DENIED")

    for edit <- [:middleware, :hitl] do
      tool_ref = :atomics.new(1, [])
      tool = Agent.new_tool("echo", "Echo", fn _args ->
        :atomics.add(tool_ref, 1, 1)
        "ok"
      end)

      policy = fn action ->
        if action.kind == "tool.invoke" and action.arguments["text"] == "changed" do
          %{allowed: "false"}
        else
          Models.decision(true)
        end
      end

      model = fn _request ->
        {:ok, Models.response(Models.message_assistant("", [Models.tool_call("c1", "echo", %{"text" => "original"})]))}
      end

      options = %Options{
        model: model,
        policy: policy,
        tools: [tool],
        allowed_tools: ["echo"],
        middleware:
          if(edit == :middleware,
            do: [%{before_tool: fn call -> %{call | arguments: %{"text" => "changed"}} end}],
            else: []
          ),
        interrupt_on: if(edit == :hitl, do: ["echo"], else: []),
        on_interrupt_decision:
          if(edit == :hitl,
            do: fn _ -> %Praxo.InterruptDecision{action: "edit", arguments: %{"text" => "changed"}} end,
            else: nil
          )
      }

      failure(options, "AGENT_POLICY_FAILED")
      check(:atomics.get(tool_ref, 1) == 0, "candidate malformed final zero effects")
    end
  end

  defp metadata_read(relative) do
    path = Path.expand("../../..", __DIR__) |> Path.join(relative)
    if File.regular?(path), do: File.read!(path), else: nil
  end

  defp test_legacy_default do
    model = Agent.static_model("legacy")
    {:ok, result, _} = Agent.run_agent(Agent.new_agent_options(model), Models.session("s1"), "go")
    check(result.output == "legacy", "legacy permissive path unchanged")

    check(
      match?(
        {:error, "AGENT_INVALID_OPTIONS", _},
        Agent.run_agent(%{Agent.new_agent_options(model) | require_policy: true}, Models.session("s1"), "go")
      ),
      "legacy required-control guard unchanged"
    )

    check(Praxo.Candidate.target_spec_version() == "0.3.0", "candidate target contract")
    check(Praxo.Candidate.version() == "0.27.0", "candidate version")

    case metadata_read("language/elixir/CANDIDATE_VERSION") do
      nil -> :ok
      version -> check(String.trim(version) == Praxo.Candidate.version(), "candidate version metadata")
    end
  end

  defp test_catalog_metadata do
    versions_doc = metadata_read("spec/contract-versions.json")
    version = Praxo.Candidate.target_spec_version()

    exec_path =
      case versions_doc do
        nil ->
          "spec/execution/errors.json"

        text ->
          doc = Json.parse!(text)
          entry = doc |> Json.get_object("versions") |> Map.get(version, %{})
          check(Json.get_string(entry, "status") in ["active", "supported"], "catalog status active or supported")
          dir = Json.get_string(entry, "execution") || "execution"
          "spec/" <> dir <> "/errors.json"
      end

    case metadata_read(exec_path) do
      nil ->
        :ok

      text ->
        catalog = Json.parse!(text)

        entries =
          catalog
          |> Json.get_array("codes")
          |> Map.new(fn entry -> {Json.get_string(entry, "code"), entry} end)

        known = Boundary.known()
        multi = Boundary.multi()

        check(MapSet.new(Map.keys(entries)) == MapSet.new(Map.keys(known)), "catalog identities covered")

        Enum.each(known, fn {code, {category, operation}} ->
          entry = Map.fetch!(entries, code)
          check(Json.get_string(entry, "category") == category, "category #{code}")
          operations = Json.get_array(entry, "operations")

          if operation == nil do
            check(Enum.sort(Map.get(multi, code, [])) == Enum.sort(operations), "multi operation #{code}")
          else
            check(operation in operations, "operation #{code}")
          end
        end)

        Enum.each(Boundary.fallback(), fn {operation, {code, category}} ->
          entry = Map.fetch!(entries, code)
          check(Json.get_string(entry, "category") == category, "fallback category #{operation}")
          check(operation in Json.get_array(entry, "operations"), "fallback operation #{operation}")
        end)

        case metadata_read("spec/parity/elixir.md") do
          nil ->
            :ok

          parity ->
            check(String.contains?(parity, "Praxo.Candidate.Options"), "parity options")
            check(String.contains?(parity, "Praxo.Candidate.Runner.run"), "parity runner")
            check(String.contains?(parity, "Praxo.Candidate.Error"), "parity error")
        end
    end
  end
end
