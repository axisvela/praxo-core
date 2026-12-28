defmodule Praxo.Candidate.Tools do
  @moduledoc false

  alias Praxo.{Agent, Json, Middleware, Models}
  alias Praxo.Candidate.{Boundary, Error, Execution}

  def invoke_tools(options, calls, run_id, limit) do
    parallel = if options.max_parallel_tools > 0, do: options.max_parallel_tools, else: 1

    process_batches(options, calls, run_id, limit, parallel, [], [])
  end

  defp process_batches(options, [], _run_id, limit, _parallel, effective, messages) do
    {:ok, options, effective, messages, limit}
  end

  defp process_batches(options, calls, run_id, limit, parallel, effective, messages) do
    case Execution.check_cancelled(options) do
      {:error, %Error{} = error} ->
        {:error, error, options}

      :ok ->
        {batch, rest} = Enum.split(calls, parallel)

        case prepare_batch(options, batch, run_id, limit) do
          {:error, %Error{} = error, options} ->
            {:error, error, options}

          {:ok, prepared, options, limit} ->
            case execute_batch(options, prepared, parallel) do
              {:error, %Error{} = error, options} ->
                {:error, error, options}

              {:ok, outcomes, options} ->
                {observation_error, options} = observe_outcomes(options, outcomes)

                first_error =
                  Enum.find_value(outcomes, fn outcome -> outcome.error end) ||
                    observation_error

                case Execution.check_deadline() do
                  {:error, %Error{} = deadline_error} ->
                    {:error, Praxo.Execution.attach_secondary(deadline_error, first_error),
                     options}

                  :ok ->
                    case first_error do
                      nil ->
                        effective = effective ++ Enum.map(outcomes, fn outcome -> outcome.call end)
                        messages = messages ++ Enum.map(outcomes, fn outcome -> outcome.message end)

                        case Execution.check_cancelled(options) do
                          {:error, %Error{} = error} ->
                            {:error, error, options}

                          :ok ->
                            process_batches(
                              options,
                              rest,
                              run_id,
                              limit,
                              parallel,
                              effective,
                              messages
                            )
                        end

                      error ->
                        {:error, ensure_error(error), options}
                    end
                end
            end
        end
    end
  end

  defp prepare_batch(options, calls, run_id, limit) do
    Enum.reduce_while(calls, {:ok, [], options, limit}, fn call, {:ok, prepared, options, limit} ->
      case prepare_tool(options, call, run_id, limit) do
        {:ok, options, item, limit} ->
          {:cont, {:ok, prepared ++ [item], options, limit}}

        {:error, %Error{} = error, options} ->
          {:halt, {:error, error, options}}
      end
    end)
  end

  defp prepare_tool(options, call, run_id, limit) do
    original_name = call.name
    original_arguments = call.arguments

    cond do
      not allowed?(options, original_name) ->
        {
          :error,
          Boundary.error_for_code("AGENT_TOOL_NOT_ALLOWED", "tool.authorize"),
          options
        }

      true ->
        case Execution.authorize(
               options,
               Models.action("tool.invoke", options.session_id, original_name, original_arguments)
             ) do
          {:error, %Error{} = error} ->
            {:error, error, options}

          :ok ->
            case run_before_tool(options, call) do
              {:error, %Error{} = error} ->
                {:error, error, options}

              {:ok, active} ->
                case apply_interrupt(options, active, run_id) do
                  {:error, options, %Error{} = error} ->
                    {:error, error, options}

                  {:skip, options, call, value} ->
                    {:ok, options, {nil, interrupt_tool(value), call}, limit}

                  {:continue, options, active} ->
                    finish_prepare_tool(
                      options,
                      active,
                      original_name,
                      original_arguments,
                      run_id,
                      limit
                    )
                end
            end
        end
    end
  end

  defp finish_prepare_tool(options, active, _original_name, _original_arguments, run_id, limit) do
    cond do
      not allowed?(options, active.name) ->
        {
          :error,
          Boundary.error_for_code("AGENT_TOOL_NOT_ALLOWED", "tool.authorize"),
          options
        }

      true ->
        case Execution.authorize(
               options,
               Models.action("tool.invoke", options.session_id, active.name, active.arguments)
             ) do
          {:error, %Error{} = error} ->
            {:error, error, options}

          :ok ->
            prepare_selected_tool(options, active, run_id, limit)
        end

    end
  end

  defp run_before_tool(options, call) do
    try do
      active =
        Enum.reduce(options.middleware, call, fn middleware, current ->
          if is_function(middleware[:before_tool], 1) do
            middleware.before_tool.(current)
          else
            current
          end
        end)

      {:ok, active}
    rescue
      error in Error -> {:error, error}
      error -> {:error, Boundary.classify(error, "middleware.invoke")}
    end
  end

  defp interrupt_tool(value) do
    %Praxo.Tool{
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
        {:error, options,
         Boundary.error_for_code("AGENT_INTERRUPT_UNHANDLED", "approval.decide")}
      else
        case Execution.emit_event(
               options,
               "tool.interrupt",
               run_id,
               %{"name" => call.name, "arguments" => call.arguments}
             ) do
          {:error, %Error{} = error} ->
            {:error, options, error}

          {:ok, options} ->
            interrupt = %Praxo.Interrupt{
              run_id: run_id,
              session_id: options.session_id,
              call: call
            }

            decide_interrupt(options, call, interrupt)
        end
      end
    end
  end

  defp decide_interrupt(options, call, interrupt) do
    cond do
      options.on_interrupt_decision != nil ->
        case call_handler(options.on_interrupt_decision, interrupt, "hook.invoke") do
          {:error, %Error{} = error} ->
            {:error, options, error}

          {:ok, %Praxo.InterruptDecision{action: "approve"}} ->
            {:continue, options, call}

          {:ok, %Praxo.InterruptDecision{action: "edit", arguments: arguments}}
          when arguments != nil ->
            {:continue, options, %{call | arguments: arguments}}

          {:ok, %Praxo.InterruptDecision{action: "respond", response: response}} ->
            {:skip, options, call, response}

          {:ok, %Praxo.InterruptDecision{action: "reject"}} ->
            {:error, options,
             Boundary.error_for_code("AGENT_APPROVAL_DENIED", "approval.decide")}

          {:ok, _} ->
            {:error, options,
             Boundary.error_for_code("AGENT_INTERRUPT_DECISION_INVALID", "approval.decide")}
        end

      true ->
        case call_handler(options.on_interrupt, interrupt, "hook.invoke") do
          {:ok, true} ->
            {:continue, options, call}

          {:ok, _} ->
            {:error, options,
             Boundary.error_for_code("AGENT_APPROVAL_DENIED", "approval.decide")}

          {:error, %Error{} = error} ->
            {:error, options, error}
        end
    end
  end

  defp call_handler(fun, argument, operation) do
    try do
      {:ok, Boundary.call(operation, fn -> fun.(argument) end)}
    rescue
      error in Error -> {:error, error}
    end
  end

  defp prepare_selected_tool(options, call, run_id, limit) do
    index = Enum.find_index(options.tools, fn tool -> tool.name == call.name end)

    selection =
      if options.tool_selection == nil do
        :ok
      else
        Middleware.check_tool_selected(options.tool_selection, call.name)
      end

    cond do
      match?({:error, _}, selection) ->
        {:error, code} = selection
        {:error, Boundary.error_for_code(code, "tool.authorize"), options}

      index == nil ->
        {:error, Boundary.error_for_code("TOOL_NOT_FOUND", "tool.resolve"), options}

      true ->
        case Execution.check_tool_limit(limit) do
          {:error, code, _limit} ->
            {:error, Boundary.error_for_code(code, "tool.invoke"), options}

          {:ok, limit} ->
            tool = Enum.at(options.tools, index)

            case Execution.emit_event(
                   options,
                   "tool.call",
                   run_id,
                   %{"name" => call.name, "arguments" => call.arguments}
                 ) do
              {:ok, options} -> {:ok, options, {index, tool, call}, limit}
              {:error, %Error{} = error} -> {:error, error, options}
            end
        end
    end
  end

  defp execute_batch(options, prepared, 1) do
    outcomes =
      Enum.map(prepared, fn {index, tool, tool_call} ->
        execute_task(index, tool, tool_call, options.pii)
      end)

    {:ok, outcomes, apply_tool_updates(options, outcomes)}
  end

  defp execute_batch(options, prepared, _parallel) do
    context = Praxo.Execution.deadline_context()
    correlation = Process.get(:praxo_execution_correlation)

    tasks =
      Enum.map(prepared, fn {index, tool, tool_call} ->
        Task.async(fn ->
          Praxo.Execution.with_deadline_context(context, fn ->
            with_correlation_value(correlation, fn ->
              execute_task(index, tool, tool_call, options.pii)
            end)
          end)
        end)
      end)

    case await_tasks(tasks, []) do
      {:ok, outcomes} ->
        {:ok, outcomes, apply_tool_updates(options, outcomes)}

      :deadline ->
        Enum.each(tasks, &Task.shutdown(&1, :brutal_kill))
        {:error, Execution.deadline_error(), options}
    end
  end

  defp with_correlation_value(correlation, fun) do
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

  defp await_tasks([], outcomes), do: {:ok, Enum.reverse(outcomes)}

  defp await_tasks([task | rest], outcomes) do
    case Praxo.Execution.remaining_time() do
      nil ->
        await_tasks(rest, [Task.await(task, 30_000) | outcomes])

      0 ->
        :deadline

      remaining ->
        timeout = min(30_000, remaining)

        case Task.yield(task, timeout) do
          {:ok, outcome} -> await_tasks(rest, [outcome | outcomes])
          nil -> :deadline
          {:exit, reason} -> exit(reason)
        end
    end
  end

  defp apply_tool_updates(options, outcomes) do
    Enum.reduce(outcomes, options, fn
      %{index: nil}, acc ->
        acc

      %{index: index, tool: updated}, acc ->
        %{acc | tools: List.replace_at(acc.tools, index, updated)}
    end)
  end

  defp execute_task(index, tool, tool_call, pii) do
    case Execution.check_deadline() do
      {:error, %Error{} = error} ->
        %{call: tool_call, index: index, tool: tool, value: nil, message: nil, error: error}

      :ok ->
        try do
          {updated, value} =
            Boundary.call("tool.invoke", fn -> Agent.call(tool, tool_call.arguments) end)

          value = if pii, do: Middleware.redact_value(value), else: value

          message =
            Boundary.call("tool.result", fn ->
              Models.message_tool(Json.encode(value), tool_call.id)
            end)

          %{call: tool_call, index: index, tool: updated, value: value, message: message, error: nil}
        rescue
          error in Error ->
            %{call: tool_call, index: index, tool: tool, value: nil, message: nil, error: error}

          error ->
            %{
              call: tool_call,
              index: index,
              tool: tool,
              value: nil,
              message: nil,
              error: Boundary.classify(error, "tool.invoke")
            }
        end
    end
  end

  defp observe_outcomes(options, outcomes) do
    Enum.reduce(outcomes, {nil, options}, fn outcome, {first, options} ->
      case observe_tool_result(options, outcome) do
        :ok -> {first, options}
        {:error, %Error{} = error} -> {first || error, options}
      end
    end)
  end

  defp observe_tool_result(%Praxo.AgentOptions{on_tool_result: nil}, _outcome), do: :ok

  defp observe_tool_result(options, outcome) do
    try do
      Boundary.call("hook.invoke", fn ->
        options.on_tool_result.(outcome.call, outcome.value, outcome.error)
      end)

      :ok
    rescue
      error in Error -> {:error, error}
      error -> {:error, Boundary.classify(error, "hook.invoke")}
    end
  end

  defp ensure_error(%Error{} = error), do: error
  defp ensure_error(other), do: Boundary.classify(other, "tool.invoke")

  defp allowed?(options, name), do: name in options.allowed_tools
end
