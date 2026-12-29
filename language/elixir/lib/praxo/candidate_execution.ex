defmodule Praxo.Candidate.Execution do
  @moduledoc false

  alias Praxo.{Agent, AgentOptions, Middleware, Models, Runtime, Sink, Usage}
  alias Praxo.Candidate.{Boundary, Error, Tools}

  def run(%AgentOptions{} = options, session, prompt) do
    run_id =
      "run-#{System.system_time(:nanosecond)}-#{System.unique_integer([:positive, :monotonic])}"

    with_run_correlation(run_id, session.id, fn ->
      deadline = Praxo.Execution.resolve_deadline(options)

      cond do
        deadline != nil and (not is_number(deadline) or deadline <= 0) ->
          error = deadline_error()
          record_outcome(options, run_id, session.id, {:error, error, options})

        deadline == nil ->
          result = execute_run(options, run_id, session, prompt)
          record_outcome(options, run_id, session.id, result)

        true ->
          Praxo.Execution.with_deadline(deadline, fn ->
            result = execute_run(options, run_id, session, prompt)
            record_outcome(options, run_id, session.id, result)
          end)
      end
    end)
  end

  defp with_run_correlation(run_id, session_id, fun) do
    parent = Process.get(:praxo_execution_correlation)

    {root_run_id, parent_run_id} =
      case parent do
        %{run_id: parent_id, root_run_id: parent_root}
        when is_binary(parent_id) and parent_id != "" ->
          root =
            if is_binary(parent_root) and parent_root != "" do
              parent_root
            else
              parent_id
            end

          {root, parent_id}

        _ ->
          {run_id, ""}
      end

    correlation = %Praxo.ExecutionCorrelation{
      run_id: run_id,
      root_run_id: root_run_id,
      parent_run_id: parent_run_id,
      session_id: session_id
    }

    previous = Process.get(:praxo_execution_correlation)
    Process.put(:praxo_execution_correlation, correlation)

    try do
      fun.()
    after
      case previous do
        nil -> Process.delete(:praxo_execution_correlation)
        _ -> Process.put(:praxo_execution_correlation, previous)
      end
    end
  end

  defp execute_run(options, run_id, session, prompt) do
    messages = session.messages ++ [Models.message("user", prompt)]

    messages =
      if options.system_prompt == "" do
        messages
      else
        [Models.message("system", options.system_prompt) | messages]
      end

    max_steps = if options.max_steps > 0, do: options.max_steps, else: 8
    limit = if options.call_limit == nil, do: nil, else: %{options.call_limit | models: 0, tools: 0}

    case check_deadline() do
      {:error, %Error{} = error} ->
        {:error, error, options}

      :ok ->
        case before_run(options, run_id, prompt) do
          {:error, %Error{} = error, options} ->
            cleanup_errors = after_run_errors(options, nil, error)
            error = attach_secondaries(error, cleanup_errors)
            {:error, error, options}

          {:ok, options} ->
            case emit_event(options, "run.started", run_id, :null) do
              {:error, %Error{} = error} ->
                fail(options, run_id, error)

              {:ok, options} ->
                case emit_stream(options, run_id, "values", 0, prompt) do
                  :ok ->
                    case compact(options, messages) do
                      {:ok, messages} ->
                        case loop(options, messages, run_id, 1, max_steps, %Usage{}, limit) do
                          {:ok, result, options} ->
                            finish_run(options, result, run_id)

                          other ->
                            other
                        end

                      {:error, %Error{} = error} ->
                        fail(options, run_id, error)
                    end

                  {:error, %Error{} = error} ->
                    fail(options, run_id, error)
                end
            end
        end
    end
  end

  defp finish_run(options, result, run_id) do
    case after_run_errors(options, result, nil) do
      [] ->
        case check_cancelled(options) do
          {:error, %Error{} = error} ->
            {options, error} = report_failure(options, run_id, error)
            {:error, error, options}

          :ok ->
            case emit_event(options, "run.completed", run_id, :null) do
              {:ok, options} -> {:ok, result, options}
              {:error, %Error{} = error} -> {:error, error, options}
            end
        end

      [first | rest] ->
        first = attach_secondaries(first, rest)
        {options, error} = report_failure(options, run_id, first)
        {:error, error, options}
    end
  end

  defp before_run(options, run_id, prompt) do
    Enum.reduce_while(
      options.middleware,
      {:ok, %{options | entered: []}},
      fn middleware, {:ok, acc} ->
        acc = %{acc | entered: acc.entered ++ [middleware]}

        try do
          if is_function(middleware[:before_run], 1) do
            middleware.before_run.(%{run_id: run_id, prompt: prompt})
          end

          {:cont, {:ok, acc}}
        rescue
          error in Error -> {:halt, {:error, error, acc}}
          error -> {:halt, {:error, Boundary.classify(error, "middleware.invoke"), acc}}
        end
      end
    )
  end

  defp after_run_errors(options, result, error) do
    Enum.reduce(options.entered, [], fn middleware, errors ->
      if is_function(middleware[:after_run], 2) do
        try do
          middleware.after_run.(result, error)
          errors
        rescue
          caught in Error ->
            errors ++ [caught]

          caught ->
            errors ++ [Boundary.classify(caught, "middleware.invoke")]
        end
      else
        errors
      end
    end)
  end

  defp attach_secondaries(error, secondaries) do
    Enum.reduce(secondaries, error, fn secondary, acc ->
      Praxo.Execution.attach_secondary(acc, secondary)
    end)
  end

  defp compact(%AgentOptions{context: nil}, messages), do: {:ok, messages}

  defp compact(%AgentOptions{context: budget}, messages) do
    try do
      case Boundary.call("context.prepare", fn -> Runtime.compact_context(budget, messages) end) do
        {compacted, true} ->
          {:ok, compacted}

        {_compacted, false} ->
          {:error, Boundary.error_for_code("AGENT_CONTEXT_BUDGET", "context.prepare")}
      end
    rescue
      error in Error -> {:error, error}
    end
  end

  defp loop(options, messages, run_id, step, max_steps, total, limit) do
    case check_cancelled(options) do
      {:error, %Error{} = error} ->
        fail(options, run_id, error)

      :ok ->
        case authorize(options, Models.action("model.generate", options.session_id)) do
          :ok ->
            if step > max_steps do
              fail(options, run_id, "AGENT_MAX_STEPS")
            else
              specs = tool_specs(options.tools)

              specs =
                if options.tool_selection == nil do
                  specs
                else
                  Middleware.select_tools(options.tool_selection, specs)
                end

              request_messages =
                if options.pii, do: Enum.map(messages, &redact_message/1), else: messages

              request = Models.request(request_messages, specs)

              case check_model_limit(limit) do
                {:error, code, _limit} ->
                  fail(options, run_id, Boundary.error_for_code(code, "model.generate"))

                {:ok, limit} ->
                  run_model(options, messages, request, run_id, step, max_steps, total, limit)
              end
            end

          {:error, %Error{} = error} ->
            fail(options, run_id, error)
        end
    end
  end

  defp run_model(options, messages, request, run_id, step, max_steps, total, limit) do
    case generate(options, request) do
      {:error, %Error{} = error, model} ->
        options = %{options | model: model}

        case check_deadline() do
          {:error, %Error{} = deadline} ->
            fail(options, run_id, attach_secondaries(deadline, [error]))

          :ok ->
            fail(options, run_id, error)
        end

      {:ok, response, model} ->
        options = %{options | model: model}

        case check_cancelled(options) do
          {:error, %Error{} = error} ->
            fail(options, run_id, error)

          :ok ->
            total = Models.add_usage(total, response.usage)

            if options.max_tokens > 0 and
                 total.input_tokens + total.output_tokens > options.max_tokens do
              fail(options, run_id, "AGENT_MAX_TOKENS")
            else
              if response.message.tool_calls == [] do
                finish_response(options, response, run_id, step, total)
              else
                case Tools.invoke_tools(options, response.message.tool_calls, run_id, limit) do
                  {:ok, options, effective_calls, tool_messages, limit} ->
                    rewritten = %{response.message | tool_calls: effective_calls}
                    next_messages = messages ++ [rewritten] ++ tool_messages
                    loop(options, next_messages, run_id, step + 1, max_steps, total, limit)

                  {:error, %Error{} = error, options} ->
                    fail(options, run_id, error)
                end
              end
            end
        end
    end
  end

  defp generate(options, request) do
    base = fn req -> dispatch_model(options, req) end
    handler = build_model_chain(options.model_middleware, base)

    try do
      case handler.(request) do
        {:ok, response, model} -> {:ok, response, model}
        {:error, %Error{} = error, model} -> {:error, error, model}
        {:ok, response} -> {:ok, response, options.model}
        {:error, %Error{} = error} -> {:error, error, options.model}
        {:error, other} -> {:error, code_error(other, "middleware.invoke"), options.model}
        other -> {:error, Boundary.classify(other, "middleware.invoke"), options.model}
      end
    rescue
      error in Error -> {:error, error, options.model}
      error -> {:error, Boundary.classify(error, "middleware.invoke"), options.model}
    end
  end

  defp build_model_chain(middleware, base) when is_list(middleware) do
    Enum.reduce(Enum.reverse(middleware), base, fn factory, next ->
      handler = factory.(next)
      fn request -> handler.(request) end
    end)
  end

  defp dispatch_model(options, request) do
    cond do
      options.on_delta == nil ->
        invoke_model(
          "model.generate",
          fn -> Agent.generate(options.model, request) end,
          options.model
        )

      supports_stream?(options.model) ->
        invoke_model(
          "model.stream",
          fn -> Agent.generate_stream(options.model, request, options.on_delta) end,
          options.model
        )

      true ->
        {:error, Boundary.error_for_code("MODEL_OPERATION_UNSUPPORTED", "model.stream"),
         options.model}
    end
  end

  defp invoke_model(operation, fun, model) do
    try do
      case Boundary.call(operation, fun) do
        {:ok, response, updated} ->
          case validate_response(response, operation) do
            :ok -> {:ok, response, updated}
            {:error, %Error{} = error} -> {:error, error, updated}
          end

        {:error, code, updated} ->
          {:error, code_error(code, operation), updated}

        other ->
          {:error, Boundary.classify(other, operation), model}
      end
    rescue
      error in Error -> {:error, error, model}
    end
  end

  defp validate_response(%Praxo.Response{message: %Praxo.Message{}}, _operation), do: :ok

  defp validate_response(_, operation) do
    {:error, Boundary.error_for_code("MODEL_RESPONSE", operation)}
  end

  defp supports_stream?(%{stream: fun}) when is_function(fun, 2), do: true
  defp supports_stream?(_), do: false

  defp code_error(%Error{} = error, _operation), do: error
  defp code_error(%Praxo.Error{} = error, operation), do: Boundary.classify(error, operation)
  defp code_error(code, operation) when is_binary(code), do: Boundary.error_for_code(code, operation)
  defp code_error(other, operation), do: Boundary.classify(other, operation)

  defp finish_response(options, response, run_id, step, total) do
    output = response.message.content

    case structured(options, output) do
      {:ok, output} ->
        case emit_stream(options, run_id, "messages", step, output) do
          :ok -> {:ok, Models.run_result(run_id, output, step, total), options}
          {:error, %Error{} = error} -> fail(options, run_id, error)
        end

      {:error, %Error{} = error} ->
        fail(options, run_id, error)
    end
  end

  defp structured(%AgentOptions{structured_output: nil}, output), do: {:ok, output}

  defp structured(%AgentOptions{structured_output: config}, output) do
    try do
      case Boundary.call("middleware.invoke", fn -> Middleware.apply_structured(config, output) end) do
        {:ok, output} ->
          {:ok, output}

        {:error, code} when is_binary(code) ->
          {:error, Boundary.error_for_code(code, "middleware.invoke")}

        {:error, %Error{} = error} ->
          {:error, error}

        {:error, error} ->
          {:error, Boundary.classify(error, "middleware.invoke")}

        other ->
          {:error, Boundary.classify(other, "middleware.invoke")}
      end
    rescue
      error in Error -> {:error, error}
    end
  end

  def authorize(%AgentOptions{policy: nil}, _action), do: :ok

  def authorize(options, action) do
    try do
      decision = Boundary.call("policy.authorize", fn -> options.policy.(action) end)

      case policy_decision(decision) do
        :allow ->
          :ok

        :deny ->
          {:error, Boundary.error_for_code("AGENT_POLICY_DENIED", "policy.authorize")}

        :invalid ->
          {:error, Boundary.error_for_code("AGENT_POLICY_FAILED", "policy.authorize")}
      end
    rescue
      error in Error -> {:error, error}
    end
  end

  defp policy_decision(%Praxo.Decision{allowed: allowed, reason: reason})
       when is_boolean(allowed) and is_binary(reason) do
    if allowed, do: :allow, else: :deny
  end

  defp policy_decision(%Praxo.Decision{}), do: :invalid

  defp policy_decision(decision) when is_map(decision) and not is_struct(decision) do
    case Map.fetch(decision, :allowed) do
      {:ok, allowed} when is_boolean(allowed) ->
        case Map.fetch(decision, :reason) do
          :error -> if allowed, do: :allow, else: :deny
          {:ok, reason} when is_binary(reason) -> if allowed, do: :allow, else: :deny
          _ -> :invalid
        end

      _ ->
        :invalid
    end
  end

  defp policy_decision(_), do: :invalid

  def check_tool_limit(nil), do: {:ok, nil}
  def check_tool_limit(limit), do: Middleware.tool_call(limit)

  def check_deadline do
    if Praxo.Execution.deadline_expired?() do
      {:error, deadline_error()}
    else
      :ok
    end
  end

  def deadline_error do
    Boundary.error_for_code("AGENT_DEADLINE_EXCEEDED", "run.execute")
  end

  def check_cancelled(%AgentOptions{cancellation: nil}) do
    check_deadline()
  end

  def check_cancelled(options) do
    case check_deadline() do
      {:error, %Error{} = error} ->
        {:error, error}

      :ok ->
        try do
          cancelled =
            cond do
              is_function(options.cancellation, 0) -> options.cancellation.()
              is_function(options.cancellation, 1) -> options.cancellation.(options)
              true -> options.cancellation
            end

          if cancelled do
            {:error, Boundary.error_for_code("AGENT_CANCELLED", "run.execute")}
          else
            :ok
          end
        rescue
          error in Error -> {:error, error}
          error -> {:error, Boundary.classify(error, "run.execute")}
        end
    end
  end

  def emit_event(%AgentOptions{events: nil} = options, _kind, _run_id, _data), do: {:ok, options}

  def emit_event(options, kind, run_id, data) do
    try do
      Boundary.call("sink.emit", fn ->
        event = Models.event(kind, options.session_id, run_id, data)
        sink = Sink.emit(options.events, event)
        {:ok, %{options | events: sink}}
      end)
    rescue
      error in Error -> {:error, error}
    end
  end

  def fail(options, run_id, code) when is_binary(code) do
    fail(options, run_id, Boundary.error_for_code(code, "run.execute"))
  end

  def fail(options, run_id, %Error{} = error) do
    cleanup_errors = after_run_errors(options, nil, error)
    error = attach_secondaries(error, cleanup_errors)
    {options, error} = report_failure(options, run_id, error)
    {:error, error, options}
  end

  def fail(options, run_id, other) do
    fail(options, run_id, Boundary.classify(other, "run.execute"))
  end

  defp report_failure(options, run_id, %Error{} = error) do
    {options, stream_errors} =
      if error.code == "AGENT_CANCELLED" do
        case emit_stream(options, run_id, "values", 0, %{"status" => "cancelled", "reason" => "AGENT_CANCELLED"}) do
          :ok -> {options, []}
          {:error, %Error{} = stream_error} -> {options, [stream_error]}
        end
      else
        {options, []}
      end

    {options, event_errors} =
      case emit_event(options, "run.failed", run_id, Error.projection(error)) do
        {:ok, options} -> {options, []}
        {:error, %Error{} = event_error} -> {options, [event_error]}
      end

    error = attach_secondaries(error, stream_errors ++ event_errors)
    {options, error}
  end

  defp record_outcome(options, run_id, session_id, {:ok, _result, _opts} = result) do
    record = outcome_record(run_id, session_id, "succeeded", "OK")

    case Praxo.Execution.record_outcome_safe(options.outcome_ledger, record) do
      :ok ->
        result

      {:error, ledger_error} ->
        error = Boundary.classify(ledger_error, "run.execute")
        {:ok, _result, opts} = result
        {:error, error, opts}
    end
  end

  defp record_outcome(options, run_id, session_id, {:error, %Error{} = error, opts} = result) do
    {state, reason} =
      if error.code == "AGENT_CANCELLED" do
        {"cancelled", "AGENT_CANCELLED"}
      else
        {"failed", error.code}
      end

    record = outcome_record(run_id, session_id, state, reason)

    case Praxo.Execution.record_outcome_safe(options.outcome_ledger, record) do
      :ok ->
        result

      {:error, ledger_error} ->
        {:error, Praxo.Execution.attach_secondary(error, ledger_error), opts}
    end
  end

  defp record_outcome(options, run_id, session_id, {:error, error, opts}) do
    classified = Boundary.classify(error, "run.execute")
    record_outcome(options, run_id, session_id, {:error, classified, opts})
  end

  defp outcome_record(run_id, session_id, state, reason) do
    %Praxo.OutcomeRecord{
      run_id: run_id,
      session_id: session_id,
      state: state,
      reason: reason,
      effect_certainty: "unknown",
      retry_authorized: false
    }
  end

  defp check_model_limit(nil), do: {:ok, nil}
  defp check_model_limit(limit), do: Middleware.model_call(limit)

  defp redact_message(message) do
    blocks =
      Enum.map(message.content_blocks, fn block ->
        %{
          block
          | text:
              if(is_binary(block.text),
                do: Middleware.pii_redact(block.text),
                else: block.text
              )
        }
      end)

    tool_calls =
      Enum.map(message.tool_calls, fn call ->
        %{call | arguments: Middleware.redact_value(call.arguments)}
      end)

    %{
      message
      | content: Middleware.pii_redact(message.content),
        content_blocks: blocks,
        tool_calls: tool_calls
    }
  end

  defp tool_specs(tools) do
    Enum.map(tools, &Praxo.SpecProvider.spec/1)
  end

  defp emit_stream(%AgentOptions{on_stream: nil}, _run_id, _kind, _step, _data), do: :ok

  defp emit_stream(options, run_id, kind, step, data) do
    part = Models.stream_part(run_id, options.session_id, kind, step, data)

    try do
      Boundary.call("stream.deliver", fn -> options.on_stream.(part) end)
      :ok
    rescue
      error in Error -> {:error, error}
    end
  end
end
