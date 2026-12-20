defmodule Praxo.Candidate.Error do
  @moduledoc """
  Candidate execution failure with bounded classification fields.

  The native cause is retained locally. `projection/1` exposes only the
  allowlisted `code`, `category` and `operation` fields.
  """

  defexception [:code, :category, :operation, :cause, :message, secondary_errors: []]

  @impl true
  def message(%__MODULE__{message: message}) when is_binary(message) and message != "" do
    message
  end

  def message(%__MODULE__{code: code}) when is_binary(code), do: code
  def message(_), do: "candidate execution failure"

  def projection(%__MODULE__{} = error) do
    %{"code" => error.code, "category" => error.category, "operation" => error.operation}
  end

  def outcome(%__MODULE__{} = error, opts \\ []) do
    Praxo.Candidate.Outcome.from_error(error, opts)
  end

  def metric_labels(%__MODULE__{} = error, extra \\ %{}) do
    Praxo.Candidate.Metrics.from_error(error, extra)
  end

  def secondary_errors(%__MODULE__{secondary_errors: errors}) do
    errors || []
  end

  def attach_secondary(%__MODULE__{} = error, secondary) do
    Praxo.Execution.attach_secondary(error, secondary)
  end
end

defmodule Praxo.Candidate.Boundary do
  @moduledoc false

  alias Praxo.Candidate.Error

  @known %{
    "AGENT_MODEL_REQUIRED" => {"configuration", "run.validate"},
    "AGENT_POLICY_REQUIRED" => {"configuration", "run.validate"},
    "AGENT_TOOL_SCOPE_REQUIRED" => {"configuration", "run.validate"},
    "AGENT_INVALID_OPTIONS" => {"configuration", "run.validate"},
    "AGENT_POLICY_DENIED" => {"governance", "policy.authorize"},
    "AGENT_TOOL_NOT_ALLOWED" => {"governance", "tool.authorize"},
    "AGENT_TOOL_NOT_SELECTED" => {"governance", "tool.authorize"},
    "AGENT_INTERRUPT_UNHANDLED" => {"configuration", "approval.decide"},
    "AGENT_INTERRUPT_DECISION_INVALID" => {"governance", "approval.decide"},
    "TOOL_NOT_FOUND" => {"tool", "tool.resolve"},
    "TOOL_RESULT" => {"tool", "tool.result"},
    "AGENT_MAX_STEPS" => {"resource", "run.execute"},
    "AGENT_MAX_TOKENS" => {"resource", "run.execute"},
    "AGENT_CONTEXT_BUDGET" => {"resource", "context.prepare"},
    "AGENT_TOOL_CALL_LIMIT" => {"resource", "tool.invoke"},
    "AGENT_SUBAGENT_UPDATE_UNSUPPORTED" => {"lifecycle", "subagent.update"},
    "AGENT_RUBRIC_FAILED" => {"governance", "evaluation.grade"},
    "CHECKPOINT_TYPE_NOT_ALLOWED" => {"governance", "checkpoint.decode"},
    "HTTP_BODY_TOO_LARGE" => {"resource", "http.read"},
    "PLUGIN_NOT_ACTIVE" => {"lifecycle", "plugin.transition"},
    "PLUGIN_INVALID_TRANSITION" => {"lifecycle", "plugin.transition"},
    "PLUGIN_DRAIN_TIMEOUT" => {"lifecycle", "plugin.drain"},
    "PLUGIN_DRAIN_CANCELED" => {"lifecycle", "plugin.drain"},
    "PLUGIN_INFLIGHT_UNDERFLOW" => {"internal", "plugin.release"},
    "AGENT_ABORTED" => {"lifecycle", "run.execute"},
    "AGENT_MIDDLEWARE" => {"internal", "middleware.invoke"},
    "AGENT_STREAM" => {"lifecycle", nil},
    "AGENT_OFFLOAD" => {"internal", "tool.result"},
    "PRAXO_ERROR" => {"internal", "run.execute"},
    "CHECKPOINT_ERROR" => {"lifecycle", "checkpoint.store"},
    "PLUGIN_INVALID_MANIFEST" => {"configuration", "plugin.validate"},
    "MCP_ERROR" => {"transport", "mcp.call"},
    "MCP_PROTOCOL" => {"transport", "mcp.call"},
    "MCP_TRANSPORT" => {"transport", "mcp.call"},
    "MCP_HANDSHAKE" => {"transport", "mcp.call"},
    "MCP_PAGINATION" => {"transport", "mcp.call"},
    "MCP_DUPLICATE_TOOL" => {"configuration", "mcp.call"},
    "MCP_TOOL_ERROR" => {"tool", "mcp.call"},
    "MCP_RPC" => {"transport", "mcp.call"},
    "MCP_TIMEOUT" => {"transport", "mcp.call"},
    "MCP_CLOSED" => {"lifecycle", "mcp.call"},
    "MCP_CANCELLED" => {"lifecycle", "mcp.call"},
    "AGENT_POLICY_FAILED" => {"governance", "policy.authorize"},
    "AGENT_MODEL_FAILED" => {"model", nil},
    "TOOL_ARGUMENTS_INVALID" => {"tool", "tool.validate"},
    "TOOL_INVOCATION_FAILED" => {"tool", "tool.invoke"},
    "AGENT_DEADLINE_EXCEEDED" => {"lifecycle", nil},
    "MIDDLEWARE_FAILED" => {"internal", "middleware.invoke"},
    "HOOK_FAILED" => {"internal", "hook.invoke"},
    "SINK_DELIVERY_FAILED" => {"transport", "sink.emit"},
    "STREAM_DELIVERY_FAILED" => {"transport", "stream.deliver"},
    "EXECUTION_CLEANUP_FAILED" => {"lifecycle", "run.cleanup"},
    "EXECUTION_INTERNAL" => {"internal", "run.execute"},
    "AGENT_MODEL_CALL_LIMIT" => {"resource", nil},
    "AGENT_STRUCTURED_OUTPUT" => {"model", nil},
    "AGENT_CANCELLED" => {"lifecycle", nil},
    "POLICY_ERROR" => {"governance", nil},
    "AGENT_APPROVAL_DENIED" => {"governance", nil},
    "MODEL_CONFIG" => {"configuration", "run.validate"},
    "MODEL_HTTP" => {"transport", nil},
    "MODEL_RESPONSE" => {"model", nil},
    "MODEL_STREAM" => {"model", "model.stream"},
    "MODEL_OPERATION_UNSUPPORTED" => {"model", nil}
  }

  @multi %{
    "AGENT_APPROVAL_DENIED" => ["approval.decide", "tool.authorize"],
    "POLICY_ERROR" => ["policy.authorize", "run.validate"],
    "AGENT_CANCELLED" => ["run.execute", "model.generate", "model.stream", "tool.invoke"],
    "AGENT_DEADLINE_EXCEEDED" => ["run.execute", "model.generate", "model.stream", "tool.invoke"],
    "AGENT_STREAM" => ["model.stream", "stream.deliver"],
    "AGENT_MODEL_CALL_LIMIT" => ["model.generate", "model.stream"],
    "AGENT_STRUCTURED_OUTPUT" => ["model.generate", "model.stream", "middleware.invoke"],
    "MODEL_HTTP" => ["model.generate", "model.stream"],
    "MODEL_RESPONSE" => ["model.generate", "model.stream"],
    "MODEL_OPERATION_UNSUPPORTED" => ["model.generate", "model.stream"],
    "AGENT_MODEL_FAILED" => ["model.generate", "model.stream"]
  }

  @fallback %{
    "run.validate" => {"AGENT_INVALID_OPTIONS", "configuration"},
    "policy.authorize" => {"AGENT_POLICY_FAILED", "governance"},
    "model.generate" => {"AGENT_MODEL_FAILED", "model"},
    "model.stream" => {"AGENT_MODEL_FAILED", "model"},
    "tool.resolve" => {"TOOL_NOT_FOUND", "tool"},
    "tool.invoke" => {"TOOL_INVOCATION_FAILED", "tool"},
    "tool.result" => {"TOOL_RESULT", "tool"},
    "middleware.invoke" => {"MIDDLEWARE_FAILED", "internal"},
    "hook.invoke" => {"HOOK_FAILED", "internal"},
    "sink.emit" => {"SINK_DELIVERY_FAILED", "transport"},
    "stream.deliver" => {"STREAM_DELIVERY_FAILED", "transport"}
  }

  def known, do: @known
  def multi, do: @multi
  def fallback, do: @fallback

  def classify(%Error{} = error, _operation), do: error

  def classify(%Praxo.Error{code: code} = error, operation) when is_binary(code) do
    case Map.fetch(@known, code) do
      {:ok, {category, owner}} ->
        if owner != nil or operation in Map.get(@multi, code, []) do
          new(code, category, owner || operation, error)
        else
          fallback_failure(operation, error)
        end

      :error ->
        fallback_failure(operation, error)
    end
  end

  def classify(error, operation), do: fallback_failure(operation, error)

  def error_for_code(%Error{} = error, _operation), do: error

  def error_for_code(code, operation) when is_binary(code) do
    case Map.fetch(@known, code) do
      {:ok, {category, owner}} ->
        if owner != nil or operation in Map.get(@multi, code, []) do
          new(code, category, owner || operation, nil)
        else
          fallback_failure(operation, nil)
        end

      :error ->
        fallback_failure(operation, nil)
    end
  end

  def error_for_code(error, operation), do: classify(error, operation)

  def call(operation, fun) do
    try do
      fun.()
    rescue
      error in Error -> reraise error, __STACKTRACE__
      error -> raise classify(error, operation)
    catch
      :exit, reason -> raise classify({:exit, reason}, operation)
      kind, reason -> raise classify({kind, reason}, operation)
    end
  end

  defp fallback_failure(operation, cause) do
    {code, category} = Map.get(@fallback, operation, {"EXECUTION_INTERNAL", "internal"})
    owner = if Map.has_key?(@fallback, operation), do: operation, else: "run.execute"
    new(code, category, owner, cause)
  end

  defp new(code, category, operation, cause) do
    Error.exception(
      code: code,
      category: category,
      operation: operation,
      cause: cause,
      message: code
    )
  end
end
