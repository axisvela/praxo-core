defmodule Praxo.Candidate.Tools do
  @moduledoc false

  alias Praxo.{Agent, Json, Middleware, Models}
  alias Praxo.Candidate.{Boundary, Error, Execution}

  def invoke_tools(options, calls, messages, run_id, limit) do
    parallel = if options.max_parallel_tools > 0, do: options.max_parallel_tools, else: 1
    process_tool_batches(options, calls, messages, run_id, limit, parallel)
  end

  defp process_tool_batches(options, [], messages, _run_id, limit, _parallel) do
    {:ok, options, messages, limit}
  end

  defp process_tool_batches(options, calls, messages, run_id, limit, parallel) do
    case Execution.check_cancelled(options) do
      {:error, %Error{} = error} ->
        tool_fail(options, run_id, error)

      :ok ->
        {batch, rest} = Enum.split(calls, parallel)

        case prepare_batch(options, batch, run_id, limit) do
          {:ok, prepared, options, limit} ->
            case execute_batch(options, prepared, messages, parallel) do
              {:ok, options, messages} ->
                case Execution.check_cancelled(options) do
                  {:error, %Error{} = error} -> tool_fail(options, run_id, error)
                  :ok -> process_tool_batches(options, rest, messages, run_id, limit, parallel)
                end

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
        tool_fail(
          options,
          run_id,
          Boundary.error_for_code("AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
        )

      true ->
        case Execution.authorize(
               options,
               Models.action("tool.invoke", options.session_id, original_name, original_arguments)
             ) do
          {:error, %Error{} = error} ->
            tool_fail(options, run_id, error)

          :ok ->
            case run_before_tool(options, call) do
              {:error, %Error{} = error} ->
                tool_fail(options, run_id, error)

              {:ok, active} ->
                case apply_interrupt(options, active, run_id) do
                  {:error, options, %Error{} = error} ->
                    tool_fail(options, run_id, error)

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

  defp finish_prepare_tool(options, active, original_name, original_arguments, run_id, limit) do
    cond do
      not allowed?(options, active.name) ->
        tool_fail(
          options,
          run_id,
          Boundary.error_for_code("AGENT_TOOL_NOT_ALLOWED", "tool.authorize")
        )

      active.name != original_name or active.arguments != original_arguments ->
        case Execution.authorize(
               options,
               Models.action("tool.invoke", options.session_id, active.name, active.arguments)
             ) do
          {:error, %Error{} = error} ->
            tool_fail(options, run_id, error)

          :ok ->
            prepare_selected_tool(options, active, run_id, limit)
        end

      true ->
        prepare_selected_tool(options, active, run_id, limit)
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
        tool_fail(options, run_id, Boundary.error_for_code(code, "tool.authorize"))

      index == nil ->
        tool_fail(options, run_id, "TOOL_NOT_FOUND")

      true ->
        case Execution.check_tool_limit(limit) do
          {:error, code, _limit} ->
            tool_fail(options, run_id, Boundary.error_for_code(code, "tool.invoke"))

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

  defp execute_batch(options, prepared, messages, 1) do
    Enum.reduce_while(prepared, {:ok, options, messages}, fn
      {index, tool, tool_call}, {:ok, options, messages} ->
        case execute_one(options, index, tool, tool_call) do
          {:ok, options, message} -> {:cont, {:ok, options, messages ++ [message]}}
          {:error, %Error{} = error, options} -> {:halt, {:error, error, options}}
        end
    end)
  end

  defp execute_batch(options, prepared, messages, _parallel) do
    pii = options.pii

    tasks =
      Enum.map(prepared, fn {index, tool, tool_call} ->
        Task.async(fn -> execute_task(index, tool, tool_call, pii) end)
      end)

    {options, messages, first_error} =
      Enum.reduce(tasks, {options, messages, nil}, fn task, {options, messages, first} ->
        case Task.await(task, 30_000) do
          {:ok, index, updated, message} ->
            options =
              if index == nil do
                options
              else
                %{options | tools: List.replace_at(options.tools, index, updated)}
              end

            {options, messages ++ [message], first}

          {:error, %Error{} = error} ->
            {options, messages, first || error}
        end
      end)

    case first_error do
      nil -> {:ok, options, messages}
      %Error{} = error -> {:error, error, options}
    end
  end

  defp execute_one(options, index, tool, tool_call) do
    case execute_task(index, tool, tool_call, options.pii) do
      {:ok, result_index, updated, message} ->
        options =
          if result_index == nil do
            options
          else
            %{options | tools: List.replace_at(options.tools, result_index, updated)}
          end

        {:ok, options, message}

      {:error, %Error{} = error} ->
        {:error, error, options}
    end
  end

  defp execute_task(index, tool, tool_call, pii) do
    try do
      {updated, value} =
        Boundary.call("tool.invoke", fn -> Agent.call(tool, tool_call.arguments) end)

      value = if pii, do: Middleware.redact_value(value), else: value

      message =
        Boundary.call("tool.result", fn ->
          Models.message_tool(Json.encode(value), tool_call.id)
        end)

      {:ok, index, updated, message}
    rescue
      error in Error -> {:error, error}
      error -> {:error, Boundary.classify(error, "tool.invoke")}
    end
  end

  defp tool_fail(options, run_id, error) do
    {:error, error_code, options} = Execution.fail(options, run_id, error)
    {:error, error_code, options}
  end

  defp allowed?(options, name), do: name in options.allowed_tools
end
