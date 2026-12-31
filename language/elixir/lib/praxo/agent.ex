defmodule Praxo.Tool do
  defstruct name: "", description: "", parameters: %{}, risk: nil, calls: 0, invoke: nil
end

defmodule Praxo.Model do
  defstruct mode: :scripted, script: [], index: 0, content: "", primary: nil, fallback: nil
end

defmodule Praxo.Interrupt do
  defstruct run_id: "", session_id: "", call: nil
end

defmodule Praxo.InterruptDecision do
  defstruct action: "approve", arguments: nil, response: "", reason: ""
end

defmodule Praxo.AgentOptions do
  @moduledoc """
  Agent execution options.

  `deadline_ms` (or `deadline`) bounds a run in milliseconds; a non-positive
  value fails with `AGENT_DEADLINE_EXCEEDED`. `outcome_ledger` optionally
  records one bounded terminal `Praxo.OutcomeRecord` per run.
  """

  defstruct model: nil,
            tools: [],
            tool_selection: nil,
            pii: false,
            structured_output: nil,
            call_limit: nil,
            events: nil,
            system_prompt: "",
            context: nil,
            max_steps: 8,
            max_tokens: 0,
            session_id: "s1",
            policy: nil,
            middleware: [],
            allowed_tools: [],
            cancellation: nil,
            on_delta: nil,
            on_stream: nil,
            max_parallel_tools: 1,
            interrupt_on: [],
            on_interrupt_decision: nil,
            on_interrupt: nil,
            require_policy: false,
            require_tool_scope: false,
            entered: [],
            model_middleware: [],
            on_tool_result: nil,
            deadline_ms: nil,
            deadline: nil,
            outcome_ledger: nil,
            lifecycle: nil
end

defmodule Praxo.Agent do
  alias Praxo.{AgentOptions, Json, Lifecycle, Middleware, Model, Models, Runtime, Sink, SpecProvider, Tool, Usage}

  def new_tool(name, description, invoke \\ nil, parameters \\ nil, risk \\ nil) do
    invoke = invoke || fn arguments -> arguments end

    %Tool{
      name: name,
      description: description,
      parameters: parameters || %{},
      risk: risk,
      invoke: invoke
    }
  end

  def call(%Tool{} = tool, arguments) do
    {%{tool | calls: tool.calls + 1}, tool.invoke.(arguments)}
  end

  def scripted_model(steps), do: %Model{mode: :scripted, script: steps}
  def static_model(content), do: %Model{mode: :static, content: content}
  def failing_model, do: %Model{mode: :failing}
  def fallback_model(primary, fallback), do: %Model{mode: :fallback, primary: primary, fallback: fallback}

  def generate(model, request) when is_function(model, 1) do
    case model.(request) do
      {:ok, response} -> {:ok, response, model}
      {:error, code} -> {:error, code, model}
    end
  end

  def generate(%Model{mode: :fallback, primary: primary, fallback: fallback} = model, request) do
    case generate(primary, request) do
      {:ok, response, primary} ->
        {:ok, response, %{model | primary: primary}}

      {:error, code, primary} ->
        model = %{model | primary: primary}
        if fallback == nil do
          {:error, code, model}
        else
          case generate(fallback, request) do
            {:ok, response, fallback} -> {:ok, response, %{model | fallback: fallback}}
            {:error, fallback_code, fallback} -> {:error, fallback_code, %{model | fallback: fallback}}
          end
        end
    end
  end

  def generate(%Model{mode: :static, content: content} = model, _request) do
    {:ok, Models.response(Models.message_assistant(content)), model}
  end

  def generate(%Model{mode: :failing} = model, _request) do
    {:error, "MODEL_ERROR", model}
  end

  def generate(%Model{mode: :scripted} = model, _request) do
    if model.index >= length(model.script) do
      {:error, "MODEL_ERROR", model}
    else
      response = Enum.at(model.script, model.index)
      {:ok, response, %{model | index: model.index + 1}}
    end
  end

  def generate(%{generate: fun} = model, request) when is_function(fun, 1) do
    case fun.(request) do
      {:ok, response} -> {:ok, response, model}
      {:error, code} -> {:error, code, model}
    end
  end

  def generate_stream(%{stream: fun} = model, request, on_delta)
      when is_function(fun, 2) do
    case fun.(request, on_delta) do
      {:ok, response} -> {:ok, response, model}
      {:error, code} -> {:error, code, model}
    end
  end

  def generate_stream(model, request, on_delta) when is_function(on_delta, 1) do
    case generate(model, request) do
      {:ok, response, model} ->
        content = response.message.content

        if is_binary(content) and content != "" do
          case on_delta.(content) do
            {:error, code} -> {:error, code, model}
            _ -> {:ok, response, model}
          end
        else
          {:ok, response, model}
        end

      other ->
        other
    end
  end

  def new_agent_options(model) do
    %AgentOptions{model: model, max_steps: 8, session_id: "s1"}
  end

  def run_agent(%AgentOptions{} = options, session, prompt) do
    cond do
      options.require_policy and options.policy == nil ->
        {:error, "AGENT_INVALID_OPTIONS", options}

      options.require_tool_scope and options.allowed_tools == [] ->
        {:error, "AGENT_INVALID_OPTIONS", options}

      true ->
        run_agent_validated(options, session, prompt)
    end
  end

  defp run_agent_validated(%AgentOptions{} = options, session, prompt) do
    run_id = "run-#{System.system_time(:nanosecond)}-#{System.unique_integer([:positive, :monotonic])}"

    with_run_correlation(run_id, session.id, fn ->
      deadline = Praxo.Execution.resolve_deadline(options)

      cond do
        deadline != nil and (not is_number(deadline) or deadline <= 0) ->
          result = {:error, "AGENT_DEADLINE_EXCEEDED", options}
          record_legacy_outcome(options, run_id, session.id, result)

        deadline == nil ->
          result = run_agent_execution(options, session, prompt, run_id)
          record_legacy_outcome(options, run_id, session.id, result)

        true ->
          Praxo.Execution.with_deadline(deadline, fn ->
            result = run_agent_execution(options, session, prompt, run_id)
            record_legacy_outcome(options, run_id, session.id, result)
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

    with_correlation_value(correlation, fun)
  end

  defp with_correlation_value(correlation, fun) do
    previous = Process.get(:praxo_execution_correlation)
    Process.put(:praxo_execution_correlation, correlation)

    try do
      fun.()
    after
      restore_correlation(previous)
    end
  end

  defp restore_correlation(nil), do: Process.delete(:praxo_execution_correlation)
  defp restore_correlation(previous), do: Process.put(:praxo_execution_correlation, previous)

  defp run_agent_execution(%AgentOptions{} = options, session, prompt, run_id) do
    messages = session.messages ++ [Models.message("user", prompt)]

    messages =
      if options.system_prompt == "" do
        messages
      else
        [Models.message("system", options.system_prompt) | messages]
      end

    max_steps = if options.max_steps > 0, do: options.max_steps, else: 8
    limit = if options.call_limit == nil, do: nil, else: %{options.call_limit | models: 0, tools: 0}

    case before_run(options, run_id, prompt) do
      {:error, error, options} ->
        _ = after_run(options, nil, Exception.message(error))
        {:error, Exception.message(error), options}

      {:ok, options} ->
        lifecycle_run_start(options)

        try do
          result =
            case safe_emit(options, "run.started") do
              {:error, error} ->
                fail(options, run_id, Exception.message(error))

              {:ok, options} ->
                case emit_stream(options, run_id, "values", 0, prompt) do
                  :ok ->
                    case compact(options, messages) do
                      {:ok, messages} ->
                        case loop(options, messages, run_id, 1, max_steps, %Usage{}, limit) do
                          {:ok, result, options} ->
                            case after_run(options, result, nil) do
                              nil ->
                                options = emit(options, "run.completed", run_id, :null)
                                {:ok, result, options}

                              error ->
                                options = emit(options, "run.failed", run_id, %{"error" => Exception.message(error)})
                                {:error, Exception.message(error), options}
                            end

                          other ->
                            other
                        end

                      {:error, code} ->
                        fail(options, run_id, code)
                    end

                  {:error, code} ->
                    fail(options, run_id, code)
                end
            end

          lifecycle_run_end(options, result)
          result
        catch
          kind, reason ->
            lifecycle_run_end(options, {:error, reason, options})
            :erlang.raise(kind, reason, __STACKTRACE__)
        end
    end
  end

  defp before_run(options, run_id, prompt) do
    Enum.reduce_while(options.middleware, {:ok, %{options | entered: []}}, fn middleware, {:ok, acc} ->
      acc = %{acc | entered: acc.entered ++ [middleware]}
      try do
        if middleware[:before_run], do: middleware.before_run.(%{run_id: run_id, prompt: prompt})
        {:cont, {:ok, acc}}
      rescue
        error -> {:halt, {:error, error, acc}}
      end
    end)
  end

  defp after_run(options, result, error) do
    Enum.reduce(options.entered, nil, fn middleware, first ->
      if middleware[:after_run] do
        try do
          middleware.after_run.(result, error)
          first
        rescue
          caught -> first || caught
        end
      else
        first
      end
    end)
  end

  defp compact(%AgentOptions{context: nil}, messages), do: {:ok, messages}

  defp compact(%AgentOptions{context: budget}, messages) do
    case Runtime.compact_context(budget, messages) do
      {compacted, true} -> {:ok, compacted}
      {_compacted, false} -> {:error, "AGENT_CONTEXT_BUDGET"}
    end
  end

  defp loop(options, messages, run_id, step, max_steps, total, limit) do
    case check_cancelled(options) do
      {:error, code} ->
        fail(options, run_id, code)

      :ok ->
        action_id = "#{run_id}:model:#{step}"
        lifecycle_observe(options, "modelAction", "start", %{action_id: action_id})

        case authorize(options, Models.action("model.generate", options.session_id), action_id) do
          :ok ->
            if step > max_steps do
              lifecycle_observe_result(options, "modelAction", action_id, {:error, "AGENT_MAX_STEPS", options}, "model.generate")
              fail(options, run_id, "AGENT_MAX_STEPS")
            else
              specs = tool_specs(options.tools)
              specs = if options.tool_selection == nil, do: specs, else: Middleware.select_tools(options.tool_selection, specs)
              request_messages = if options.pii, do: Enum.map(messages, &redact_message/1), else: messages
              request = Models.request(request_messages, specs)

              case check_model_limit(limit) do
                {:error, code, _limit} ->
                  lifecycle_observe_result(options, "modelAction", action_id, {:error, code, options}, "model.generate")
                  fail(options, run_id, code)

                {:ok, limit} ->
                  run_model(options, messages, request, run_id, step, max_steps, total, limit, action_id)
              end
            end

          {:error, code} ->
            lifecycle_observe_result(options, "modelAction", action_id, {:error, code, options}, "model.generate")
            fail(options, run_id, code)
        end
    end
  end

  defp run_model(options, messages, request, run_id, step, max_steps, total, limit, action_id) do
    attempt_id = Lifecycle.next_attempt_id(action_id, "model")
    lifecycle_observe(options, "modelAttempt", "start", %{action_id: action_id, attempt_id: attempt_id})

    result =
      try do
        if options.on_delta do
          generate_stream(options.model, request, options.on_delta)
        else
          generate(options.model, request)
        end
      rescue
        error ->
          lifecycle_observe_result(options, "modelAttempt", action_id, {:error, error, options}, "model.generate", attempt_id)
          lifecycle_observe_result(options, "modelAction", action_id, {:error, error, options}, "model.generate")
          reraise error, __STACKTRACE__
      catch
        kind, reason ->
          lifecycle_observe_result(options, "modelAttempt", action_id, {:error, reason, options}, "model.generate", attempt_id)
          lifecycle_observe_result(options, "modelAction", action_id, {:error, reason, options}, "model.generate")
          :erlang.raise(kind, reason, __STACKTRACE__)
      end

    lifecycle_observe_result(options, "modelAttempt", action_id, result, "model.generate", attempt_id)
    lifecycle_observe_result(options, "modelAction", action_id, result, "model.generate")

    case result do
      {:error, code, model} ->
        if Praxo.Execution.deadline_expired?() do
          fail(%{options | model: model}, run_id, "AGENT_DEADLINE_EXCEEDED")
        else
          fail(%{options | model: model}, run_id, code)
        end

      {:ok, response, model} ->
        options = %{options | model: model}

        case check_cancelled(options) do
          {:error, code} ->
            fail(options, run_id, code)

          :ok ->
            total = Models.add_usage(total, response.usage)

            if options.max_tokens > 0 and total.input_tokens + total.output_tokens > options.max_tokens do
              fail(options, run_id, "AGENT_MAX_TOKENS")
            else
              messages = messages ++ [response.message]

              if response.message.tool_calls == [] do
                output = response.message.content
                validated = if options.structured_output == nil, do: {:ok, output}, else: Middleware.apply_structured(options.structured_output, output)

                case validated do
                  {:ok, output} ->
                    case emit_stream(options, run_id, "messages", step, output) do
                      :ok -> {:ok, Models.run_result(run_id, output, step, total), options}
                      {:error, code} -> fail(options, run_id, code)
                    end

                  {:error, code} when is_binary(code) ->
                    fail(options, run_id, code)

                  {:error, error} ->
                    _ = after_run(options, nil, error)
                    options = emit(options, "run.failed", run_id, %{"error" => "AGENT_STRUCTURED_OUTPUT"})
                    {:error, error, options}
                end
              else
                case invoke_tools(options, response.message.tool_calls, messages, run_id, limit) do
                  {:ok, options, messages, limit} ->
                    loop(options, messages, run_id, step + 1, max_steps, total, limit)

                  {:error, code, options} ->
                    {:error, code, options}
                end
              end
            end
        end
    end
  end

  defp invoke_tools(options, calls, messages, run_id, limit) do
    parallel = if options.max_parallel_tools > 0, do: options.max_parallel_tools, else: 1
    process_tool_batches(options, calls, messages, run_id, limit, parallel)
  end

  defp process_tool_batches(options, [], messages, _run_id, limit, _parallel) do
    {:ok, options, messages, limit}
  end

  defp process_tool_batches(options, calls, messages, run_id, limit, parallel) do
    case check_cancelled(options) do
      {:error, code} ->
        tool_fail(options, run_id, code)

      :ok ->
        {batch, rest} = Enum.split(calls, parallel)

        case prepare_batch(options, batch, run_id, limit) do
          {:ok, prepared, options, limit} ->
            case execute_batch(options, prepared, messages, run_id, parallel) do
              {:ok, options, messages} ->
                case check_cancelled(options) do
                  {:error, code} -> tool_fail(options, run_id, code)
                  :ok -> process_tool_batches(options, rest, messages, run_id, limit, parallel)
                end

              {:error, code, options} ->
                tool_fail(options, run_id, code)

              error ->
                error
            end

          error ->
            error
        end
    end
  end

  defp prepare_batch(options, calls, run_id, limit) do
    Enum.reduce_while(calls, {:ok, [], options, limit}, fn call, {:ok, prepared, options, limit} ->
      case prepare_tool(options, call, run_id, limit) do
        {:ok, options, item, limit} ->
          {:cont, {:ok, prepared ++ [item], options, limit}}

        {:error, code, options} ->
          {:halt, {:error, code, options}}
      end
    end)
  end

  defp prepare_tool(options, call, run_id, limit) do
    original_name = call.name
    original_arguments = call.arguments
    tool_action_id = Lifecycle.tool_action_id(run_id, call)

    cond do
      not allowed?(options, original_name) ->
        tool_fail(options, run_id, "AGENT_TOOL_NOT_ALLOWED")

      true ->
        case authorize(options, Models.action("tool.invoke", options.session_id, original_name, original_arguments), tool_action_id) do
          {:error, code} ->
            tool_fail(options, run_id, code)

          :ok ->
            active =
              Enum.reduce(options.middleware, call, fn middleware, current ->
                if middleware[:before_tool], do: middleware.before_tool.(current), else: current
              end)

            case apply_interrupt(options, active, run_id) do
              {:error, options, code} ->
                tool_fail(options, run_id, code)

              {:skip, options, call, value} ->
                {:ok, options, {nil, interrupt_tool(value), call}, limit}

              {:continue, options, active} ->
                cond do
                  not allowed?(options, active.name) ->
                    tool_fail(options, run_id, "AGENT_TOOL_NOT_ALLOWED")

                  active.name != original_name or active.arguments != original_arguments ->
                    case authorize(options, Models.action("tool.invoke", options.session_id, active.name, active.arguments), tool_action_id) do
                      {:error, code} ->
                        tool_fail(options, run_id, code)

                      :ok ->
                        prepare_selected_tool(options, active, run_id, limit)
                    end

                  true ->
                    prepare_selected_tool(options, active, run_id, limit)
                end
            end
        end
    end
  end

  defp interrupt_tool(value) do
    %Tool{
      name: "interrupt.response",
      description: "interrupt response",
      invoke: fn _arguments -> value end
    }
  end

  defp apply_interrupt(options, call, run_id) do
    if call.name not in options.interrupt_on do
      {:continue, options, call}
    else
      if options.on_interrupt_decision == nil and options.on_interrupt == nil do
        {:error, options, "AGENT_INTERRUPT_UNHANDLED"}
      else
        options = emit(options, "tool.interrupt", run_id,
                       %{"name" => call.name, "arguments" => call.arguments})
        interrupt = %Praxo.Interrupt{
          run_id: run_id,
          session_id: options.session_id,
          call: call
        }
        cond do
          options.on_interrupt_decision != nil ->
            decision = options.on_interrupt_decision.(interrupt)
            case decision.action do
              "approve" ->
                {:continue, options, call}

              "edit" ->
                if decision.arguments == nil do
                  {:error, options, "AGENT_INTERRUPT_DECISION_INVALID"}
                else
                  {:continue, options, %{call | arguments: decision.arguments}}
                end

              "reject" ->
                {:error, options, "AGENT_APPROVAL_DENIED"}

              "respond" ->
                {:skip, options, call, decision.response}

              _ ->
                {:error, options, "AGENT_INTERRUPT_DECISION_INVALID"}
            end

          true ->
            if options.on_interrupt.(interrupt) do
              {:continue, options, call}
            else
              {:error, options, "AGENT_APPROVAL_DENIED"}
            end
        end
      end
    end
  end

  defp prepare_selected_tool(options, call, run_id, limit) do
    index = Enum.find_index(options.tools, fn tool -> tool.name == call.name end)
    selection = if options.tool_selection == nil, do: :ok, else: Middleware.check_tool_selected(options.tool_selection, call.name)

    cond do
      selection != :ok ->
        {:error, code} = selection
        tool_fail(options, run_id, code)

      index == nil ->
        tool_fail(options, run_id, "TOOL_NOT_FOUND")

      true ->
        case check_tool_limit(limit) do
          {:error, code, _limit} ->
            tool_fail(options, run_id, code)

          {:ok, limit} ->
            tool = Enum.at(options.tools, index)
            options = emit(options, "tool.call", run_id, %{"name" => call.name, "arguments" => call.arguments})
            {:ok, options, {index, tool, call}, limit}
        end
    end
  end

  defp execute_batch(options, prepared, messages, run_id, 1) do
    Enum.reduce(prepared, {:ok, options, messages}, fn {index, tool, tool_call}, {:ok, options, messages} ->
      {updated, value} = invoke_tool_with_lifecycle(options, index, tool, tool_call, run_id)
      options =
        if index == nil do
          options
        else
          %{options | tools: List.replace_at(options.tools, index, updated)}
        end
      value = if options.pii, do: Middleware.redact_value(value), else: value
      messages = messages ++ [Models.message_tool(Json.encode(value), tool_call.id)]
      {:ok, options, messages}
    end)
  end

  defp execute_batch(options, prepared, messages, run_id, _parallel) do
    context = Praxo.Execution.deadline_context()
    correlation = Process.get(:praxo_execution_correlation)

    tasks =
      Enum.map(prepared, fn {index, tool, tool_call} ->
        {index, tool_call,
         Task.async(fn ->
           Praxo.Execution.with_deadline_context(context, fn ->
             with_correlation_value(correlation, fn ->
               invoke_tool_with_lifecycle(options, index, tool, tool_call, run_id)
             end)
           end)
         end)}
      end)

    case await_tool_tasks(tasks, []) do
      {:ok, results} ->
        Enum.reduce(results, {:ok, options, messages}, fn {index, tool_call, {updated, value}},
                                                         {:ok, options, messages} ->
          options =
            if index == nil do
              options
            else
              %{options | tools: List.replace_at(options.tools, index, updated)}
            end

          value = if options.pii, do: Middleware.redact_value(value), else: value
          messages = messages ++ [Models.message_tool(Json.encode(value), tool_call.id)]
          {:ok, options, messages}
        end)

      :deadline ->
        Enum.each(tasks, fn {_index, _tool_call, task} ->
          Task.shutdown(task, :brutal_kill)
        end)

        {:error, "AGENT_DEADLINE_EXCEEDED", options}
    end
  end

  defp invoke_tool_with_lifecycle(_options, nil, tool, tool_call, _run_id) do
    call(tool, tool_call.arguments)
  end

  defp invoke_tool_with_lifecycle(options, _index, tool, tool_call, run_id) do
    action_id = Lifecycle.tool_action_id(run_id, tool_call)
    attempt_id = Lifecycle.next_attempt_id(action_id, "tool")
    lifecycle_observe(options, "toolAction", "start", %{action_id: action_id})
    lifecycle_observe(options, "toolAttempt", "start", %{action_id: action_id, attempt_id: attempt_id})

    value =
      try do
        {updated, value} = call(tool, tool_call.arguments)
        lifecycle_tool_end(options, action_id, attempt_id, nil)
        {updated, value}
      rescue
        error ->
          code = Lifecycle.error_code(error)
          code = if code == "EXECUTION_INTERNAL", do: "TOOL_INVOCATION_FAILED", else: code
          lifecycle_tool_end(options, action_id, attempt_id, code)
          reraise error, __STACKTRACE__
      catch
        kind, reason ->
          lifecycle_tool_end(options, action_id, attempt_id, "TOOL_INVOCATION_FAILED")
          :erlang.raise(kind, reason, __STACKTRACE__)
      end

    value
  end

  defp lifecycle_tool_end(options, action_id, attempt_id, code) do
    {outcome, error} =
      if code == nil do
        {"completed", nil}
      else
        Lifecycle.classify_outcome(code, "tool.invoke")
      end

    lifecycle_observe(options, "toolAttempt", "end", %{
      action_id: action_id,
      attempt_id: attempt_id,
      outcome: outcome,
      error: error
    })

    lifecycle_observe(options, "toolAction", "end", %{
      action_id: action_id,
      outcome: outcome,
      error: error
    })
  end

  defp await_tool_tasks([], results), do: {:ok, Enum.reverse(results)}

  defp await_tool_tasks([{index, tool_call, task} | rest], results) do
    case Praxo.Execution.remaining_time() do
      nil ->
        value = Task.await(task, 30_000)
        await_tool_tasks(rest, [{index, tool_call, value} | results])

      0 ->
        :deadline

      remaining ->
        timeout = min(30_000, remaining)

        case Task.yield(task, timeout) do
          {:ok, value} ->
            await_tool_tasks(rest, [{index, tool_call, value} | results])

          nil ->
            :deadline

          {:exit, reason} ->
            exit(reason)
        end
    end
  end

  defp tool_fail(options, run_id, code) do
    {:error, error_code, options} = fail(options, run_id, code)
    {:error, error_code, options}
  end

  defp allowed?(options, name) do
    options.allowed_tools == [] or name in options.allowed_tools
  end

  defp authorize(%AgentOptions{policy: nil}, _action, _action_id), do: :ok

  defp authorize(options, action, action_id) do
    attempt_id = Lifecycle.next_attempt_id(action_id, "policy")
    lifecycle_observe(options, "policy", "start", %{action_id: action_id, attempt_id: attempt_id})

    result =
      try do
        options.policy.(action)
      rescue
        _ -> :invalid
      catch
        _, _ -> :invalid
      end

    case policy_decision(result) do
      :allow ->
        lifecycle_policy_end(options, action_id, attempt_id, nil)
        :ok

      :deny ->
        lifecycle_policy_end(options, action_id, attempt_id, "AGENT_POLICY_DENIED")
        {:error, "AGENT_POLICY_DENIED"}

      :invalid ->
        lifecycle_policy_end(options, action_id, attempt_id, "AGENT_POLICY_FAILED")
        {:error, "AGENT_POLICY_FAILED"}
    end
  end

  defp lifecycle_policy_end(options, action_id, attempt_id, code) do
    {outcome, error} =
      if code == nil do
        {"completed", nil}
      else
        Lifecycle.classify_outcome(code, "policy.authorize")
      end

    lifecycle_observe(options, "policy", "end", %{
      action_id: action_id,
      attempt_id: attempt_id,
      outcome: outcome,
      error: error
    })
  end

  defp lifecycle_run_start(options) do
    lifecycle_observe(options, "run", "start", %{})
  end

  defp lifecycle_run_end(options, result) do
    {outcome, error} =
      case result do
        {:ok, _result, _options} -> {"completed", nil}
        {:error, code, _options} -> Lifecycle.classify_outcome(code, "run.execute")
        {:error, code} -> Lifecycle.classify_outcome(code, "run.execute")
        _ -> Lifecycle.classify_outcome("EXECUTION_INTERNAL", "run.execute")
      end

    lifecycle_observe(options, "run", "end", %{outcome: outcome, error: error})
  end

  defp lifecycle_observe_result(options, kind, action_id, result, operation, attempt_id \\ "") do
    {outcome, error} =
      case result do
        {:ok, _value, _state} -> {"completed", nil}
        {:ok, _value} -> {"completed", nil}
        {:error, code, _state} -> Lifecycle.classify_outcome(code, operation)
        {:error, code} -> Lifecycle.classify_outcome(code, operation)
        _ -> Lifecycle.classify_outcome("EXECUTION_INTERNAL", operation)
      end

    fields = %{action_id: action_id, outcome: outcome, error: error}
    fields = if attempt_id == "", do: fields, else: Map.put(fields, :attempt_id, attempt_id)
    lifecycle_observe(options, kind, "end", fields)
  end

  defp lifecycle_observe(%AgentOptions{lifecycle: nil}, _kind, _phase, _fields), do: :ok

  defp lifecycle_observe(options, kind, phase, fields) do
    fields = Map.merge(Lifecycle.scope_fields(), fields)
    event = Lifecycle.new_event(kind, phase, fields)
    Lifecycle.observe(options.lifecycle, event)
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

  defp check_model_limit(nil), do: {:ok, nil}
  defp check_model_limit(limit), do: Middleware.model_call(limit)
  defp check_tool_limit(nil), do: {:ok, nil}
  defp check_tool_limit(limit), do: Middleware.tool_call(limit)

  defp redact_message(message) do
    blocks = Enum.map(message.content_blocks, fn block ->
      %{block | text: if(is_binary(block.text), do: Middleware.pii_redact(block.text), else: block.text)}
    end)
    tool_calls = Enum.map(message.tool_calls, fn call ->
      %{call | arguments: Middleware.redact_value(call.arguments)}
    end)
    %{message | content: Middleware.pii_redact(message.content), content_blocks: blocks, tool_calls: tool_calls}
  end

  defp tool_specs(tools) do
    Enum.map(tools, &SpecProvider.spec/1)
  end

  defp emit(options, kind, run_id, data) do
    if options.events == nil do
      options
    else
      event = Models.event(kind, options.session_id, run_id, data)
      sink = Sink.emit(options.events, event)
      %{options | events: sink}
    end
  end

  defp safe_emit(options, kind, run_id \\ nil, data \\ :null) do
    try do
      {:ok, emit(options, kind, run_id, data)}
    rescue
      error -> {:error, error}
    end
  end

  defp check_cancelled(%AgentOptions{cancellation: nil}) do
    if Praxo.Execution.deadline_expired?() do
      {:error, "AGENT_DEADLINE_EXCEEDED"}
    else
      :ok
    end
  end

  defp check_cancelled(options) do
    if Praxo.Execution.deadline_expired?() do
      {:error, "AGENT_DEADLINE_EXCEEDED"}
    else
      cancelled =
        cond do
          is_function(options.cancellation, 0) -> options.cancellation.()
          is_function(options.cancellation, 1) -> options.cancellation.(options)
          true -> options.cancellation
        end

      if cancelled, do: {:error, "AGENT_CANCELLED"}, else: :ok
    end
  end

  defp record_legacy_outcome(%AgentOptions{outcome_ledger: nil}, _run_id, _session_id, result),
    do: result

  defp record_legacy_outcome(options, run_id, session_id, result) do
    {state, reason} =
      case result do
        {:ok, _run_result, _options} ->
          {"succeeded", "OK"}

        {:error, error, _options} ->
          if legacy_error_code(error) == "AGENT_CANCELLED" do
            {"cancelled", "AGENT_CANCELLED"}
          else
            {"failed", legacy_reason(error)}
          end
      end

    record = %Praxo.OutcomeRecord{
      run_id: run_id,
      session_id: session_id,
      state: state,
      reason: reason,
      effect_certainty: "unknown",
      retry_authorized: false
    }

    case Praxo.Execution.record_outcome_safe(options.outcome_ledger, record) do
      :ok ->
        result

      {:error, ledger_error} ->
        case result do
          {:ok, _run_result, opts} ->
            {:error, "EXECUTION_INTERNAL", opts}

          {:error, primary, opts} ->
            {:error, Praxo.Execution.attach_secondary(primary, ledger_error), opts}
        end
    end
  end

  defp legacy_error_code(%{code: code}) when is_binary(code), do: code
  defp legacy_error_code(code) when is_binary(code), do: code
  defp legacy_error_code(_), do: nil

  defp legacy_reason(%Praxo.Candidate.Error{code: code}), do: code
  defp legacy_reason(%Praxo.Error{code: code}), do: classify_legacy_reason(code)
  defp legacy_reason(code), do: classify_legacy_reason(code)

  defp classify_legacy_reason("MODEL_ERROR"), do: "AGENT_MODEL_FAILED"
  defp classify_legacy_reason("STREAM_ERROR"), do: "STREAM_DELIVERY_FAILED"

  defp classify_legacy_reason(code) when is_binary(code) do
    if Map.has_key?(Praxo.Candidate.Boundary.known(), code) do
      code
    else
      "EXECUTION_INTERNAL"
    end
  end

  defp classify_legacy_reason(_), do: "EXECUTION_INTERNAL"

  defp emit_stream(%AgentOptions{on_stream: nil}, _run_id, _kind, _step, _data), do: :ok
  defp emit_stream(options, run_id, kind, step, data) do
    part = Models.stream_part(run_id, options.session_id, kind, step, data)

    try do
      options.on_stream.(part)
      :ok
    rescue
      _error -> {:error, "STREAM_ERROR"}
    end
  end

  defp fail(options, run_id, code) do
    _ = after_run(options, nil, code)

    if code == "AGENT_CANCELLED" do
      try do
        _ = emit_stream(options, run_id, "values", 0, %{"status" => "cancelled", "reason" => "AGENT_CANCELLED"})
      rescue
        _ -> :ok
      catch
        _, _ -> :ok
      end
    end

    options =
      try do
        emit(options, "run.failed", run_id, %{"error" => code})
      rescue
        _ -> options
      end
    {:error, code, options}
  end
end
