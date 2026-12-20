defmodule Praxo.ExecutionContractTests do
  alias Praxo.{Agent, Json, Models, Sink}
  alias Praxo.Candidate.{Options, Runner}

  def run do
    test_exec01_effective_call_history()
    test_exec02_model_middleware_ordering()
    test_exec03_batch_outcome_observation()
    test_exec04_cancellation_terminal_ordering()
    test_exec05_primary_error_precedence()
    test_exec06_completion_delivery_no_opposite()
    IO.puts("elixir execution contract tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp allow_policy, do: fn _action -> Models.decision(true) end

  defp run(options), do: Runner.run(options, Models.session("exec"), "go")

  defp drain(tag, acc \\ []) do
    receive do
      {^tag, value} -> drain(tag, acc ++ [value])
    after
      100 -> acc
    end
  end

  defp drain2(tag, acc \\ []) do
    receive do
      {^tag, a, b} -> drain2(tag, acc ++ [{a, b}])
    after
      100 -> acc
    end
  end

  defp drain3(tag, acc \\ []) do
    receive do
      {^tag, a, b, c} -> drain3(tag, acc ++ [{a, b, c}])
    after
      100 -> acc
    end
  end

  defp terminal?(kind), do: kind in ["run.completed", "run.failed"]
  defp terminal_count(kinds), do: Enum.count(kinds, &terminal?/1)

  defp test_exec01_effective_call_history do
    original_calls = [
      Models.tool_call("original-id", "echo", %{"value" => %{"text" => "original"}}),
      Models.tool_call("untouched-id", "untouched", %{"value" => "untouched"})
    ]

    proposal = Models.message_assistant("tool proposal", original_calls)
    untouched = Models.tool_call("untouched-id", "untouched", %{"value" => "untouched"})
    edited = %{"value" => %{"text" => "edited"}}

    for parallel <- [1, 2],
        mode <- ["hitl-edit", "middleware-replace", "middleware-in-place", "hitl-respond"] do
      parent = self()

      model = fn request ->
        send(parent, {:ec01_request, request})

        if length(request.messages) == 1 do
          {:ok, Models.response(proposal)}
        else
          {:ok, Models.response(Models.message_assistant("final"))}
        end
      end

      echo =
        Agent.new_tool("echo", "", fn arguments ->
          send(parent, {:ec01_exec, "echo", arguments, nil})
          arguments
        end)

      replacement =
        Agent.new_tool("replacement", "", fn arguments ->
          send(parent, {:ec01_exec, "replacement", arguments, nil})
          arguments
        end)

      untouched_tool =
        Agent.new_tool("untouched", "", fn arguments ->
          send(parent, {:ec01_exec, "untouched", arguments, nil})
          arguments
        end)

      extra =
        case mode do
          "middleware-replace" ->
            [
              middleware: [
                %{
                  before_tool: fn call ->
                    if call.id == "original-id" do
                      %{
                        call
                        | id: "replacement-id",
                          name: "replacement",
                          arguments: edited
                      }
                    else
                      call
                    end
                  end
                }
              ]
            ]

          "middleware-in-place" ->
            [
              middleware: [
                %{
                  before_tool: fn call ->
                    if call.id == "original-id", do: %{call | arguments: edited}, else: call
                  end
                }
              ]
            ]

          "hitl-edit" ->
            [
              interrupt_on: ["echo"],
              on_interrupt_decision: fn _interrupt ->
                %Praxo.InterruptDecision{action: "edit", arguments: edited}
              end
            ]

          "hitl-respond" ->
            [
              interrupt_on: ["echo"],
              on_interrupt_decision: fn _interrupt ->
                %Praxo.InterruptDecision{action: "respond", response: "synthetic"}
              end
            ]
        end

      options = %Options{
        model: model,
        policy: allow_policy(),
        tools: [echo, replacement, untouched_tool],
        allowed_tools: ["echo", "replacement", "untouched"],
        max_parallel_tools: parallel
      }

      options = struct(options, extra)
      {:ok, result, _options} = run(options)

      label = "#{mode}/parallel-#{parallel}"
      check(result.output == "final", "#{label}: final output")

      requests = drain(:ec01_request)
      check(length(requests) == 2, "#{label}: two model requests")

      [first, second] = requests
      check(first.messages == [Models.message("user", "go")], "#{label}: initial history")

      {effective, result_value, expected_tool} =
        case mode do
          "hitl-edit" ->
            {%{hd(original_calls) | arguments: edited}, edited, "echo"}

          "middleware-replace" ->
            {Models.tool_call("replacement-id", "replacement", edited), edited, "replacement"}

          "middleware-in-place" ->
            {%{hd(original_calls) | arguments: edited}, edited, "echo"}

          "hitl-respond" ->
            {hd(original_calls), "synthetic", nil}
        end

      untouched_value = %{"value" => "untouched"}

      expected_history = [
        Models.message("user", "go"),
        %{proposal | tool_calls: [effective, untouched]},
        Models.message_tool(Json.encode(result_value), effective.id),
        Models.message_tool(Json.encode(untouched_value), "untouched-id")
      ]

      check(
        second.messages == expected_history,
        "#{label}: history matches final authorized calls and ids"
      )

      executed = drain3(:ec01_exec)
      names = Enum.map(executed, fn {name, _args, _extra} -> name end)

      case expected_tool do
        nil ->
          check(names == ["untouched"], "#{label}: respond skips the tool")

        name ->
          check(Enum.sort(names) == Enum.sort([name, "untouched"]), "#{label}: executed tools")

          check(
            Enum.any?(executed, fn {tool_name, args, _extra} ->
              tool_name == name and args == edited
            end),
            "#{label}: effective arguments executed"
          )
      end

      check(
        Enum.any?(executed, fn {tool_name, args, _extra} ->
          tool_name == "untouched" and args == untouched_value
        end),
        "#{label}: untouched call executed unchanged"
      )

      check(proposal.tool_calls == original_calls, "#{label}: proposal is not mutated")
    end
  end

  defp test_exec02_model_middleware_ordering do
    parent = self()

    recorder = fn name ->
      fn next ->
        fn request ->
          send(parent, {:ec02_mw, name, :before})
          result = next.(request)
          send(parent, {:ec02_mw, name, :after})
          result
        end
      end
    end

    middleware = [recorder.("outer"), recorder.("inner")]

    expected = [
      {"outer", :before},
      {"inner", :before},
      {"inner", :after},
      {"outer", :after}
    ]

    non_stream = fn _request ->
      {:ok, Models.response(Models.message_assistant("hi"))}
    end

    options = %Options{
      model: non_stream,
      policy: allow_policy(),
      allowed_tools: [],
      model_middleware: middleware
    }

    {:ok, non_stream_result, _} = run(options)
    check(non_stream_result.output == "hi", "non-stream output")
    check(drain2(:ec02_mw) == expected, "non-stream middleware order")

    stream_model = %{
      stream: fn _request, on_delta ->
        on_delta.("delta")
        {:ok, Models.response(Models.message_assistant("hi"))}
      end
    }

    options = %Options{
      model: stream_model,
      policy: allow_policy(),
      allowed_tools: [],
      on_delta: fn _delta -> :ok end,
      model_middleware: middleware
    }

    {:ok, stream_result, _} = run(options)
    check(stream_result.output == "hi", "stream output")
    check(drain2(:ec02_mw) == expected, "stream middleware order matches non-stream")
  end

  defp test_exec03_batch_outcome_observation do
    parent = self()
    ref = :atomics.new(2, [])

    fail_tool =
      Agent.new_tool("fail", "", fn _arguments ->
        :atomics.add(ref, 1, 1)
        raise "tool failed"
      end)

    ok_tool =
      Agent.new_tool("ok", "", fn _arguments ->
        :atomics.add(ref, 2, 1)
        "ok-result"
      end)

    model = fn _request ->
      {:ok,
       Models.response(
         Models.message_assistant("", [
           Models.tool_call("one", "fail", %{}),
           Models.tool_call("two", "ok", %{})
         ])
       )}
    end

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [fail_tool, ok_tool],
      allowed_tools: ["fail", "ok"],
      max_parallel_tools: 2,
      on_tool_result: fn call, value, error ->
        send(parent, {:ec03_observed, call.name, value, error && error.code})
      end
    }

    {:error, error, _options} = run(options)

    check(error.code == "TOOL_INVOCATION_FAILED", "first tool error is primary")
    check(:atomics.get(ref, 1) == 1, "failing tool executed once")
    check(:atomics.get(ref, 2) == 1, "succeeding tool executed once")

    observations = drain3(:ec03_observed)

    check(
      Enum.map(observations, fn {name, _value, _error} -> name end) == ["fail", "ok"],
      "every started batch outcome observed"
    )

    check(
      Enum.any?(observations, fn {name, _value, code} ->
        name == "fail" and code == "TOOL_INVOCATION_FAILED"
      end),
      "failure outcome observed with classification"
    )

    check(
      Enum.any?(observations, fn {name, value, code} ->
        name == "ok" and value == "ok-result" and code == nil
      end),
      "success outcome observed after earlier failure"
    )
  end

  defp test_exec04_cancellation_terminal_ordering do
    ref = :atomics.new(1, [])
    parent = self()

    options = %Options{
      model: Agent.static_model("done"),
      policy: allow_policy(),
      allowed_tools: [],
      cancellation: fn -> :atomics.get(ref, 1) == 1 end,
      events: Sink.new(),
      on_stream: fn part -> send(parent, {:ec04_stream, part.kind, part.data}) end,
      middleware: [%{after_run: fn _result, _error -> :atomics.put(ref, 1, 1) end}]
    }

    {:error, error, options} = run(options)
    check(error.code == "AGENT_CANCELLED", "pre-commit cancellation is accepted")
    check(options.events.kinds == ["run.started", "run.failed"], "cancellation emits failure")
    check(terminal_count(options.events.kinds) == 1, "cancellation has one terminal event")

    streams = drain2(:ec04_stream)

    projections =
      Enum.filter(streams, fn {kind, data} ->
        kind == "values" and is_map(data) and Map.has_key?(data, "status")
      end)

    check(
      projections == [{"values", %{"status" => "cancelled", "reason" => "AGENT_CANCELLED"}}],
      "cancellation emits typed stream projection once"
    )

    throwing_options = %Options{
      model: Agent.static_model("done"),
      policy: allow_policy(),
      allowed_tools: [],
      cancellation: fn -> true end,
      events: Sink.new(),
      on_stream: fn part ->
        if is_map(part.data) and Map.has_key?(part.data, "status") do
          raise "stream failed"
        end
      end
    }

    {:error, throwing_error, throwing_options} = run(throwing_options)
    check(throwing_error.code == "AGENT_CANCELLED", "stream failure preserves cancellation")
    check(throwing_options.events.kinds == ["run.started", "run.failed"], "stream failure still emits terminal")
    check(terminal_count(throwing_options.events.kinds) == 1, "stream failure has one terminal event")

    ref = :atomics.new(1, [])

    sink =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          send(parent, {:ec04_body, request.body})

          if String.contains?(request.body, ~s("type":"run.completed")) do
            :atomics.put(ref, 1, 1)
          end

          {:ok, 200, ""}
        end
      )

    options = %Options{
      model: Agent.static_model("done"),
      policy: allow_policy(),
      allowed_tools: [],
      cancellation: fn -> :atomics.get(ref, 1) == 1 end,
      events: sink
    }

    {:ok, result, _options} = run(options)
    check(result.output == "done", "committed completion returns success")

    bodies = drain(:ec04_body)
    completed = Enum.count(bodies, &String.contains?(&1, ~s("type":"run.completed")))
    failed = Enum.count(bodies, &String.contains?(&1, ~s("type":"run.failed")))
    check(completed == 1, "completion delivered once")
    check(failed == 0, "committed completion is not overwritten")
  end

  defp test_exec05_primary_error_precedence do
    native = RuntimeError.exception("credential=do-not-export")

    options = %Options{
      model: fn _request -> raise native end,
      policy: allow_policy(),
      allowed_tools: [],
      events: Sink.new(),
      middleware: [%{after_run: fn _result, _error -> raise "cleanup credential" end}]
    }

    {:error, error, options} = run(options)
    check(error.code == "AGENT_MODEL_FAILED", "cleanup cannot replace primary code")
    check(error.cause == native, "cleanup cannot replace primary cause")
    check(options.events.kinds == ["run.started", "run.failed"], "single failure event")

    reporting =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          if String.contains?(request.body, ~s("type":"run.failed")) do
            raise "reporting credential"
          else
            {:ok, 200, ""}
          end
        end
      )

    options = %Options{
      model: fn _request -> raise native end,
      policy: allow_policy(),
      allowed_tools: [],
      events: reporting
    }

    {:error, error, _options} = run(options)
    check(error.code == "AGENT_MODEL_FAILED", "reporting failure cannot replace primary")
    check(error.cause == native, "reporting failure preserves primary cause")

    fail_tool = Agent.new_tool("fail", "", fn _arguments -> raise "tool failed" end)

    model = fn _request ->
      {:ok,
       Models.response(
         Models.message_assistant("", [Models.tool_call("one", "fail", %{})])
       )}
    end

    options = %Options{
      model: model,
      policy: allow_policy(),
      tools: [fail_tool],
      allowed_tools: ["fail"],
      on_tool_result: fn _call, _value, _error -> raise "observation failed" end
    }

    {:error, error, _options} = run(options)
    check(error.code == "TOOL_INVOCATION_FAILED", "tool error survives observation failure")
  end

  defp test_exec06_completion_delivery_no_opposite do
    parent = self()

    sink =
      Praxo.HarmovelaSink.new(
        base_url: "http://test.local",
        transport: fn request ->
          send(parent, {:ec06_body, request.body})

          if String.contains?(request.body, ~s("type":"run.completed")) do
            {:error, :boom}
          else
            {:ok, 200, ""}
          end
        end
      )

    options = %Options{
      model: Agent.static_model("done"),
      policy: allow_policy(),
      allowed_tools: [],
      events: sink
    }

    {:error, error, _options} = run(options)
    check(error.code == "SINK_DELIVERY_FAILED", "completion delivery failure is classified")
    check(error.operation == "sink.emit", "completion delivery failure operation")

    bodies = drain(:ec06_body)
    check(Enum.any?(bodies, &String.contains?(&1, ~s("type":"run.completed"))), "completion attempted")
    check(not Enum.any?(bodies, &String.contains?(&1, ~s("type":"run.failed"))), "no opposite failure")
  end

end
