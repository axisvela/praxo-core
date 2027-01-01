defmodule Praxo.Candidate.Runner do
  @moduledoc """
  Candidate execution entry that validates and snapshots options on every run.
  """

  alias Praxo.AgentOptions
  alias Praxo.Candidate.{Boundary, Error, Execution, Options}

  def run(%Options{} = source, session, prompt) do
    effective = snapshot(source)
    Execution.run(effective, session, prompt)
  rescue
    error in Error -> {:error, error, source}
  end

  def run(source, _session, _prompt) do
    {:error, Boundary.error_for_code("AGENT_INVALID_OPTIONS", "run.validate"), source}
  end

  defp snapshot(%Options{} = source) do
    validate!(source)
    names = source.allowed_tools || tool_names(source.tools)
    tools = select_tools(source, names)

    %AgentOptions{
      model: source.model,
      tools: tools,
      tool_selection: source.tool_selection,
      pii: source.pii,
      structured_output: source.structured_output,
      call_limit: source.call_limit,
      events: source.events,
      system_prompt: source.system_prompt,
      context: source.context,
      max_steps: source.max_steps,
      max_tokens: source.max_tokens,
      session_id: source.session_id,
      policy: source.policy,
      middleware: Enum.map(source.middleware, &wrap_middleware/1),
      allowed_tools: names,
      cancellation: source.cancellation,
      on_delta: wrap_callback(source.on_delta, "stream.deliver"),
      on_stream: wrap_callback(source.on_stream, "stream.deliver"),
      max_parallel_tools: source.max_parallel_tools,
      interrupt_on: source.interrupt_on,
      on_interrupt_decision: wrap_callback(source.on_interrupt_decision, "hook.invoke"),
      on_interrupt: wrap_callback(source.on_interrupt, "hook.invoke"),
      require_policy: source.require_policy,
      require_tool_scope: source.require_tool_scope,
      entered: [],
      model_middleware: Enum.map(source.model_middleware || [], &wrap_model_middleware/1),
      on_tool_result: wrap_callback3(source.on_tool_result, "hook.invoke"),
      deadline_ms: source.deadline_ms,
      deadline: source.deadline,
      outcome_ledger: source.outcome_ledger,
      lifecycle: source.lifecycle
    }
  end

  defp validate!(%Options{} = source) do
    unless source.model != nil do
      raise Boundary.error_for_code("AGENT_MODEL_REQUIRED", "run.validate")
    end

    for flag <- [:allow_no_policy, :allow_all_tools] do
      unless is_boolean(Map.fetch!(source, flag)) do
        raise Boundary.error_for_code("AGENT_INVALID_OPTIONS", "run.validate")
      end
    end

    if source.policy == nil and (not source.allow_no_policy or source.require_policy) do
      raise Boundary.error_for_code("AGENT_POLICY_REQUIRED", "run.validate")
    end

    if source.allowed_tools == nil and (not source.allow_all_tools or source.require_tool_scope) do
      raise Boundary.error_for_code("AGENT_TOOL_SCOPE_REQUIRED", "run.validate")
    end

    if source.allow_all_tools and source.allowed_tools != nil do
      raise Boundary.error_for_code("AGENT_INVALID_OPTIONS", "run.validate")
    end

    unless source.allowed_tools == nil or valid_scope?(source.allowed_tools) do
      raise Boundary.error_for_code("AGENT_INVALID_OPTIONS", "run.validate")
    end

    deadline = Praxo.Execution.resolve_deadline(source)

    unless deadline == nil or is_number(deadline) do
      raise Boundary.error_for_code("AGENT_INVALID_OPTIONS", "run.validate")
    end
  end

  defp valid_scope?(names) do
    is_list(names) and Enum.all?(names, fn name -> is_binary(name) and name != "" end)
  end

  defp tool_names(tools) when is_list(tools), do: Enum.map(tools, fn tool -> tool.name end)
  defp tool_names(_), do: []

  defp select_tools(%Options{bound_tools: bound}, names) when is_map(bound) do
    names
    |> Enum.uniq()
    |> Enum.flat_map(fn name ->
      case Map.fetch(bound, name) do
        {:ok, tool} -> [tool]
        :error -> []
      end
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp select_tools(%Options{tools: tools}, names) when is_list(tools) do
    wanted = MapSet.new(names)

    {selected, _seen} =
      Enum.reduce(tools, {[], MapSet.new()}, fn tool, {acc, seen} ->
        if MapSet.member?(wanted, tool.name) and not MapSet.member?(seen, tool.name) do
          {[tool | acc], MapSet.put(seen, tool.name)}
        else
          {acc, seen}
        end
      end)

    selected
    |> Enum.reverse()
    |> Enum.sort_by(& &1.name)
  end

  defp select_tools(_, _), do: []

  defp wrap_callback(nil, _operation), do: nil

  defp wrap_callback(fun, operation) when is_function(fun, 1) do
    fn argument -> Boundary.call(operation, fn -> fun.(argument) end) end
  end

  defp wrap_callback(fun, _operation), do: fun

  defp wrap_callback3(nil, _operation), do: nil

  defp wrap_callback3(fun, operation) when is_function(fun, 3) do
    fn call, value, error -> Boundary.call(operation, fn -> fun.(call, value, error) end) end
  end

  defp wrap_callback3(fun, _operation), do: fun

  defp wrap_model_middleware(factory) when is_function(factory, 1) do
    fn next ->
      handler =
        Boundary.call("middleware.invoke", fn ->
          factory.(fn request -> Boundary.call("middleware.invoke", fn -> next.(request) end) end)
        end)

      fn request -> Boundary.call("middleware.invoke", fn -> handler.(request) end) end
    end
  end

  defp wrap_model_middleware(other), do: other

  defp wrap_middleware(middleware) when is_map(middleware) do
    Map.new(middleware, fn
      {:before_run, fun} when is_function(fun, 1) ->
        {:before_run, fn state -> Boundary.call("middleware.invoke", fn -> fun.(state) end) end}

      {:before_tool, fun} when is_function(fun, 1) ->
        {:before_tool, fn call -> Boundary.call("middleware.invoke", fn -> fun.(call) end) end}

      {:after_run, fun} when is_function(fun, 2) ->
        {:after_run,
         fn result, error -> Boundary.call("middleware.invoke", fn -> fun.(result, error) end) end}

      other ->
        other
    end)
  end

  defp wrap_middleware(middleware), do: middleware
end
